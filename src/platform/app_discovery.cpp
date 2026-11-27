// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/app_discovery.h"
#include "loader.hpp"
#include "../launcher/native_arena.h"
#include "../launcher/supervised_identity.hpp"
#include "../launcher/supervisor.hpp"
#include <fcntl.h>
#include <chrono>
#include <fstream>
#include <poll.h>
#include <signal.h>
#include <sstream>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

namespace mine {
namespace {
int discovery_stat(const char *path, struct stat *result) {
    if (!mine_native_bridge_fast_enabled()) return ::stat(path, result);
    // glibc's x86_64 stat layout is the newfstatat kernel wire layout.
    static_assert(sizeof(struct stat) == 144 && offsetof(struct stat, st_size) == 48);
    return static_cast<int>(mine_native_bridge_syscall(SYS_newfstatat, AT_FDCWD,
        reinterpret_cast<long>(path), reinterpret_cast<long>(result), 0, 0, 0));
}
fs::path app_root(fs::path path) {
    if (path.parent_path().filename() == "MacOS" &&
        path.parent_path().parent_path().filename() == "Contents")
        path = path.parent_path().parent_path().parent_path();
    return path.extension() == ".app" ? path : fs::path();
}
bool same_launcher(const fs::path &proc, const struct stat &self) {
    struct stat st{};
    return !discovery_stat((proc / "exe").c_str(), &st) && st.st_dev == self.st_dev &&
           st.st_ino == self.st_ino;
}
// An untraced backend cannot use TracerPid as its process registration.
// A sealed, CLOEXEC marker belongs to this exact child/parent birth pair.
// This is discovery metadata, not a sandbox/security boundary.
bool sud_child_identity(const fs::path &proc,int parent) {
    std::error_code ec;int child=atoi(proc.filename().c_str());
    for(fs::directory_iterator it(fs::path("/proc")/std::to_string(parent)/"fd",ec),end;!ec && it!=end;it.increment(ec)) {
        auto target=fs::read_symlink(it->path(),ec);
        if(ec){ec.clear();continue;}
        if(target.string()!=std::string("/memfd:")+sud_identity_name+" (deleted)")continue;
        int fd=::open(it->path().c_str(),O_RDONLY|O_CLOEXEC);if(fd<0)continue;
        int seals=::fcntl(fd,F_GET_SEALS);SudIdentity identity{};char extra;
        ssize_t got=::pread(fd,&identity,sizeof(identity),0);
        ssize_t tail=::pread(fd,&extra,1,sizeof(identity));::close(fd);
        constexpr int required=F_SEAL_WRITE|F_SEAL_GROW|F_SEAL_SHRINK|F_SEAL_SEAL;
        if(seals<0 || (seals&required)!=required || got!=sizeof(identity) || tail!=0 ||
           identity.magic!=sud_identity_magic || identity.bytes!=sizeof(identity) || identity.version!=1 ||
           identity.parent!=parent || identity.child!=child || !identity.parent_start || !identity.child_start)
            continue;
        if(identity.parent_start==supervised_start_ticks(parent) &&
           identity.child_start==supervised_start_ticks(child))return true;
    }
    return false;
}
fs::path supervised_bundle(const fs::path &proc, const struct stat &self) {
    std::ifstream status(proc / "status");
    std::string line;
    int parent = 0, tracer = 0;
    while (std::getline(status, line)) {
        if (line.starts_with("PPid:"))
            parent = atoi(line.c_str() + 5);
        if (line.starts_with("TracerPid:")) {
            tracer = atoi(line.c_str() + 10);
            break;
        }
    }
    if (!parent)
        return {};
    auto supervisor = fs::path("/proc") / std::to_string(parent);
    if (!same_launcher(supervisor, self))
        return {};
    if(tracer!=parent && (tracer || !sud_child_identity(proc,parent)))return {};
    // The supervisor retains the original launch arguments and cwd while the
    // Mach-O child can freely change both.
    std::ifstream cmd(supervisor / "cmdline", std::ios::binary);
    std::string arg;
    if (!std::getline(cmd, arg, '\0') || !std::getline(cmd, arg, '\0') ||
        (arg != "run" && arg != "__task") || !std::getline(cmd, arg, '\0'))
        return {};
    // Launcher options can appear in any order before the app path.
    while(arg=="--runtime"||arg=="--guest-target"||arg=="--arch")
        if(!std::getline(cmd,arg,'\0')||!std::getline(cmd,arg,'\0'))return {};
    std::error_code ec;
    auto path = fs::canonical(supervisor / "cwd" / arg, ec);
    return ec ? fs::path() : app_root(path);
}
uint64_t start_ticks(int pid) { return supervised_start_ticks(pid); }

int terminate_process(int pid, uint64_t start, int wait) {
    if (pid <= 0 || !start) return EINVAL;
    const int fd = static_cast<int>(syscall(SYS_pidfd_open, pid, 0));
    if (fd < 0) return darwin_errno(errno);
    int error = 0;
    if (supervised_start_ticks(pid) != start) error = ESRCH;
    if (!error && syscall(SYS_pidfd_send_signal, fd, SIGTERM, nullptr, 0) < 0) error = errno;
    if (!error && wait) {
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(3);
        pollfd descriptor{fd, POLLIN, 0};
        for (;;) {
            const auto remaining = std::chrono::ceil<std::chrono::milliseconds>(deadline - std::chrono::steady_clock::now());
            if (remaining.count() <= 0) { error = ETIMEDOUT; break; }
            const int status = poll(&descriptor, 1, static_cast<int>(remaining.count()));
            if (status > 0) break;
            if (status == 0) { error = ETIMEDOUT; break; }
            if (errno != EINTR) { error = errno; break; }
        }
    }
    close(fd);
    return error ? darwin_errno(error) : 0;
}

void visit_apps(mine_app_visitor visitor, void *context) {
    auto current = app_root(active_loader->executable);
    if (!current.empty() && visitor(current.c_str(), getpid(), context))
        return;
    struct stat launcher{};
    if (discovery_stat("/proc/self/exe", &launcher))
        return;
    const int selfPID = getpid();
    const uid_t effectiveUID = geteuid();
    std::error_code ec;
    for (fs::directory_iterator it("/proc", ec), end; !ec && it != end; it.increment(ec)) {
        auto path = it->path();
        auto name = path.filename().string();
        if (name.empty() || name.find_first_not_of("0123456789") != std::string::npos)
            continue;
        int pid = atoi(name.c_str());
        struct stat owner{};
        if (pid == selfPID || discovery_stat(path.c_str(), &owner) || owner.st_uid != effectiveUID ||
            !same_launcher(path, launcher))
            continue;
        auto bundle = supervised_bundle(path, launcher);
        if (!bundle.empty() && visitor(bundle.c_str(), pid, context))
            return;
    }
}
} // namespace
uintptr_t app_discovery_symbol(const std::string &name) {
    if (name=="_mine_host_app_start_ticks") return reinterpret_cast<uintptr_t>(&start_ticks);
    if (name=="_mine_host_app_terminate") return reinterpret_cast<uintptr_t>(&terminate_process);
    return name == "_mine_host_visit_running_apps" ? reinterpret_cast<uintptr_t>(&visit_apps) : 0;
}
} // namespace mine
