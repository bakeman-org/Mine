// SPDX-License-Identifier: MIT
#include "process.hpp"
#include "allocation.hpp"
#include "guest_target.hpp"
#include "kqueue.hpp"
#include "namespace_path.hpp"
#include "signals.hpp"
#include "sockets.hpp"
#include "vm.hpp"
#include "../system/threads.hpp"
#include "../launcher/exec_signals.hpp"
#include "../launcher/syscall_dispatch.hpp"
#include "../launcher/native_arena.h"
#include <sys/syscall.h>
#include <algorithm>
#include <array>
#include <charconv>
#include <dirent.h>
#include <elf.h>
#include <fcntl.h>
#include <unordered_map>
#include <sys/wait.h>
#include "../../sdk/include/libproc.h"
#include "../../sdk/include/mine/kinfo_abi.h"
#include "../../sdk/include/mine/sysctl_abi.h"
#include <fstream>
#include <sstream>
#include <string_view>
#include <sys/resource.h>
#include <sys/single_threaded.h>
#include <sys/uio.h>
#include <vector>
#include <set>
#include <utility>
#include <grp.h>
#include "../launcher/supervisor.hpp"
#include "loader.hpp"
#include <atomic>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <mutex>
#include <sys/auxv.h>
#include <unistd.h>
#include <limits>
#if defined(__i386__) || defined(__x86_64__)
#include <cpuid.h>
#endif

namespace mine {
extern thread_local int guest_errno;
namespace {
std::mutex environment_mutex;
char ***environment_slot = nullptr;
// Remember secure exec and credential changes for the lifetime of the guest.
std::atomic<bool> tainted{false};
bool forked_guest = false;
void host_process_init(int *argc, char ***argv, char ***environment, char **name) {
    std::lock_guard lock(environment_mutex);
    *argc = active_loader->argc;
    *argv = active_loader->argv;
    *environment = active_loader->envp;
    environment_slot = environment;
    *name = *argc && (*argv)[0] ? (*argv)[0] : const_cast<char *>("");
    if (auto slash = std::strrchr(*name, '/'))
        *name = slash + 1;
    tainted = getauxval(AT_SECURE) || getuid() != geteuid() || getgid() != getegid();
}
char **environment_locked() {
    return environment_slot ? *environment_slot : active_loader->envp;
}
int host_environment(int operation, const char *name, const char *value, int overwrite) {
    // Linux's putenv("NAME") removes a variable; Darwin UNIX03 rejects it.
    if (!name || !*name ||
        (operation == 2 ? !std::strchr(name, '=') : std::strchr(name, '=') != nullptr) ||
        (operation == 0 && !value)) {
        guest_errno = 22;
        return -1;
    }
    std::lock_guard lock(environment_mutex);
    // These arrays contain only ABI-identical char pointers. The guest's CRT
    // slot is authoritative, including direct _NSGetEnviron replacements.
    ::environ = environment_locked();
    int status = operation == 0   ? ::setenv(name, value, overwrite)
                 : operation == 1 ? ::unsetenv(name)
                                  : ::putenv(const_cast<char *>(name));
    if (environment_slot)
        *environment_slot = ::environ;
    if (status)
        guest_errno = darwin_errno(errno);
    return status;
}
static_assert(sizeof(kinfo_proc) == 648 && offsetof(kinfo_proc, kp_eproc) == 296);
static_assert(offsetof(extern_proc, p_flag) == 32 && offsetof(extern_proc, p_comm) == 243);
static_assert(offsetof(eproc, e_ppid) == 264);
int process_birth_time(uint64_t start, int64_t &seconds, int32_t &microseconds) {
    timespec realtime{}, uptime{};
    if (mine_native_bridge_syscall(SYS_clock_gettime, CLOCK_REALTIME, reinterpret_cast<long>(&realtime), 0, 0, 0, 0) ||
        mine_native_bridge_syscall(SYS_clock_gettime, CLOCK_BOOTTIME, reinterpret_cast<long>(&uptime), 0, 0, 0, 0))
        return errno;
    static const long ticks = sysconf(_SC_CLK_TCK);
    if (ticks <= 0) return EIO;
    const auto hertz = static_cast<uint64_t>(ticks);
    seconds = realtime.tv_sec - uptime.tv_sec + static_cast<int64_t>(start / hertz);
    const int64_t usec = (realtime.tv_nsec - uptime.tv_nsec) / 1000 +
                         static_cast<int64_t>((start % hertz) * 1000000 / hertz);
    seconds += usec / 1000000;
    microseconds = usec % 1000000;
    if (microseconds < 0) {
        microseconds += 1000000;
        --seconds;
    }
    return 0;
}
int host_current_kinfo(kinfo_proc *record) {
    kinfo_proc info{};
    auto &p = info.kp_proc;
    auto &e = info.kp_eproc;
    p.p_pid = getpid();
    p.p_stat = 2; // SRUN: the querying guest thread is executing.
    p.p_flag = 0x4; // P_LP64. Exclusive SUD is TracerPid=0; ptrace fallback stays outside the guest.
    p.p_nice = getpriority(PRIO_PROCESS, 0);
    auto name = active_loader->executable.filename().string();
    std::snprintf(p.p_comm, sizeof(p.p_comm), "%s", name.c_str());
    // Field 22 is the process start tick; the parenthesized comm may contain spaces.
    std::ifstream stat("/proc/self/stat");
    std::string line, field;
    if (!std::getline(stat, line) || line.rfind(')') == std::string::npos)
        return darwin_errno(EIO);
    std::istringstream fields(line.substr(line.rfind(')') + 1));
    for (int i = 3; i < 22; ++i)
        fields >> field;
    uint64_t start;
    if (!(fields >> start)) return darwin_errno(EIO);
    if (int error = process_birth_time(start, p.p_starttime.seconds, p.p_starttime.microseconds))
        return darwin_errno(error);
    rusage usage{};
    if (mine_native_bridge_syscall(SYS_getrusage, RUSAGE_SELF, reinterpret_cast<long>(&usage), 0, 0, 0, 0))
        return darwin_errno(errno);
    int64_t cpu = (usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000000LL +
                  usage.ru_utime.tv_usec + usage.ru_stime.tv_usec;
    p.p_rtime = {cpu / 1000000, int32_t(cpu % 1000000), 0};
    e.e_ppid = getppid();
    e.e_pgid = getpgrp();
    gid_t egid;
    if (getresuid(&e.real_uid, &e.effective_uid, &e.saved_uid) ||
        getresgid(&e.real_gid, &egid, &e.saved_gid))
        return darwin_errno(errno);
    e.groups[e.group_count++] = egid;
    int count = getgroups(0, nullptr);
    if (count < 0) return darwin_errno(errno);
    std::vector<gid_t> groups(count);
    if (count && getgroups(count, groups.data()) < 0) return darwin_errno(errno);
    for (auto group : groups)
        if (group != egid && e.group_count < 16)
            e.groups[e.group_count++] = group;
    *record = info;
    return 0;
}
int host_issetugid() {
    if (getauxval(AT_SECURE) || getuid() != geteuid() || getgid() != getegid())
        tainted.store(true, std::memory_order_relaxed);
    return tainted.load(std::memory_order_relaxed);
}
int host_setuid(uid_t uid) {
    constexpr uid_t unchanged = static_cast<uid_t>(-1);
    if (uid == unchanged) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }

    uid_t real, effective, saved;
    if (::getresuid(&real, &effective, &saved)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    bool privileged = effective == 0;
    if (!privileged && uid != real && uid != saved) {
        guest_errno = darwin_errno(EPERM);
        return -1;
    }

    // libc applies the change to every Linux thread. Darwin updates the real
    // and saved IDs only for a privileged caller.
    const uid_t permanent = privileged ? uid : unchanged;
    if (::setresuid(permanent, uid, permanent)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    if (uid != effective || (privileged && (uid != real || uid != saved)))
        tainted.store(true, std::memory_order_relaxed);
    return 0;
}
int host_seteuid(uid_t euid) {
    constexpr uid_t unchanged = static_cast<uid_t>(-1);
    if (euid == unchanged) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if (::setresuid(unchanged, euid, unchanged)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    tainted.store(true, std::memory_order_relaxed);
    return 0;
}
int host_setegid(gid_t egid) {
    constexpr gid_t unchanged = static_cast<gid_t>(-1);
    if (egid == unchanged) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if (::setresgid(unchanged, egid, unchanged)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    tainted.store(true, std::memory_order_relaxed);
    return 0;
}
int host_setgid(gid_t gid) {
    constexpr gid_t unchanged = static_cast<gid_t>(-1);
    if (gid == unchanged) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    gid_t real, effective, saved;
    if (::getresgid(&real, &effective, &saved)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    bool privileged = effective == 0;
    if (!privileged && gid != real && gid != saved) {
        guest_errno = darwin_errno(EPERM);
        return -1;
    }
    const gid_t permanent = privileged ? gid : unchanged;
    if (::setresgid(permanent, gid, permanent)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    if (gid != effective || (privileged && (gid != real || gid != saved)))
        tainted.store(true, std::memory_order_relaxed);
    return 0;
}
int host_getgroups(int count, gid_t *groups) {
    int result = ::getgroups(count, groups);
    if (result < 0) guest_errno = darwin_errno(errno);
    return result;
}
int host_setgroups(int count, const gid_t *groups) {
    if (::setgroups(size_t(count < 0 ? 0 : count), groups)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    return 0;
}
int host_initgroups(const char *name, gid_t base) {
    if (!name) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    if (::initgroups(name, base)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    return 0;
}
int host_getlogin(char *name, size_t length) {
    if (!name || !length) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    const char *login = ::getlogin();
    if (!login) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    const size_t needed = std::strlen(login);
    if (needed + 1 > length) {
        guest_errno = darwin_errno(ERANGE);
        return -1;
    }
    std::memcpy(name, login, needed + 1);
    return 0;
}
int host_getloadavg(double *averages, int count) {
    if (!averages || count < 0 || count > 3) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    const int result = ::getloadavg(averages, count);
    if (result < 0) guest_errno = darwin_errno(errno);
    return result;
}
int host_gethostname(char *name, size_t size) {
    int status = ::gethostname(name, size);
    if (status)
        guest_errno = darwin_errno(errno);
    return status;
}
int host_resource_limit(int operation, int resource, void *address) {
    // Darwin and Linux use different resource numbers and infinity encodings.
    // Change the executing process's real limits, not a detached guest table.
    constexpr uint64_t darwin_infinity = 0x7fffffffffffffffULL;
    const int resources[] = {RLIMIT_CPU, RLIMIT_FSIZE, RLIMIT_DATA, RLIMIT_STACK,
        RLIMIT_CORE, RLIMIT_AS, RLIMIT_MEMLOCK, RLIMIT_NPROC, RLIMIT_NOFILE};
    const unsigned index = static_cast<unsigned>(resource) & ~0x1000u;
    uint64_t values[2]{};
    struct rlimit limit{};
    static_assert(sizeof(rlim_t) == 8 && sizeof(values) == 16);
    if (operation == 1) {
        // A kernel-mediated copy preserves EFAULT for unmapped/guard pointers.
        iovec local{values, sizeof(values)}, remote{address, sizeof(values)};
        if (::process_vm_readv(::getpid(), &local, 1, &remote, 1, 0) != sizeof(values))
            return darwin_errno(EFAULT);
    }
    if (index >= sizeof(resources) / sizeof(*resources)) return darwin_errno(EINVAL);
    if (operation == 1) {
        limit.rlim_cur = values[0] == darwin_infinity ? RLIM_INFINITY : values[0];
        limit.rlim_max = values[1] == darwin_infinity ? RLIM_INFINITY : values[1];
        return ::setrlimit(resources[index], &limit) ? darwin_errno(errno) : 0;
    }
    if (::getrlimit(resources[index], &limit)) return darwin_errno(errno);
    values[0] = limit.rlim_cur >= darwin_infinity ? darwin_infinity : limit.rlim_cur;
    values[1] = limit.rlim_max >= darwin_infinity ? darwin_infinity : limit.rlim_max;
    iovec local{values, sizeof(values)}, remote{address, sizeof(values)};
    return ::process_vm_writev(::getpid(), &local, 1, &remote, 1, 0) == sizeof(values)
        ? 0 : darwin_errno(EFAULT);
}
int host_io_policy(int setting, int type, int scope, int policy) {
    // Darwin's disk classes ordered as Linux best effort tiers, plus idle.
    static constexpr int best_effort = 2 << 13;
    static constexpr int idle = 3 << 13;
    static constexpr int native[] = {0, best_effort, best_effort | 7, idle,
                                     best_effort | 6, best_effort | 4};
    auto failure = [](int error) { guest_errno = darwin_errno(error); return -1; };
    if (scope < 0 || scope > 2 || type < 0) return failure(EINVAL);
    if (type != 0 || scope == 2) return failure(ENOTSUP);
    if (setting && (policy < 0 || policy >= int(sizeof(native) / sizeof(*native))))
        return failure(EINVAL);
    constexpr int process_or_tid = 1; // IOPRIO_WHO_PROCESS also accepts a Linux TID.
    if (setting) {
        if (scope == 0) {
            int error = set_process_disk_priority(native[policy]);
            return error ? failure(error) : 0;
        }
        if (::syscall(SYS_ioprio_set, process_or_tid, 0, native[policy])) return failure(errno);
        return 0;
    }
    int value = 0;
    if (scope == 0) {
        if (int error = get_process_disk_priority(&value)) return failure(error);
    } else {
        value = ::syscall(SYS_ioprio_get, process_or_tid, 0);
        if (value < 0) return failure(errno);
    }
    switch (value >> 13) {
    case 0: return 0;
    case 1: return 1;
    case 2:
        if ((value & 7) < 4) return 1;
        if ((value & 7) == 4) return 5;
        return (value & 7) < 7 ? 4 : 2;
    case 3: return 3;
    default: return failure(ENOTSUP);
    }
}
int host_proc_name(int pid, void *buffer, uint32_t capacity) {
    // The Darwin long process name field occupies 32 bytes, including NUL.
    char name[32]{};
    auto fail_name = [](int error) {
        guest_errno = darwin_errno(error);
        return 0;
    };
    if (capacity < sizeof(name)) return fail_name(ENOMEM);
    if (!buffer) return fail_name(EFAULT);
    if (pid <= 0) return fail_name(ESRCH);

    pid_t self = ::getpid();
    if (pid == self && active_loader) {
        // The Linux executable is Mine. Return the running Mach-O's name.
        auto filename = active_loader->executable.filename().string();
        auto size = filename.copy(name, sizeof(name) - 1);
        name[size] = '\0';
    } else {
        char path[64];
        std::snprintf(path, sizeof(path), "/proc/%d/comm", pid);
        int fd = ::open(path, O_RDONLY | O_CLOEXEC);
        if (fd < 0) return fail_name(errno == ENOENT ? ESRCH : errno);
        ssize_t count;
        do { count = ::read(fd, name, sizeof(name) - 1); } while (count < 0 && errno == EINTR);
        int read_error = errno;
        ::close(fd);
        if (count <= 0) return fail_name(count < 0 ? read_error : ESRCH);
        if (name[count - 1] == '\n') name[count - 1] = '\0';
    }

    iovec local{name, sizeof(name)}, remote{buffer, sizeof(name)};
    if (::process_vm_writev(self, &local, 1, &remote, 1, 0) != sizeof(name))
        return fail_name(EFAULT);
    return static_cast<int>(std::strlen(name));
}
#if defined(__i386__) || defined(__x86_64__)
namespace {
// __get_cpuid cannot be used for leaf 7: the compiler builtin decides from the
// leaf number alone whether to report success, and its behaviour for
// subleaf-indexed leaves differs between compilers. Query the max basic leaf
// once, then execute CPUID explicitly so every leaf decides on its own output.
bool cpuid_count_checked(unsigned leaf,unsigned subleaf,unsigned *eax,unsigned *ebx,
                         unsigned *ecx,unsigned *edx) {
    static const unsigned max_leaf=[] {
        unsigned a=0,b=0,c=0,d=0;
        __cpuid(0,a,b,c,d);
        return a;
    }();
    if(leaf>max_leaf)return false;
    __cpuid_count(leaf,subleaf,*eax,*ebx,*ecx,*edx);
    return true;
}
}
#endif
int host_hardware_value(int32_t key,void *output,size_t *length) {
    if(!length)return darwin_errno(EFAULT);
    int32_t integer=0;
    uint64_t frequency=0;
    int64_t boot_seconds=0;
    uint32_t cache_size=0;
    uint64_t swap[3]={0,0,0};
    std::string model;
    const void *value=&integer;
    size_t bytes=sizeof(integer);
    switch(key) {
    case MINE_HARDWARE_CPU_TYPE:
#if defined(__i386__) || defined(__x86_64__)
        // hw.cputype describes the x86 hardware family, independently of the
        // Mach-O CPU_ARCH_ABI64 flag used by a 64-bit executable's load command.
        integer=7;
#else
        return darwin_errno(ENOENT);
#endif
        break;
    case MINE_HARDWARE_CPU_SUBTYPE:
#if defined(__i386__) || defined(__x86_64__)
        integer=3; // Generic x86 subtype; Mine's executable ABI is x86_64-all.
#else
        return darwin_errno(ENOENT);
#endif
        break;
    case MINE_HARDWARE_CPU64:
#if defined(__i386__) || defined(__x86_64__)
        {
            unsigned eax,ebx,ecx,edx;
            integer=__get_cpuid(0x80000001,&eax,&ebx,&ecx,&edx) && (edx&(1u<<29)) ? 1 : 0;
        }
#endif
        break;
    case MINE_HARDWARE_NCPU: {
        errno=0;long count=::sysconf(_SC_NPROCESSORS_CONF);
        if(count<=0)return darwin_errno(errno ? errno : EIO);
        if(count>std::numeric_limits<int32_t>::max())return darwin_errno(EOVERFLOW);
        integer=(int32_t)count;break;
    }
    case MINE_HARDWARE_LOGICAL_CPU: {
        errno=0;long count=::sysconf(_SC_NPROCESSORS_ONLN);
        if(count<=0)return darwin_errno(errno ? errno : EIO);
        if(count>std::numeric_limits<int32_t>::max())return darwin_errno(EOVERFLOW);
        integer=(int32_t)count;break;
    }
    case MINE_HARDWARE_PHYSICAL_CPU: {
        // Darwin separates physical cores from the number of schedulable
        // threads. Derive the real host core count from the topology instead
        // of repeating the logical processor count.
        std::ifstream file("/proc/cpuinfo");
        if(!file)return darwin_errno(errno ? errno : ENOENT);
        std::set<std::pair<std::string,std::string>> cores;
        std::string line,physical,core;
        bool saw_topology=false;
        auto flush=[&] {
            if(!physical.empty()&&!core.empty()){cores.emplace(physical,core);saw_topology=true;}
            physical.clear();core.clear();
        };
        while(std::getline(file,line)) {
            if(line.empty()){flush();continue;}
            size_t colon=line.find(':');
            if(colon==std::string::npos)continue;
            auto field=[&](const char *name) {
                size_t start=line.find(name);
                return start!=std::string::npos && start<colon;
            };
            if(field("physical id"))physical=line.substr(colon+1);
            else if(field("core id"))core=line.substr(colon+1);
        }
        flush();
        if(!saw_topology||cores.empty())return darwin_errno(ENOTSUP);
        if(cores.size()>static_cast<size_t>(std::numeric_limits<int32_t>::max()))
            return darwin_errno(EOVERFLOW);
        integer=static_cast<int32_t>(cores.size());break;
    }
    case MINE_HARDWARE_MODEL: {
        errno=0;std::ifstream file("/sys/class/dmi/id/product_name");
        if(!file)return darwin_errno(errno ? errno : ENOENT);
        if(!std::getline(file,model) || model.empty())return darwin_errno(ENOENT);
        if(model.back()=='\r')model.pop_back();
        if(model.empty())return darwin_errno(ENOENT);
        value=model.c_str();bytes=model.size()+1;break;
    }
    case MINE_HARDWARE_CPU_BRAND: {
#if defined(__i386__) || defined(__x86_64__)
        // CPUID 0x80000002..0x80000004 carry 48 bytes of the brand string.
        unsigned eax,ebx,ecx,edx;
        if(!__get_cpuid(0x80000000,&eax,&ebx,&ecx,&edx)||eax<0x80000004u)
            return darwin_errno(ENOENT);
        char brand[49]{};
        for(unsigned leaf=0;leaf<3;leaf++) {
            if(!__get_cpuid(0x80000002u+leaf,&eax,&ebx,&ecx,&edx))return darwin_errno(ENOENT);
            std::memcpy(brand+leaf*16,&eax,4);std::memcpy(brand+leaf*16+4,&ebx,4);
            std::memcpy(brand+leaf*16+8,&ecx,4);std::memcpy(brand+leaf*16+12,&edx,4);
        }
        std::string text(brand);
        while(!text.empty()&&text.front()==' ')text.erase(text.begin());
        while(!text.empty()&&text.back()==' ')text.pop_back();
        if(text.empty())return darwin_errno(ENOENT);
        model=std::move(text);value=model.c_str();bytes=model.size()+1;break;
#else
        return darwin_errno(ENOENT);
#endif
    }
    case MINE_HARDWARE_AVX1:
    case MINE_HARDWARE_AVX2:
    case MINE_HARDWARE_SSE4_1:
    case MINE_HARDWARE_SSE4_2:
    case MINE_HARDWARE_FMA:
    case MINE_HARDWARE_POPCNT:
    case MINE_HARDWARE_BMI1:
    case MINE_HARDWARE_BMI2:
    case MINE_HARDWARE_AVX512F:
    case MINE_HARDWARE_AES: {
#if defined(__i386__) || defined(__x86_64__)
        unsigned a1,b1,c1,d1;
        if(!cpuid_count_checked(1,0,&a1,&b1,&c1,&d1))return darwin_errno(ENOENT);
        // Vector extensions require the OS to have enabled their XSAVE state,
        // which is exactly what CPUID.1:ECX.OSXSAVE plus XCR0 report. Firmware
        // that withholds XCR0 must not be advertised as vector-capable.
        unsigned lo=0,hi=0;
        bool xsave=(c1&(1u<<27))!=0;
        if(xsave) {
            __asm__ __volatile__("xgetbv":"=a"(lo),"=d"(hi):"c"(0));
        }
        const bool sse_state=xsave&&(lo&0x2u);
        const bool avx_state=xsave&&(lo&0x6u)==0x6u;
        const bool avx512_state=xsave&&(lo&0xe6u)==0xe6u;
        switch(key) {
        case MINE_HARDWARE_SSE4_1: integer=(c1&(1u<<19))&&sse_state?1:0;break;
        case MINE_HARDWARE_SSE4_2: integer=(c1&(1u<<20))&&sse_state?1:0;break;
        case MINE_HARDWARE_POPCNT: integer=(c1&(1u<<23))?1:0;break;
        case MINE_HARDWARE_AES: integer=(c1&(1u<<25))?1:0;break;
        case MINE_HARDWARE_AVX1: integer=(avx_state&&(c1&(1u<<28)))?1:0;break;
        case MINE_HARDWARE_FMA: integer=(avx_state&&(c1&(1u<<12)))?1:0;break;
        default: {
            unsigned a7=0,b7=0,c7=0,d7=0;
            // Leaf 7 is subleaf-indexed; ask for subleaf 0 explicitly because a
            // plain leaf query is compiler-dependent and can report zeros.
            if(!cpuid_count_checked(7,0,&a7,&b7,&c7,&d7)){integer=0;break;}
            switch(key) {
            case MINE_HARDWARE_AVX2: integer=(avx_state&&(b7&(1u<<5)))?1:0;break;
            case MINE_HARDWARE_BMI1: integer=(b7&(1u<<3))?1:0;break;
            case MINE_HARDWARE_BMI2: integer=(b7&(1u<<8))?1:0;break;
            case MINE_HARDWARE_AVX512F: integer=(avx512_state&&(b7&(1u<<16)))?1:0;break;
            default: integer=0;break;
            }
            break;
        }
        }
#else
        return darwin_errno(ENOENT);
#endif
        break;
    }
    case MINE_HARDWARE_HYPERVISOR: {
#if defined(__i386__) || defined(__x86_64__)
        unsigned eax,ebx,ecx,edx;
        integer=__get_cpuid(1,&eax,&ebx,&ecx,&edx) && (ecx&(1u<<31)) ? 1 : 0;
#else
        return darwin_errno(ENOENT);
#endif
        break;
    }
    case MINE_HARDWARE_NPERFLEVELS:
        // A Linux host has one uniform performance tier, unlike the two or
        // three asymmetric tiers of Apple Silicon.
        integer=1;break;
    case MINE_HARDWARE_PERFLEVEL0_PHYSICALCPU: {
        size_t needed=sizeof(integer);
        int error=host_hardware_value(MINE_HARDWARE_PHYSICAL_CPU,&integer,&needed);
        if(error)return error;
        break;
    }
    case MINE_HARDWARE_PERFLEVEL0_NAME:
        model="Performance";value=model.c_str();bytes=model.size()+1;break;
    case MINE_HARDWARE_BOOTTIME: {
        // Boot time is derived from the host uptime, which is the same clock
        // the guest already reads through the monotonic services.
        errno=0;
        std::ifstream file("/proc/uptime");
        double uptime=0;
        if(!(file>>uptime))return darwin_errno(errno ? errno : ENOENT);
        time_t now=::time(nullptr);
        if(now==(time_t)-1)return darwin_errno(errno ? errno : EIO);
        double boot=static_cast<double>(now)-uptime;
        boot_seconds=static_cast<int64_t>(boot);
        value=&boot_seconds;bytes=sizeof(boot_seconds);break;
    }
    case MINE_HARDWARE_SWAP_USAGE: {
        // Linux reports swap in /proc/meminfo; Darwin's vm.swapusage carries
        // total, available and used byte counts.
        std::ifstream file("/proc/meminfo");
        if(!file)return darwin_errno(errno ? errno : ENOENT);
        uint64_t total_kb=0,free_kb=0;
        std::string line;
        while(std::getline(file,line)) {
            auto parse=[&](const char *name,uint64_t &out) {
                if(line.rfind(name,0)!=0)return false;
                const char *digits=line.c_str()+std::strlen(name);
                while(*digits==' '||*digits=='\t')++digits;
                errno=0;char *end=nullptr;
                unsigned long long kb=std::strtoull(digits,&end,10);
                if(end==digits||errno)return false;
                out=kb;return true;
            };
            parse("SwapTotal:",total_kb);
            parse("SwapFree:",free_kb);
        }
        if(total_kb>std::numeric_limits<uint64_t>::max()/1024)
            return darwin_errno(EOVERFLOW);
        if(free_kb>total_kb)free_kb=total_kb;
        swap[0]=total_kb*1024;
        swap[1]=free_kb*1024;
        swap[2]=swap[0]-swap[1];
        value=swap;bytes=sizeof(swap);break;
    }
    case MINE_HARDWARE_PAGE_SIZE: {
        // The host virtual memory page size; every Linux host in scope
        // reports it through sysconf, exactly like the CPU counts above.
        errno=0;long page=::sysconf(_SC_PAGESIZE);
        if(page<1)return darwin_errno(errno ? errno : EIO);
        if(page>std::numeric_limits<int32_t>::max())return darwin_errno(EOVERFLOW);
        integer=(int32_t)page;break;
    }
    case MINE_HARDWARE_CPUFAMILY: {
        // CPUID leaf 0: EAX major<<4 | minor. Darwin's hw.cpufamily keeps
        // the family, the model is in hw.cpusubtype's low bits; the value a
        // guest sees must be the host fact, not a fixed Apple family.
#if defined(__i386__) || defined(__x86_64__)
        unsigned a0,b0,c0,d0;
        integer=__get_cpuid(0,&a0,&b0,&c0,&d0) ? static_cast<int32_t>(a0) : 0;
#else
        return darwin_errno(ENOENT);
#endif
        break;
    }
    case MINE_HARDWARE_CACHELINE:
    case MINE_HARDWARE_L1ICACHESIZE:
    case MINE_HARDWARE_L1DCACHESIZE:
    case MINE_HARDWARE_L2CACHESIZE:
    case MINE_HARDWARE_L3CACHESIZE: {
        // Darwin's cache sysctls report per-core bytes; Linux publishes the
        // same facts under the host cpu0 cache topology.
        std::string cache_root="/sys/devices/system/cpu/cpu0/cache/index";
        auto cache_value=[&](unsigned level,const char *type)->uint32_t {
            uint32_t value=0;
            for(int index=0;index<32;index++) {
                std::string base=cache_root+std::to_string(index);
                std::string level_path=base+"/level",type_path=base+"/type",size_path=base+"/size";
                std::ifstream level_file(level_path);std::string level_line;
                if(!std::getline(level_file,level_line))continue;
                std::string level_number=level_line.substr(0,level_line.find_first_not_of("0123456789"));
                std::ifstream type_file(type_path);std::string type_line;
                std::getline(type_file,type_line);
                if(level_number!=std::to_string(level))continue;
                if(type && type_line.rfind(type,0)!=0)continue;
                std::ifstream size_file(size_path);std::string size_line;
                if(!std::getline(size_file,size_line))continue;
                size_t position=size_line.find_first_not_of("0123456789");
                unsigned long long factor=size_line.compare(position,1,"K")==0 ? 1024 :
                                      size_line.compare(position,1,"M")==0 ? 1024*1024 : 1;
                errno=0;char *end=nullptr;
                unsigned long long digits=strtoll(size_line.c_str(),&end,10);
                value=digits ? (uint32_t)(digits*factor) : 0;
                break;
            }
            return value;
        };
        if(key==MINE_HARDWARE_CACHELINE) {
            std::ifstream file(cache_root+"0/coherency_line_size");
            unsigned int line=0;
            if(!(file>>line)||!line)return darwin_errno(ENOENT);
            integer=static_cast<int32_t>(line);break;
        }
        cache_size=cache_value(key==MINE_HARDWARE_L1ICACHESIZE ? 1u : key==MINE_HARDWARE_L1DCACHESIZE ? 1u : key==MINE_HARDWARE_L2CACHESIZE ? 2u : 3u,
                                        key==MINE_HARDWARE_L1ICACHESIZE ? "Instruction" : key==MINE_HARDWARE_L1DCACHESIZE ? "Data" : nullptr);
        if(!cache_size)return darwin_errno(ENOENT);
        value=&cache_size;bytes=sizeof(cache_size);break;
    }
    case MINE_HARDWARE_CPU_FREQUENCY:
        // Prefer nominal/base frequency over a dynamic operating frequency.
        // All three sysfs interfaces express their actual values in kHz.
        for(const char *path:{"/sys/devices/system/cpu/cpu0/cpufreq/base_frequency",
                              "/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq",
                              "/sys/devices/system/cpu/cpu0/cpufreq/scaling_max_freq"}) {
            uint64_t khz=0;std::ifstream file(path);
            if(file>>khz && khz && khz<=std::numeric_limits<uint64_t>::max()/1000) {
                frequency=khz*1000;break;
            }
        }
        if(!frequency)return darwin_errno(ENOENT);
        value=&frequency;bytes=sizeof(frequency);break;
    default:return darwin_errno(ENOENT);
    }
    size_t capacity=*length;*length=bytes;
    if(!output)return 0;
    if(capacity<bytes)return darwin_errno(ENOMEM);
    std::memcpy(output,value,bytes);return 0;
}
void host_timezone(long *seconds_west, int *uses_dst, char **names) {
    std::lock_guard lock(environment_mutex);
    // Match getenv/setenv, including a directly replaced guest CRT environment.
    ::environ = environment_locked();
    ::tzset();
    *seconds_west = ::timezone;
    *uses_dst = ::daylight;
    names[0] = ::tzname[0];
    names[1] = ::tzname[1];
}
size_t host_environment_snapshot(char *out, size_t capacity) {
    std::lock_guard lock(environment_mutex);
    size_t size = 0;
    for (char **e = environment_locked(); e && *e; ++e) {
        size_t length = std::strlen(*e) + 1;
        if (out && size <= capacity && length <= capacity - size)
            std::memcpy(out + size, *e, length);
        size += length;
    }
    return size;
}
} // namespace
int process_issetugid() {
    return host_issetugid();
}
int replace_translated_environment(int operation,const char *name,const char *value,int overwrite,
                                   char **guestVector) {
    std::lock_guard lock(environment_mutex);
    int result=operation==0 ? ::setenv(name,value,overwrite)
        : operation==1 ? ::unsetenv(name) : ::putenv(const_cast<char *>(name));
    if (result) guest_errno=darwin_errno(errno);
    else active_loader->envp=guestVector;
    return result;
}
char *process_getenv(const char *name) {
    if (!name)
        return nullptr;
    // Darwin's finder treats the first '=' as the end of the lookup name.
    size_t length = std::strcspn(name, "=");
    std::lock_guard lock(environment_mutex);
    char **environment = environment_locked();
    for (char **entry = environment; entry && *entry; ++entry)
        if (!std::strncmp(*entry, name, length) && (*entry)[length] == '=')
            return *entry + length + 1;
    return nullptr;
}
static const char *exec_path_locked() {
    for (char **entry = environment_locked(); entry && *entry; ++entry)
        if (!std::strncmp(*entry, "PATH=", 5))
            return *entry + 5;
    return "/usr/bin:/bin:/usr/sbin:/sbin";
}
std::string process_exec_path() {
    std::lock_guard lock(environment_mutex);
    return exec_path_locked();
}
namespace {
std::mutex pipe_mutex;
std::unordered_map<FILE *, pid_t> owned_pipes;
struct ShellTools {
    fs::path directory;
    std::unordered_map<std::string,fs::path> paths;
    std::unordered_map<std::string,fs::path> absolute_paths;
    pid_t owner = getpid();
    ~ShellTools() {
        if (!directory.empty() && owner == getpid()) {
            std::error_code ignored;
            fs::remove_all(directory, ignored);
        }
    }
};
// Accessed under environment_mutex. All wrappers share the existing native
// exec bootstrap, and contain no application-specific command parsing.
std::unordered_map<std::string, std::unique_ptr<ShellTools>> shell_tools;
std::string native_executable() {
    char path[PATH_MAX];
    ssize_t n = ::readlink("/proc/self/exe", path, sizeof(path) - 1);
    if (n <= 0 || n == ssize_t(sizeof(path) - 1)) return {};
    return std::string(path, size_t(n));
}
ShellTools *runtime_shell_tools(const std::string &loader) {
    if (!active_loader) return nullptr;
    std::string key = active_loader->runtime.string() + ":" + std::to_string(active_loader->cpu);
    if (auto found = shell_tools.find(key); found != shell_tools.end()) return found->second.get();
    std::vector<std::pair<std::string,fs::path>> tools;
    for(const char *directory:{"usr/bin","usr/sbin"}) {
        std::error_code error;
        fs::directory_iterator iterator(active_loader->runtime/directory,error),end;
        while (!error && iterator != end) {
            if (iterator->is_regular_file(error)) {
                try {
                    MachO image(iterator->path(), active_loader->cpu);
                    if (image.filetype==2 && image.cpu==active_loader->cpu) tools.emplace_back(directory,iterator->path());
                } catch (const Error &) { /* Native files retain their normal PATH resolution. */ }
            }
            iterator.increment(error);
        }
    }
    auto value = std::make_unique<ShellTools>();
    if (!tools.empty()) {
        std::string pattern = "/tmp/mine-shell-tools-XXXXXX";
        if (!::mkdtemp(pattern.data())) throw std::system_error(errno, std::generic_category());
        value->directory = pattern;
        auto helper = fs::path(loader).parent_path() / "mine-exec-normalize";
        for (const auto &[directory,tool]:tools) {
            auto destination=value->directory/directory;
            fs::create_directories(destination);
            value->paths["/"+directory]=destination;
            auto wrapper = destination / tool.filename();
            if (::symlink(helper.c_str(), wrapper.c_str()))
                throw std::system_error(errno, std::generic_category());
            value->absolute_paths.emplace((fs::path("/") / directory / tool.filename()).string(),
                                          std::move(wrapper));
        }
    }
    auto *result = value.get();
    shell_tools.emplace(std::move(key), std::move(value));
    return result;
}
std::string shell_absolute_tool(std::string_view command, const ShellTools &tools) {
    constexpr std::string_view separators = " \t\r\n;|&()<>";
    size_t first = command.find_first_not_of(" \t\r\n");
    if (first == command.npos) return {};
    const char quote = command[first];
    const bool quoted = quote == '\'' || quote == '"';
    size_t start = first + quoted;
    size_t end = quoted ? command.find(quote, start) : command.find_first_of(separators, start);
    if (quoted && (end == command.npos ||
                   (end + 1 < command.size() && separators.find(command[end + 1]) == separators.npos)))
        return {};
    if (end == command.npos) end = command.size();
    auto path = command.substr(start, end - start);
    // Let the host shell handle expansions and compound words unchanged.
    if (!path.starts_with('/') || path.find_first_not_of(
            "/._-+0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz") != path.npos)
        return {};
    auto tool = tools.absolute_paths.find(std::string(path));
    if (tool == tools.absolute_paths.end()) return {};
    std::string result(command.substr(0, first));
    result += tool->second.native();
    result += command.substr(end + quoted);
    return result;
}
int wait_child(pid_t child) {
    int status;
    pid_t done;
    do {
        done = ::waitpid(child, &status, 0);
    } while (done < 0 && errno == EINTR);
    return done < 0 ? -1 : status;
}
int shell_spawn(pid_t *pid, const char *command, posix_spawn_file_actions_t *actions,
                const posix_spawnattr_t *attributes, ExecSpawn &spawn) {
    char *args[] = {const_cast<char *>("sh"), const_cast<char *>("-c"), const_cast<char *>("--"),
                    const_cast<char *>(command), nullptr};
    // The authoritative environment remains stable throughout libc's spawn.
    // Neither the shell lifetime nor the wait holds this lock.
    std::lock_guard lock(environment_mutex);
    try {
        const std::string loader = native_executable();
        ShellTools *tools = runtime_shell_tools(loader);
        if (!tools || tools->directory.empty())
            return spawn.spawn(pid, "/bin/sh", actions, attributes, args, environment_locked());
        std::string rewritten = shell_absolute_tool(command, *tools);
        if (!rewritten.empty()) args[3] = rewritten.data();
        std::string path;
        for (std::string_view remaining(exec_path_locked());;) {
            auto colon = remaining.find(':');
            auto component = remaining.substr(0, colon);
            for(const auto &[directory,wrappers]:tools->paths)
                if(component==directory || component==(active_loader->runtime/directory.substr(1)).string()) {
                    path+=wrappers.string();path+=':';break;
                }
            path.append(component);
            if (colon == remaining.npos) break;
            path += ':'; remaining.remove_prefix(colon + 1);
        }
        std::vector<std::string> values;
        for (char **entry = environment_locked(); entry && *entry; ++entry)
            if (std::strncmp(*entry, "PATH=", 5) && std::strncmp(*entry, "MINE_SHELL_TOOL_", 16))
                values.emplace_back(*entry);
        values.push_back("PATH=" + path);
        values.push_back("MINE_SHELL_TOOL_LOADER=" + loader);
        values.push_back("MINE_SHELL_TOOL_RUNTIME=" + active_loader->runtime.string());
        values.push_back("MINE_SHELL_TOOL_DIRECTORY=" + tools->directory.string());
        values.push_back(std::string("MINE_SHELL_TOOL_TARGET=") + selected_guest_target());
        values.push_back(std::string("MINE_SHELL_TOOL_ENTRY=") +
                         (active_loader->cpu == cpu_arm64 ? "__exec_arm64" : "__exec"));
        std::vector<char *> environment;
        for (auto &value : values) environment.push_back(value.data());
        environment.push_back(nullptr);
        return spawn.spawn(pid, "/bin/sh", actions, attributes, args, environment.data());
    } catch (const std::bad_alloc &) { return ENOMEM; }
      catch (const std::system_error &error) { return error.code().value(); }
}
std::mutex system_mutex;
unsigned system_users = 0;
struct sigaction system_interrupt{}, system_quit{};
struct SystemSignals {
    sigset_t previous{}, canonical{};
    sigset_t defaults{};
    int error = 0;
    bool active = false;
    SystemSignals() {
        error = exec_signal_mask(&canonical);
        if (error)
            return;
        sigset_t child;
        sigemptyset(&child);
        sigaddset(&child, SIGCHLD);
        error = pthread_sigmask(SIG_BLOCK, &child, &previous);
        if (error)
            return;
        std::lock_guard lock(system_mutex);
        if (!system_users) {
            struct sigaction ignore{};
            ignore.sa_handler = SIG_IGN;
            sigemptyset(&ignore.sa_mask);
            if (sigaction(SIGINT, &ignore, &system_interrupt)) {
                error = errno;
            } else if (sigaction(SIGQUIT, &ignore, &system_quit)) {
                error = errno;
                sigaction(SIGINT, &system_interrupt, nullptr);
            }
        }
        if (error) {
            pthread_sigmask(SIG_SETMASK, &previous, nullptr);
            return;
        }
        ++system_users;
        active = true;
        sigemptyset(&defaults);
        if (system_interrupt.sa_handler != SIG_IGN)
            sigaddset(&defaults, SIGINT);
        if (system_quit.sa_handler != SIG_IGN)
            sigaddset(&defaults, SIGQUIT);
    }
    ~SystemSignals() {
        if (!active)
            return;
        {
            std::lock_guard lock(system_mutex);
            if (!--system_users) {
                sigaction(SIGINT, &system_interrupt, nullptr);
                sigaction(SIGQUIT, &system_quit, nullptr);
            }
        }
        pthread_sigmask(SIG_SETMASK, &previous, nullptr);
    }
};
int normalized_system(const char *command) {
    SystemSignals signals;
    if (signals.error) {
        errno = signals.error;
        return -1;
    }
    posix_spawnattr_t attributes;
    int error = posix_spawnattr_init(&attributes);
    if (error) {
        errno = error;
        return -1;
    }
    if (!error)
        error = posix_spawnattr_setsigmask(&attributes, &signals.canonical);
    if (!error)
        error = posix_spawnattr_setsigdefault(&attributes, &signals.defaults);
    if (!error)
        error =
            posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF);
    posix_spawn_file_actions_t actions;
    bool initialized = false;
    if (!error) {
        error = posix_spawn_file_actions_init(&actions);
        initialized = !error;
    }
    ExecSpawn spawn(-1);
    if (!error)
        error = spawn.prepare(&actions);
    pid_t child = -1;
    if (!error)
        error = shell_spawn(&child, command ? command : "exit 0", &actions, &attributes, spawn);
    if (initialized)
        posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    int status;
    if (error) {
        errno = error;
        status = 127 << 8;
    } else
        status = wait_child(child);
    if (!command)
        return status == 0;
    return status;
}
} // namespace
FILE *process_popen(const char *command, const char *mode) {
    // Use one owned fdopen stream representation for both backends. This keeps
    // pipe close/reopen and child ownership independent of host proc streams.
    if (!command || !mode || (std::strcmp(mode, "r") && std::strcmp(mode, "w"))) {
        errno = EINVAL;
        return nullptr;
    }
    // Serialize pipe creation/registration so a child closes every earlier
    // popen descriptor, without closing unrelated inheritable descriptors.
    std::lock_guard lock(pipe_mutex);
    int pair[2];
    if (pipe2(pair, O_CLOEXEC))
        return nullptr;
    bool reading = *mode == 'r';
    int parent = pair[reading ? 0 : 1], childfd = pair[reading ? 1 : 0];
    FILE *file = ::fdopen(parent, mode);
    if (!file) {
        int error = errno;
        close(pair[0]);
        close(pair[1]);
        errno = error;
        return nullptr;
    }
    int error = 0;
    int flags = fcntl(parent, F_GETFD);
    if (flags < 0 || fcntl(parent, F_SETFD, flags & ~FD_CLOEXEC) < 0)
        error = errno;
    if (!error)
        try {
            owned_pipes.emplace(file, -1);
        } catch (const std::bad_alloc &) {
            error = ENOMEM;
        }
    posix_spawn_file_actions_t actions;
    bool initialized = false;
    if (!error) {
        error = posix_spawn_file_actions_init(&actions);
        initialized = !error;
    }
    int target = reading ? STDOUT_FILENO : STDIN_FILENO;
    if (!error)
        error = posix_spawn_file_actions_adddup2(&actions, childfd, target);
    for (auto [other, pid] : owned_pipes) {
        if (error)
            break;
        int fd = ::fileno(other);
        if (fd != target)
            error = posix_spawn_file_actions_addclose(&actions, fd);
    }
    if (!error && childfd != target)
        error = posix_spawn_file_actions_addclose(&actions, childfd);
    ExecSpawn spawn(-1);
    if (!error)
        error = spawn.prepare(&actions);
    pid_t pid = -1;
    if (!error)
        error = shell_spawn(&pid, command, &actions, nullptr, spawn);
    if (initialized)
        posix_spawn_file_actions_destroy(&actions);
    close(childfd);
    if (error) {
        owned_pipes.erase(file);
        ::fclose(file);
        errno = error;
        return nullptr;
    }
    // Portable r/w popen descriptors are inheritable; future popen children
    // close them explicitly. Do not change the process-wide FD limit.
    owned_pipes.find(file)->second = pid;
    return file;
}
int process_pclose(FILE *file) {
    pid_t child = -1;
    {
        std::lock_guard lock(pipe_mutex);
        auto it = owned_pipes.find(file);
        if (it != owned_pipes.end()) {
            child = it->second;
            owned_pipes.erase(it);
        }
    }
    if (child < 0)
        return ::pclose(file);
    int closed = ::fclose(file), close_error = errno;
    int status = wait_child(child);
    if (closed) {
        errno = close_error;
        return -1;
    }
    return status;
}
FILE *process_freopen(const char *path, const char *mode, FILE *file) {
    pid_t child = -1;
    {
        std::lock_guard lock(pipe_mutex);
        auto it = owned_pipes.find(file);
        if (it != owned_pipes.end()) {
            child = it->second;
            owned_pipes.erase(it);
        }
    }
    FILE *result = ::freopen(path, mode, file);
    int saved = errno;
    if (child >= 0)
        (void)wait_child(child);
    errno = saved;
    return result;
}
int host_system(const char *command) {
    int status;
    if (sud_enabled())
        status = normalized_system(command);
    else {
        {
            std::lock_guard lock(environment_mutex);
            ::environ = environment_locked();
        }
        status = ::system(command);
    }
    if (status < 0) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    if (!command)
        return status;
    if (WIFSIGNALED(status))
        return guest_signal_number(WTERMSIG(status)) | (WCOREDUMP(status) ? 0x80 : 0);
    return WEXITSTATUS(status) << 8;
}
// Exact own non-cancelling identity boundaries; no libc/driver interposition.
static pid_t bridge_getpid(){return static_cast<pid_t>(mine_native_bridge_syscall(SYS_getpid,0,0,0,0,0,0));}
static pid_t bridge_getppid(){return static_cast<pid_t>(mine_native_bridge_syscall(SYS_getppid,0,0,0,0,0,0));}
static uid_t bridge_getuid(){return static_cast<uid_t>(mine_native_bridge_syscall(SYS_getuid,0,0,0,0,0,0));}
static uid_t bridge_geteuid(){return static_cast<uid_t>(mine_native_bridge_syscall(SYS_geteuid,0,0,0,0,0,0));}
static gid_t bridge_getgid(){return static_cast<gid_t>(mine_native_bridge_syscall(SYS_getgid,0,0,0,0,0,0));}
static gid_t bridge_getegid(){return static_cast<gid_t>(mine_native_bridge_syscall(SYS_getegid,0,0,0,0,0,0));}
struct ForkCallbacks {
    void (*prepare)();
    void (*parent)();
    void (*child)();
};
std::mutex fork_callbacks_mutex;
std::vector<ForkCallbacks> fork_callbacks;

int host_atfork(void (*prepare)(), void (*parent)(), void (*child)()) {
    try {
        std::lock_guard lock(fork_callbacks_mutex);
        fork_callbacks.push_back({prepare, parent, child});
        return 0;
    } catch (const std::bad_alloc &) {
        return darwin_errno(ENOMEM);
    }
}

pid_t fork_guest(bool run_callbacks) {
    // ptrace only follows this launcher's original task and its threads.
    // The SUD child can restore its own syscall dispatcher without a tracer.
    if (!sud_enabled()) {
        guest_errno = darwin_errno(ENOTSUP);
        return -1;
    }
    std::vector<ForkCallbacks> callbacks;
    if (run_callbacks) {
        try {
            std::lock_guard lock(fork_callbacks_mutex);
            callbacks = fork_callbacks;
        } catch (const std::bad_alloc &) {
            guest_errno = darwin_errno(ENOMEM);
            return -1;
        }
    }
    for (auto it = callbacks.rbegin(); it != callbacks.rend(); ++it)
        if (it->prepare)
            it->prepare();

    // A guest SIGCHLD handler can write to a pipe while the VM snapshot is
    // being copied. Defer guest callbacks until all fork locks are released.
    // Keep hardware faults and the native syscall-dispatch signal deliverable.
    sigset_t asynchronous = native_signal_set(0x7fffffff);
    // The raw kernel mask uses this carrier for the guest's SIGSYS.
    sigaddset(&asynchronous, SIGSTKFLT);
    for (int signal : {SIGBUS, SIGFPE, SIGILL, SIGSEGV, SIGTRAP, SIGSYS})
        sigdelset(&asynchronous, signal);
    uint64_t caller_mask = 0;
    long mask_status = mine_arena_syscall(SYS_rt_sigprocmask, SIG_BLOCK,
        reinterpret_cast<long>(&asynchronous), reinterpret_cast<long>(&caller_mask),
        sizeof(caller_mask), 0, 0);
    if (mask_status < 0) {
        for (auto &entry : callbacks)
            if (entry.parent) entry.parent();
        guest_errno = darwin_errno(static_cast<int>(-mask_status));
        return -1;
    }

    active_loader->mutex.lock();
    environment_mutex.lock();
    fork_callbacks_mutex.lock();
    sockets_fork_prepare();
    kqueue_fork_prepare();
    threads_fork_prepare();
    allocation_fork_prepare();
    VMForkState *vm = nullptr;
    int error = vm_fork_prepare(vm);
    void *snapshot = error ? nullptr : guest_ranges_for_fork();
    uint64_t mask;
    if (!error)
        error = snapshot ? mine_arena_fork_begin(&mask) : errno;
    const bool dispatch_paused = error == 0;
    pid_t pid = -1;
    if (dispatch_paused) {
        pid = ::fork();
        error = pid < 0 ? errno : 0;
    }
    const bool child = pid == 0;
    if (snapshot)
        guest_ranges_fork_done(snapshot, child);
    if (vm)
        vm_fork_finish(vm, child);
    allocation_fork_finish(child);
    if (child) {
        forked_guest = true;
        threads_fork_child();
    } else {
        threads_fork_parent();
    }
    kqueue_fork_finish(child);
    sockets_fork_finish(child);
    if (child) {
        new (&fork_callbacks_mutex) std::mutex;
        new (&environment_mutex) std::mutex;
        new (&active_loader->mutex) std::recursive_mutex;
    } else {
        fork_callbacks_mutex.unlock();
        environment_mutex.unlock();
        active_loader->mutex.unlock();
    }
    if (dispatch_paused && mine_arena_fork_attach(child))
        ::_exit(125);
    mine_arena_fork_restore(caller_mask);
    for (auto &entry : callbacks) {
        auto callback = child ? entry.child : entry.parent;
        if (callback)
            callback();
    }
    if (pid < 0)
        guest_errno = darwin_errno(error);
    return pid;
}

pid_t host_fork() { return fork_guest(true); }
pid_t host_vfork() {
    // Suspend the caller until child exec/exit. Private VM permits the child
    // to enter the loader and translate libc without corrupting the parent.
    int release[2];
    if (::pipe2(release, O_CLOEXEC)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    pid_t child = fork_guest(false);
    if (child == 0) {
        ::close(release[0]);
        return 0;
    }
    ::close(release[1]);
    if (child > 0) {
        char unused;
        while (::read(release[0], &unused, 1) < 0 && errno == EINTR) {}
    }
    ::close(release[0]);
    return child;
}

int validate_macho_executable(const char *path, bool &is_macho) {
    is_macho = false;
    uint32_t magic = 0;
    int fd = ::open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
    if (fd < 0) return errno;
    ssize_t count;
    do {
        count = ::read(fd, &magic, sizeof(magic));
    } while (count < 0 && errno == EINTR);
    int read_error = count < 0 ? errno : 0;
    ::close(fd);
    if (read_error) return read_error;
    is_macho = count == sizeof(magic) && macho_file_magic(magic);
    if (!is_macho) return 0;
    if (!active_loader || (active_loader->cpu != cpu_arm64 && !sud_enabled())) return ENOTSUP;
    // The Linux kernel checked execute permission before returning ENOEXEC.
    // Mine does not adopt another file owner's identity on guest exec.
    struct stat file{};
    if (::stat(path, &file))
        return errno;
    if (file.st_mode & (S_ISUID | S_ISGID))
        return ENOTSUP;
    try {
        // A universal child follows the parent's selected ISA. Translated
        // children start a fresh interpreter/JIT process and need no SUD.
        MachO image(path, active_loader->cpu);
        if ((image.cpu == cpu_arm64 && (image.subtype & 0xffffff) > 1) ||
            (image.cpu == cpu_x86_64 && (image.subtype & 0xffffff) != 3))
            return -86; // Darwin EBADARCH has no native errno equivalent.
        if (image.filetype != 2 || image.encrypted || (!image.entry && !image.unixthread) ||
            (image.unixthread && (!image.unixthread->pc || !image.unixthread->default_state)))
            return ENOEXEC;
    } catch (const Error &error) {
        if (error.code == "architecture") return -86;
        return ENOEXEC;
    }
    return 0;
}
std::vector<char *> macho_launcher_arguments(const char *path, char *const argv[]) {
    const char *entry = active_loader->cpu == cpu_arm64 ? "__exec_arm64" : "__exec";
    std::vector<char *> args{const_cast<char *>("mine"), const_cast<char *>(entry),
                             const_cast<char *>(active_loader->runtime.c_str()),
                             const_cast<char *>(selected_guest_target()), const_cast<char *>(path)};
    if (argv)
        for (size_t i = 0; argv[i]; ++i)
            args.push_back(argv[i]);
    args.push_back(nullptr);
    return args;
}

int exec_one(const char *path, char *const argv[], char *const envp[], std::string *shell_script) {
    NamespacePath name(path);
    if (name.error())
        return name.error();
    std::string utility;
    if (active_loader) {
        for(const char *directory:{"usr/bin","usr/sbin"}) {
            std::string prefix=std::string("/")+directory+"/";
            if(!std::string_view(path).starts_with(prefix))continue;
            std::string_view leaf(path+prefix.size());
            if (leaf.find('/')==leaf.npos && leaf!="." && leaf!="..") {
                auto installed=active_loader->runtime/directory/leaf;
                struct stat info{};
                if(!::lstat(installed.c_str(),&info) && S_ISREG(info.st_mode))utility=installed.native();
            }
            break;
        }
    }
    const char *native = utility.empty() ? name.get() : utility.c_str();
    const bool single = __libc_single_threaded || (forked_guest && threads_fork_child_is_single());
    const int error = exec_native_image(native, argv, envp, single);
    if (error == ENOEXEC) {
        bool is_macho;
        if (int validation = validate_macho_executable(native, is_macho))
            return is_macho ? validation : error;
        if (is_macho) {
            // Reenter the ELF loader in the caller's existing PID.
            auto args = macho_launcher_arguments(native, argv);
            return exec_native_image("/proc/self/exe", args.data(), envp, single);
        }
        if (shell_script)
            *shell_script = native;
    }
    return error;
}

int exec_search(const char *file, char *const argv[], char *const envp[], std::string_view path) {
    auto candidate = [&](const char *name) {
        std::string script;
        int error = exec_one(name, argv, envp, &script);
        if (error != ENOEXEC || script.empty())
            return error;
        char shell[] = "sh";
        std::vector<char *> args{argv && argv[0] ? argv[0] : shell, script.data()};
        if (argv && argv[0])
            for (size_t i = 1; argv[i]; ++i)
                args.push_back(argv[i]);
        args.push_back(nullptr);
        return exec_one("/bin/sh", args.data(), envp, nullptr);
    };
    if (std::strchr(file, '/'))
        return candidate(file);
    bool denied = false;
    for (std::string_view remaining(path);;) {
        auto colon = remaining.find(':');
        auto directory = remaining.substr(0, colon);
        std::string name(directory.empty() ? "." : directory);
        if (name.back() != '/')
            name.push_back('/');
        name += file;
        if (name.size() < 1024) {
            int error = candidate(name.c_str());
            if (error == EACCES)
                denied = true;
            else if (error != ENOENT && error != ENOTDIR && error != ELOOP && error != ENAMETOOLONG)
                return error;
        }
        if (colon == remaining.npos)
            break;
        remaining.remove_prefix(colon + 1);
    }
    return denied ? EACCES : ENOENT;
}

int execute_guest(const char *path, char *const argv[], char *const envp[], bool search) {
    if (!path) {
        guest_errno = darwin_errno(EFAULT);
        return -1;
    }
    if (!*path) {
        guest_errno = darwin_errno(ENOENT);
        return -1;
    }
    if (std::strlen(path) >= 1024) {
        guest_errno = darwin_errno(ENAMETOOLONG);
        return -1;
    }
    try {
        int error;
        if (search) {
            std::lock_guard lock(environment_mutex);
            error = exec_search(path, argv, environment_locked(), exec_path_locked());
        } else {
            error = exec_one(path, argv, envp, nullptr);
        }
        guest_errno = error < 0 ? -error : darwin_errno(error);
    } catch (const std::bad_alloc &) {
        guest_errno = darwin_errno(ENOMEM);
    }
    return -1;
}
int host_execve(const char *path, char *const argv[], char *const envp[]) {
    return execute_guest(path, argv, envp, false);
}
int host_execvp(const char *path, char *const argv[]) {
    return execute_guest(path, argv, nullptr, true);
}
int host_setpgid(pid_t pid, pid_t pgid) {
    if (::setpgid(pid, pgid)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    return 0;
}
pid_t host_setsid() {
    pid_t result = ::setsid();
    if (result < 0)
        guest_errno = darwin_errno(errno);
    return result;
}
int host_getrusage(int who, DarwinRusage *out) {
    if (!out) {
        guest_errno = darwin_errno(EFAULT);
        return -1;
    }
    if (who != 0 && who != -1) {
        guest_errno = darwin_errno(EINVAL);
        return -1;
    }
    rusage usage{};
    if (::getrusage(who == 0 ? RUSAGE_SELF : RUSAGE_CHILDREN, &usage)) {
        guest_errno = darwin_errno(errno);
        return -1;
    }
    auto convert = [](const timeval &value) {
        DarwinTimeval out{value.tv_sec, static_cast<int32_t>(value.tv_usec), 0};
        return out;
    };
    DarwinRusage result{};
    result.utime = convert(usage.ru_utime);
    result.stime = convert(usage.ru_stime);
    result.maxrss = usage.ru_maxrss * 1024;
    result.ixrss = usage.ru_ixrss;
    result.idrss = usage.ru_idrss;
    result.isrss = usage.ru_isrss;
    result.minflt = usage.ru_minflt;
    result.majflt = usage.ru_majflt;
    result.nswap = usage.ru_nswap;
    result.inblock = usage.ru_inblock;
    result.oublock = usage.ru_oublock;
    result.msgsnd = usage.ru_msgsnd;
    result.msgrcv = usage.ru_msgrcv;
    result.nsignals = usage.ru_nsignals;
    result.nvcsw = usage.ru_nvcsw;
    result.nivcsw = usage.ru_nivcsw;
    *out = result;
    return 0;
}

namespace {
static_assert(sizeof(proc_bsdinfo) == 136 && offsetof(proc_bsdinfo, pbi_start_tvsec) == 120);
static_assert(sizeof(proc_bsdshortinfo) == 64 && offsetof(proc_bsdshortinfo, pbsi_flags) == 32);

struct ProcDescriptor {
    int fd;
    ~ProcDescriptor() { if (fd >= 0) ::close(fd); }
};

int read_proc_file(int directory, const char *name, std::string &output) {
    const ProcDescriptor file{::openat(directory, name, O_RDONLY | O_CLOEXEC)};
    if (file.fd < 0) return errno == ENOENT ? ESRCH : errno;
    char buffer[4096];
    for (;;) {
        const ssize_t bytes = ::read(file.fd, buffer, sizeof(buffer));
        if (bytes < 0 && errno == EINTR) continue;
        if (bytes <= 0) return bytes < 0 ? errno : 0;
        output.append(buffer, static_cast<size_t>(bytes));
    }
}

std::string_view proc_word(std::string_view &line) {
    constexpr std::string_view whitespace = " \t\r\n";
    const auto start = line.find_first_not_of(whitespace);
    if (start == line.npos) {
        line = {};
        return {};
    }
    line.remove_prefix(start);
    const auto end = line.find_first_of(whitespace);
    const auto word = line.substr(0, end);
    line.remove_prefix(word.size());
    return word;
}

template<class Value>
bool proc_number(std::string_view word, Value &value) {
    if (word.empty()) return false;
    auto [end, error] = std::from_chars(word.data(), word.data() + word.size(), value);
    return error == std::errc{} && end == word.data() + word.size();
}

bool proc_ids(std::string_view text, uint32_t &real, uint32_t &effective, uint32_t &saved) {
    return proc_number(proc_word(text), real) && proc_number(proc_word(text), effective) &&
           proc_number(proc_word(text), saved);
}

bool proc_elf64(int directory) {
    const ProcDescriptor executable{::openat(directory, "exe", O_RDONLY | O_CLOEXEC)};
    if (executable.fd < 0) return false;
    unsigned char ident[EI_CLASS + 1]{};
    ssize_t bytes;
    do {
        bytes = ::read(executable.fd, ident, sizeof(ident));
    } while (bytes < 0 && errno == EINTR);
    return bytes == sizeof(ident) && !std::memcmp(ident, ELFMAG, SELFMAG) && ident[EI_CLASS] == ELFCLASS64;
}

int read_proc_bsdinfo(int pid, bool allow_zombie, bool full, proc_bsdinfo &record) {
    char path[64];
    std::snprintf(path, sizeof(path), "/proc/%d", pid);
    // Keep the proc directory open so reads cannot switch to a reused PID.
    const ProcDescriptor directory{::open(path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)};
    if (directory.fd < 0) return errno == ENOENT ? ESRCH : errno;

    std::string stat, status;
    if (int error = read_proc_file(directory.fd, "stat", stat)) return error;
    const auto comm_start = stat.find('('), comm_end = stat.rfind(')');
    if (comm_start == stat.npos || comm_end == stat.npos || comm_end <= comm_start) return EIO;
    std::array<std::string_view, 53> fields{};
    auto tail = std::string_view(stat).substr(comm_end + 1);
    for (size_t index = 3; index < fields.size(); ++index) fields[index] = proc_word(tail);

    uint32_t session = 0;
    if (!proc_number(fields[4], record.pbi_ppid) || !proc_number(fields[5], record.pbi_pgid) ||
        !proc_number(fields[6], session) || !proc_number(fields[19], record.pbi_nice))
        return EIO;
    if (fields[3].size() != 1) return EIO;
    enum { runnable = 2, sleeping = 3, stopped = 4, zombie = 5 };
    switch (fields[3].front()) {
        case 'R': record.pbi_status = runnable; break;
        case 'T': case 't': record.pbi_status = stopped; break;
        case 'Z': case 'X': case 'x': record.pbi_status = zombie; break;
        default: record.pbi_status = sleeping; break;
    }
    if (record.pbi_status == zombie && !allow_zombie) return ESRCH;
    if (int error = read_proc_file(directory.fd, "status", status)) return error;

    bool found_uid = false, found_gid = false;
    uint32_t tracer = 0, kernel_thread = 0, descriptor_slots = 0;
    auto lines = std::string_view(status);
    while (!lines.empty()) {
        const auto newline = lines.find('\n');
        auto line = lines.substr(0, newline);
        lines.remove_prefix(line.size() + (newline != lines.npos));
        if (line.starts_with("Uid:"))
            found_uid = proc_ids(line.substr(4), record.pbi_ruid, record.pbi_uid, record.pbi_svuid);
        else if (line.starts_with("Gid:"))
            found_gid = proc_ids(line.substr(4), record.pbi_rgid, record.pbi_gid, record.pbi_svgid);
        else if (line.starts_with("TracerPid:")) {
            line.remove_prefix(10);
            proc_number(proc_word(line), tracer);
        } else if (line.starts_with("Kthread:")) {
            line.remove_prefix(8);
            proc_number(proc_word(line), kernel_thread);
        } else if (line.starts_with("FDSize:")) {
            line.remove_prefix(7);
            proc_number(proc_word(line), descriptor_slots);
        }
    }
    if (!found_uid || !found_gid) return EIO;
    const uid_t caller = ::geteuid();
    if (full && caller && caller != record.pbi_uid) return EPERM;

    const bool self = pid == ::getpid();
    const bool self_guest = self && active_loader;
    std::string guest_name;
    std::string_view name = std::string_view(stat).substr(comm_start + 1, comm_end - comm_start - 1);
    if (self_guest) {
        guest_name = active_loader->executable.filename().string();
        name = guest_name;
    }
    std::copy_n(name.begin(), std::min(name.size(), sizeof(record.pbi_comm) - 1), record.pbi_comm);
    std::copy_n(name.begin(), std::min(name.size(), sizeof(record.pbi_name) - 1), record.pbi_name);
    record.pbi_pid = static_cast<uint32_t>(pid);
    if (tracer) record.pbi_flags |= PROC_FLAG_TRACED;
    if (kernel_thread) record.pbi_flags |= PROC_FLAG_SYSTEM;
    if (record.pbi_status == zombie) record.pbi_flags |= PROC_FLAG_INEXIT;
    if (record.pbi_pid == session) record.pbi_flags |= PROC_FLAG_SLEADER;
    if (self_guest) record.pbi_flags |= PROC_FLAG_EXEC;
    if (self_guest || proc_elf64(directory.fd)) record.pbi_flags |= PROC_FLAG_LP64;
    if (record.pbi_uid != record.pbi_ruid || record.pbi_uid != record.pbi_svuid ||
        record.pbi_gid != record.pbi_rgid || record.pbi_gid != record.pbi_svgid ||
        (self && tainted.load(std::memory_order_relaxed)))
        record.pbi_flags |= PROC_FLAG_PSUGID;

    int32_t tty = 0, tty_pgid = -1;
    if (!proc_number(fields[7], tty) || !proc_number(fields[8], tty_pgid)) return EIO;
    record.e_tdev = UINT32_MAX;  // Darwin NODEV.
    if (tty) {
        const uint32_t encoded = static_cast<uint32_t>(tty);
        const uint32_t major = (encoded >> 8) & 0xfff;
        const uint32_t minor = (encoded & 0xff) | ((encoded >> 12) & 0xfff00);
        if (major <= 0xff) record.e_tdev = (major << 24) | minor;
        record.e_tpgid = static_cast<uint32_t>(tty_pgid);
        record.pbi_flags |= PROC_FLAG_CTTY | PROC_FLAG_CONTROLT;
    }
    if (!full) return 0;

    // XNU's fd_nfiles and Linux's FDSize both count allocated fd table slots.
    record.pbi_nfiles = descriptor_slots;
    // Linux does not expose the Darwin process-group job-control count.
    uint64_t start = 0;
    int64_t seconds = 0;
    int32_t microseconds = 0;
    if (!proc_number(fields[22], start)) return EIO;
    if (int error = process_birth_time(start, seconds, microseconds)) return error;
    if (seconds < 0) return EOVERFLOW;
    record.pbi_start_tvsec = seconds;
    record.pbi_start_tvusec = microseconds;
    if (record.pbi_status == zombie) {
        int exit_status = 0;
        if (proc_number(fields[52], exit_status)) {
            if (WIFSIGNALED(exit_status))
                record.pbi_xstatus = guest_signal_number(WTERMSIG(exit_status)) | (WCOREDUMP(exit_status) ? 0x80 : 0);
            else if (WIFEXITED(exit_status))
                record.pbi_xstatus = WEXITSTATUS(exit_status) << 8;
        }
    }
    return 0;
}
}

int host_proc_pidinfo(int pid, int flavor, uint64_t arg, void *buffer, int buffersize) {
    const auto fail = [](int error) {
        guest_errno = darwin_errno(error);
        return 0;
    };
    const bool full = flavor == PROC_PIDTBSDINFO;
    if (!full && flavor != PROC_PIDT_SHORTBSDINFO) return fail(EINVAL);
    const int size = full ? sizeof(proc_bsdinfo) : sizeof(proc_bsdshortinfo);
    if (buffersize < size) return fail(buffersize < 0 ? EINVAL : ENOMEM);
    if (pid <= 0) return fail(ESRCH);
    if (!buffer) return fail(EFAULT);
    proc_bsdinfo bsd{};
    try {
        if (int error = read_proc_bsdinfo(pid, arg != 0, full, bsd)) return fail(error);
    } catch (const std::bad_alloc &) {
        return fail(ENOMEM);
    }
    proc_bsdshortinfo brief{};
    if (!full) {
        brief.pbsi_pid = bsd.pbi_pid;
        brief.pbsi_ppid = bsd.pbi_ppid;
        brief.pbsi_pgid = bsd.pbi_pgid;
        brief.pbsi_status = bsd.pbi_status;
        std::memcpy(brief.pbsi_comm, bsd.pbi_comm, sizeof(brief.pbsi_comm));
        brief.pbsi_flags = bsd.pbi_flags & ~(PROC_FLAG_SLEADER | PROC_FLAG_CTTY);
        brief.pbsi_uid = bsd.pbi_uid;
        brief.pbsi_gid = bsd.pbi_gid;
        brief.pbsi_ruid = bsd.pbi_ruid;
        brief.pbsi_rgid = bsd.pbi_rgid;
        brief.pbsi_svuid = bsd.pbi_svuid;
        brief.pbsi_svgid = bsd.pbi_svgid;
    }
    const auto bytes = static_cast<size_t>(size);
    iovec local{full ? static_cast<void *>(&bsd) : static_cast<void *>(&brief), bytes};
    iovec remote{buffer, bytes};
    if (::process_vm_writev(::getpid(), &local, 1, &remote, 1, 0) != size) return fail(EFAULT);
    return size;
}

int host_proc_pid_rusage(int pid, int flavor, void *buffer) {
    const auto fail = [](int error) {
        guest_errno = darwin_errno(error);
        return -1;
    };
    // rusage_info_v0..v6 keep every earlier field at the same offset, so one
    // 464-byte record can serve every flavor when copied only up to its size.
    size_t size;
    switch (flavor) {
    case 0: size = 96; break;
    case 1: size = 144; break;
    case 2: size = 160; break;
    case 3: size = 232; break;
    case 4: size = 296; break;
    case 5: size = 304; break;
    case 6: size = 464; break;
    default: return fail(EINVAL);
    }
    if (!buffer) return fail(EFAULT);
    if (pid <= 0) return fail(ESRCH);
    std::array<std::byte, 464> record{};
    const auto put = [&](size_t offset, uint64_t value) {
        if (offset + sizeof(value) <= size)
            std::memcpy(record.data() + offset, &value, sizeof(value));
    };
    const std::string base = "/proc/" + std::to_string(pid);
    std::ifstream stat(base + "/stat");
    std::string line;
    if (!std::getline(stat, line)) return fail(errno ? errno : ESRCH);
    const auto close = line.rfind(')');
    if (close == std::string::npos) return fail(EIO);
    std::istringstream fields(line.substr(close + 1));
    // Fields 3 through 22: state, ppid, ... minflt (10), utime (14), stime
    // (15) and starttime (22) are the ones rusage_info reports.
    uint64_t values[20]{};
    for (auto &value : values)
        if (!(fields >> value)) return fail(EIO);
    static const long ticks = sysconf(_SC_CLK_TCK);
    if (ticks <= 0) return fail(EIO);
    const auto ns_per_tick = 1000000000ull / static_cast<uint64_t>(ticks);
    const uint64_t pageins = values[7];
    const uint64_t user_ns = values[11] * ns_per_tick;
    const uint64_t system_ns = values[12] * ns_per_tick;
    int64_t start_seconds;
    int32_t start_microseconds;
    if (const int error = process_birth_time(values[19], start_seconds, start_microseconds))
        return fail(error);
    const uint64_t start_ns =
        static_cast<uint64_t>(start_seconds) * 1000000000ull +
        static_cast<uint64_t>(start_microseconds) * 1000ull;
    uint64_t resident = 0;
    std::ifstream statm(base + "/statm");
    uint64_t virtual_size, resident_pages;
    if (statm >> virtual_size >> resident_pages)
        resident = resident_pages * static_cast<uint64_t>(::sysconf(_SC_PAGESIZE));
    uint64_t read_bytes = 0, write_bytes = 0;
    std::ifstream io(base + "/io");
    std::string key;
    uint64_t value;
    while (io >> key >> value) {
        if (key == "read_bytes:") read_bytes = value;
        else if (key == "write_bytes:") write_bytes = value;
    }
    put(16, user_ns);
    put(24, system_ns);
    put(48, pageins);
    put(64, resident);
    put(72, resident);
    put(80, start_ns);
    put(144, read_bytes);
    put(152, write_bytes);
    put(160, user_ns + system_ns);
    put(216, system_ns);
    put(224, system_ns);
    put(232, write_bytes);
    put(240, resident);
    put(280, resident);
    put(304, user_ns);
    put(312, system_ns);
    std::memcpy(buffer, record.data(), size);
    return 0;
}

int host_proc_pidpath(int pid, void *buffer, uint32_t capacity) {
    if (!buffer) {
        guest_errno = darwin_errno(EFAULT);
        return 0;
    }
    if (!capacity) {
        guest_errno = darwin_errno(ENOMEM);
        return 0;
    }
    std::string path;
    if (pid == ::getpid() && active_loader)
        path = active_loader->executable.string();
    else {
        char link[64];
        std::snprintf(link, sizeof(link), "/proc/%d/exe", pid);
        char resolved[4096];
        ssize_t n = ::readlink(link, resolved, sizeof(resolved) - 1);
        if (n < 0) {
            guest_errno = darwin_errno(errno == ENOENT ? ESRCH : errno);
            return 0;
        }
        resolved[n] = 0;
        path = resolved;
    }
    if (path.size() + 1 > capacity) {
        guest_errno = darwin_errno(ENOMEM);
        return 0;
    }
    std::memcpy(buffer, path.c_str(), path.size() + 1);
    return static_cast<int>(path.size());
}
int host_proc_listpids(uint32_t type, uint32_t, void *buffer, int buffersize) {
    if (type != PROC_ALL_PIDS) {
        guest_errno = darwin_errno(ENOTSUP);
        return 0;
    }
    constexpr int pidSize = sizeof(int32_t);
    if (buffer && buffersize < pidSize) {
        guest_errno = darwin_errno(buffersize < 0 ? EINVAL : ENOMEM);
        return 0;
    }
    DIR *dir = ::opendir("/proc");
    if (!dir) {
        guest_errno = darwin_errno(errno);
        return 0;
    }
    // Darwin's size query includes room for processes created before the copy.
    constexpr int spare = 20;
    const int limit = buffer ? buffersize / pidSize : std::numeric_limits<int>::max() / pidSize - spare;
    int count = 0, failure = 0;
    auto *output = static_cast<unsigned char *>(buffer);
    while (count < limit) {
        errno = 0;
        const dirent *entry = ::readdir(dir);
        if (!entry) {
            failure = errno;
            break;
        }
        char *end = nullptr;
        const long pid = std::strtol(entry->d_name, &end, 10);
        if (*end || pid <= 0 || pid > INT32_MAX) continue;
        if (output) {
            const auto value = static_cast<int32_t>(pid);
            std::memcpy(output + count * pidSize, &value, pidSize);
        }
        ++count;
    }
    ::closedir(dir);
    if (failure) {
        guest_errno = darwin_errno(failure);
        return 0;
    }
    return (count + (buffer ? 0 : spare)) * pidSize;
}
int host_gethostuuid(unsigned char id[16]) {
    if (!id) {
        guest_errno = darwin_errno(EFAULT);
        return -1;
    }
    std::memset(id, 0, 16);
    int fd = ::open("/etc/machine-id", O_RDONLY | O_CLOEXEC);
    char text[64]{};
    ssize_t n = fd >= 0 ? ::read(fd, text, sizeof(text) - 1) : -1;
    if (fd >= 0)
        ::close(fd);
    const char *src = n > 0 ? text : "mine-host";
    uint64_t h1 = 14695981039346656037ull, h2 = 1099511628211ull;
    for (size_t i = 0; src[i]; ++i) {
        h1 = (h1 ^ static_cast<unsigned char>(src[i])) * 1099511628211ull;
        h2 = (h2 ^ static_cast<unsigned char>(src[i])) * 14695981039346656037ull;
    }
    std::memcpy(id, &h1, 8);
    std::memcpy(id + 8, &h2, 8);
    id[6] = static_cast<unsigned char>((id[6] & 0x0f) | 0x50);
    id[8] = static_cast<unsigned char>((id[8] & 0x3f) | 0x80);
    return 0;
}
uintptr_t process_symbol(const std::string &name) {
    const bool fast=mine_native_bridge_fast_enabled();
#define PROCESS(symbol, function)                                                                  \
    if (name == "_mine_host_" symbol)                                                              \
    return reinterpret_cast<uintptr_t>(&function)
    PROCESS("current_kinfo", host_current_kinfo);
    PROCESS("process_init", host_process_init);
    PROCESS("system", host_system);
    PROCESS("io_policy", host_io_policy);
    PROCESS("environment", host_environment);
    PROCESS("getenv", process_getenv);
    if(name=="_mine_host_getpid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getpid : &::getpid);
    PROCESS("task_environment", host_environment_snapshot);
    if(name=="_mine_host_getppid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getppid : &::getppid);
    if(name=="_mine_host_getuid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getuid : &::getuid);
    if(name=="_mine_host_geteuid")return reinterpret_cast<uintptr_t>(fast ? &bridge_geteuid : &::geteuid);
    if(name=="_mine_host_getgid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getgid : &::getgid);
    if(name=="_mine_host_getegid")return reinterpret_cast<uintptr_t>(fast ? &bridge_getegid : &::getegid);
    PROCESS("setuid", host_setuid);
    PROCESS("setgid", host_setgid);
    PROCESS("seteuid", host_seteuid);
    PROCESS("setegid", host_setegid);
    PROCESS("getgroups", host_getgroups);
    PROCESS("setgroups", host_setgroups);
    PROCESS("initgroups", host_initgroups);
    PROCESS("getlogin", host_getlogin);
    PROCESS("getloadavg", host_getloadavg);
    PROCESS("issetugid", host_issetugid);
    PROCESS("gethostname", host_gethostname);
    PROCESS("resource_limit", host_resource_limit);
    PROCESS("proc_name", host_proc_name);
    PROCESS("proc_pidinfo", host_proc_pidinfo);
    PROCESS("proc_pid_rusage", host_proc_pid_rusage);
    PROCESS("proc_pidpath", host_proc_pidpath);
    PROCESS("proc_listpids", host_proc_listpids);
    PROCESS("gethostuuid", host_gethostuuid);
    PROCESS("atfork", host_atfork);
    PROCESS("fork", host_fork);
    PROCESS("vfork", host_vfork);
    PROCESS("execve", host_execve);
    PROCESS("execvp", host_execvp);
    PROCESS("setpgid", host_setpgid);
    PROCESS("setsid", host_setsid);
    PROCESS("getrusage", host_getrusage);
    PROCESS("hardware_value", host_hardware_value);
    PROCESS("timezone", host_timezone);
#undef PROCESS
    return 0;
}
} // namespace mine
