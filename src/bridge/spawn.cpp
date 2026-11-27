// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/spawn_abi.h"
#include "../launcher/exec_signals.hpp"
#include "../launcher/supervisor.hpp"
#include "filesystem.hpp"
#include "namespace_path.hpp"
#include "process.hpp"
#include "signals.hpp"
#include <algorithm>
#include <cerrno>
#include <fcntl.h>
#include <new>
#include <set>
#include <string_view>
#include <vector>

namespace mine {
namespace {
constexpr size_t darwin_path_max = 1024;

struct FileActions {
    posix_spawn_file_actions_t value;
    int error = posix_spawn_file_actions_init(&value);
    ~FileActions() { if (!error) posix_spawn_file_actions_destroy(&value); }
};

struct Attributes {
    posix_spawnattr_t value;
    int error = posix_spawnattr_init(&value);
    ~Attributes() { if (!error) posix_spawnattr_destroy(&value); }
};

sigset_t spawn_signals(uint32_t mask) {
    sigset_t result;
    sigemptyset(&result);
    for (int signal = 1; signal < 32; ++signal) {
        if (!(mask & (uint32_t(1) << (signal - 1))))
            continue;
        const int native = canonical_signal_number(signal);
        if (native > 0)
            sigaddset(&result, native);
    }
    return result;
}

int configure_attributes(Attributes &native, const mine_spawn_attributes &guest) {
    constexpr unsigned supported = MINE_SPAWN_RESETIDS | MINE_SPAWN_SETPGROUP | MINE_SPAWN_SETSIGDEF |
                                   MINE_SPAWN_SETSIGMASK | MINE_SPAWN_SETSID | MINE_SPAWN_CLOEXEC_DEFAULT;
    const unsigned flags = static_cast<uint16_t>(guest.flags);
    if (flags & ~supported)
        return ENOTSUP;
    short out = 0;
    if (flags & MINE_SPAWN_RESETIDS)
        out |= POSIX_SPAWN_RESETIDS;
    if (flags & MINE_SPAWN_SETPGROUP) {
        if (int error = posix_spawnattr_setpgroup(&native.value, guest.process_group))
            return error;
        out |= POSIX_SPAWN_SETPGROUP;
    }
    if (flags & MINE_SPAWN_SETSID)
        out |= POSIX_SPAWN_SETSID;
    if (flags & MINE_SPAWN_SETSIGDEF) {
        auto set = spawn_signals(guest.signal_default);
        if (int error = posix_spawnattr_setsigdefault(&native.value, &set))
            return error;
        out |= POSIX_SPAWN_SETSIGDEF;
    }
    if (flags & MINE_SPAWN_SETSIGMASK) {
        auto set = spawn_signals(guest.signal_mask);
        if (int error = posix_spawnattr_setsigmask(&native.value, &set))
            return error;
        out |= POSIX_SPAWN_SETSIGMASK;
    }
    return posix_spawnattr_setflags(&native.value, out);
}

int add_action(posix_spawn_file_actions_t *actions, const mine_spawn_action &entry) {
    switch (entry.kind) {
    case MINE_SPAWN_CLOSE:
        // glibc ignores an in-range EBADF on close. Darwin reports it.
        if (int error = posix_spawn_file_actions_adddup2(actions, entry.fd, entry.fd))
            return error;
        return posix_spawn_file_actions_addclose(actions, entry.fd);
    case MINE_SPAWN_DUP2:
        return posix_spawn_file_actions_adddup2(actions, entry.fd, entry.target);
    case MINE_SPAWN_INHERIT:
        return posix_spawn_file_actions_adddup2(actions, entry.fd, entry.fd);
    case MINE_SPAWN_OPEN: {
        const int flags = native_open_flags(entry.flags);
        if (flags < 0)
            return EINVAL;
        // Darwin lock-on-open has no Linux open() flag.
        if (entry.flags & 0x30)
            return ENOTSUP;
        NamespacePath path(entry.path, AT_FDCWD,
                           !(flags & O_NOFOLLOW) && !((flags & O_CREAT) && (flags & O_EXCL)));
        if (path.error())
            return path.error();
        return posix_spawn_file_actions_addopen(actions, entry.fd, path.get(), flags, entry.mode);
    }
    default:
        return EINVAL;
    }
}

int close_other_descriptors(posix_spawn_file_actions_t *actions, const std::set<int> &keep) {
    // Close gaps after all ordered actions. closefrom also covers descriptors
    // opened concurrently in the parent after this action list was built.
    int next = 0;
    for (int fd : keep) {
        for (; next < fd; ++next)
            if (int error = posix_spawn_file_actions_addclose(actions, next))
                return error;
        next = fd + 1;
    }
    return posix_spawn_file_actions_addclosefrom_np(actions, next);
}

int spawn_one(pid_t &pid, const char *path, std::string &script,
              const posix_spawnattr_t *attributes, bool close_default, uint32_t mitigations,
              std::span<const mine_spawn_action> actions, std::span<const int> used_fds,
              char *const argv[], char *const env[]) {
    NamespacePath name(path);
    if (name.error())
        return name.error();
    std::set<int> keep;
    if (close_default) {
        for (const auto &entry : actions) {
            if (entry.kind == MINE_SPAWN_CLOSE)
                keep.erase(entry.fd);
            else
                keep.insert(entry.kind == MINE_SPAWN_DUP2 ? entry.target : entry.fd);
        }
    }
    auto run = [&](const char *file, char *const args[]) {
        FileActions native;
        if (native.error) return native.error;
        for (const auto &entry : actions)
            if (int error = add_action(&native.value, entry)) return error;
        ExecSpawn child(used_fds, mitigations);
        if (int error = child.prepare(&native.value)) return error;
        if (close_default) {
            auto retained = keep;
            if (int fd = child.report_fd(); fd >= 0) retained.insert(fd);
            if (int error = close_other_descriptors(&native.value, retained)) return error;
        }
        return child.spawn(&pid, file, &native.value, attributes, args, env);
    };
    const char *executable = name.get();
    // Executable file actions can have side effects (for example O_TRUNC).
    // Identify a Mach-O before applying them so the launch only runs them once.
    bool is_macho;
    int validation = validate_macho_executable(executable, is_macho);
    if (is_macho) {
        if (::faccessat(AT_FDCWD, executable, X_OK, AT_EACCESS)) return errno;
        if (validation) return validation;
        if (attributes) {
            short flags = 0;
            if (int error = posix_spawnattr_getflags(attributes, &flags)) return error;
            if ((flags & POSIX_SPAWN_RESETIDS) &&
                (::getuid() != ::geteuid() || ::getgid() != ::getegid())) return ENOTSUP;
        }
        auto args = macho_launcher_arguments(executable, argv);
        return run("/proc/self/exe", args.data());
    }
    int error = run(executable, argv);
    if (error != ENOEXEC) return error;
    script = executable;
    return error;
}

int spawn_with_attributes(pid_t *out, const char *path, int search,
                          const mine_spawn_action *entries, size_t count, const mine_spawn_attributes *guest,
                          uint32_t mitigations, char *const argv[], char *const env[]) {
    if (!path)
        return darwin_errno(EFAULT);
    if (!*path)
        return darwin_errno(ENOENT);
    if (std::strlen(path) >= darwin_path_max)
        return darwin_errno(ENAMETOOLONG);
    if (mitigations & ~MINE_SPAWN_CSM_MASK)
        return darwin_errno(EINVAL);
    try {
        Attributes attributes;
        if (attributes.error)
            return darwin_errno(attributes.error);
        if (guest)
            if (int error = configure_attributes(attributes, *guest))
                return darwin_errno(error);
        const bool close_default = guest && (guest->flags & MINE_SPAWN_CLOEXEC_DEFAULT);
        const std::span<const mine_spawn_action> actions(entries, count);
        std::vector<int> used_fds;
        for (const auto &entry : actions) {
            used_fds.push_back(entry.fd);
            if (entry.kind == MINE_SPAWN_DUP2)
                used_fds.push_back(entry.target);
        }
        std::sort(used_fds.begin(), used_fds.end());
        char *empty_env[] = {nullptr};
        char empty_name[] = "";
        char *empty_argv[] = {empty_name, nullptr};
        pid_t pid = -1;
        std::string script;
        auto run = [&](const char *file, char *const args[]) {
            script.clear();
            int error = spawn_one(pid, file, script, guest ? &attributes.value : nullptr, close_default, mitigations,
                                  actions, used_fds, args,
                                  env ? env : empty_env);
            if (!error && out)
                *out = pid;
            return error;
        };
        char *const *args = argv && argv[0] ? argv : empty_argv;
        auto run_searched = [&](const char *file) {
            int error = run(file, args);
            if (error != ENOEXEC || script.empty())
                return error;
            std::string source = std::move(script);
            char shell[] = "sh";
            std::vector<char *> shell_args{argv && argv[0] ? argv[0] : shell, source.data()};
            if (argv && argv[0])
                for (size_t i = 1; argv[i]; ++i)
                    shell_args.push_back(argv[i]);
            shell_args.push_back(nullptr);
            return run("/bin/sh", shell_args.data());
        };
        if (!search || std::strchr(path, '/')) {
            int error = search ? run_searched(path) : run(path, args);
            return error < 0 ? -error : darwin_errno(error);
        }
        const std::string search_path = process_exec_path();
        bool denied = false;
        for (std::string_view rest(search_path);;) {
            auto separator = rest.find(':');
            auto directory = rest.substr(0, separator);
            std::string candidate(directory.empty() ? "." : directory);
            if (candidate.back() != '/')
                candidate.push_back('/');
            candidate += path;
            if (candidate.size() >= darwin_path_max)
                return darwin_errno(ENAMETOOLONG);
            int error = run_searched(candidate.c_str());
            if (error == EACCES)
                denied = true;
            else if (error != ENOENT && error != ENOTDIR)
                return error < 0 ? -error : darwin_errno(error);
            if (separator == rest.npos)
                break;
            rest.remove_prefix(separator + 1);
        }
        return darwin_errno(denied ? EACCES : ENOENT);
    } catch (const std::bad_alloc &) {
        return darwin_errno(ENOMEM);
    }
}
int spawn_process(pid_t *out, const char *path, int search,
                  const mine_spawn_action *entries, size_t count, const mine_spawn_attributes *guest,
                  char *const argv[], char *const env[]) {
    return spawn_with_attributes(out, path, search, entries, count, guest, 0, argv, env);
}
int spawn_process_csm(pid_t *out, const char *path, int search,
                      const mine_spawn_action *entries, size_t count, const mine_spawn_attributes_csm *guest,
                      char *const argv[], char *const env[]) {
    if (!guest)
        return darwin_errno(EINVAL);
    return spawn_with_attributes(out, path, search, entries, count, &guest->base, guest->mitigations, argv, env);
}
} // namespace

uintptr_t spawn_symbol(const std::string &name) {
    if (name == "_mine_host_posix_spawn")
        return reinterpret_cast<uintptr_t>(&spawn_process);
    if (name == "_mine_host_posix_spawn_csm")
        return reinterpret_cast<uintptr_t>(&spawn_process_csm);
    return 0;
}
} // namespace mine
