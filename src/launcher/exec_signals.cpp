// SPDX-License-Identifier: MIT -- independent post-exec signal normalization.
#include "exec_signals.hpp"
#include "native_arena.h"
#include "syscall_dispatch.hpp"
#include <algorithm>
#include <array>
#include <cerrno>
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dlfcn.h>
#include <fcntl.h>
#include <new>
#include <signal.h>
#include <string>
#include <sys/syscall.h>
#include <sys/wait.h>
#include <type_traits>
#include <unistd.h>
#include <vector>
extern char **environ;
namespace mine {
namespace {
constexpr uint32_t magic = 0x4358454d;
struct Reply {
    uint32_t magic, kind;
    int32_t error, pid;
};
static_assert(sizeof(Reply) == 16);
uint64_t bit(int n) { return uint64_t(1) << (n - 1); }
uint64_t native_bits(const sigset_t &s) {
    uint64_t v = 0;
    for (int n = 1; n < 65; ++n)
        if (sigismember(&s, n) == 1)
            v |= bit(n);
    return v;
}
sigset_t native_mask(uint64_t value) {
    sigset_t s;
    sigemptyset(&s);
    for (int n = 1; n < 65; ++n)
        if (value & bit(n))
            sigaddset(&s, n);
    return s;
}
int state(const posix_spawnattr_t *attr, uint64_t &mask, uint64_t &ignored) {
    sigset_t inherited;
    int error = pthread_sigmask(SIG_SETMASK, nullptr, &inherited);
    if (error)
        return error;
    mask = native_bits(inherited);
    ignored = 0;
    const bool intercepted = sud_enabled();
    const bool inclusive = intercepted && sud_inclusive();
    for (int n = 1; n < 65; ++n) {
        if (intercepted && n == SIGSTKFLT)
            continue;
        const int physical = inclusive && n == SIGSYS ? SIGSTKFLT : n;
        struct sigaction a{};
        if (!sigaction(physical, nullptr, &a)) {
            if (a.sa_handler == SIG_IGN)
                ignored |= bit(n);
        } else if (errno != EINVAL)
            return errno;
    }
    if (inclusive) {
        // Native children inherit the guest disposition on Linux SIGSYS.
        const bool blocked = mask & bit(SIGSTKFLT);
        mask &= ~bit(SIGSYS);
        if (blocked)
            mask |= bit(SIGSYS);
    }
    if (intercepted) {
        mask &= ~bit(SIGSTKFLT);
        if (sud_original_stkflt_blocked())
            mask |= bit(SIGSTKFLT);
        ignored &= ~bit(SIGSTKFLT);
    }
    if (attr) {
        short flags = 0;
        if ((error = posix_spawnattr_getflags(attr, &flags)))
            return error;
        sigset_t set;
        if (flags & POSIX_SPAWN_SETSIGMASK) {
            if ((error = posix_spawnattr_getsigmask(attr, &set)))
                return error;
            mask = native_bits(set);
        }
        if (flags & POSIX_SPAWN_SETSIGDEF) {
            if ((error = posix_spawnattr_getsigdefault(attr, &set)))
                return error;
            ignored &= ~native_bits(set);
        }
    }
    return 0;
}
void close_fd(int &fd) {
    if (fd >= 0) {
        ::close(fd);
        fd = -1;
    }
}
int move_outside(int &fd, int minimum, std::span<const int> reserved) {
    const auto used = [&](int n) {
        return std::binary_search(reserved.begin(), reserved.end(), n);
    };
    if (fd >= minimum && !used(fd))
        return 0;
    for (;;) {
        int moved = fcntl(fd, F_DUPFD_CLOEXEC, minimum);
        if (moved < 0)
            return errno;
        if (!used(moved)) {
            close_fd(fd);
            fd = moved;
            return 0;
        }
        ::close(moved);
        minimum = moved + 1;
    }
}

} // namespace
int exec_signal_mask(sigset_t *result) {
    if (!sud_enabled())
        return pthread_sigmask(SIG_SETMASK, nullptr, result);
    uint64_t mask, ignored;
    int error = state(nullptr, mask, ignored);
    if (!error)
        *result = native_mask(mask);
    return error;
}
int exec_native_image(const char *path, char *const args[], char *const env[], bool single_threaded) {
    if (!sud_enabled()) {
        ::execve(path, args, env);
        return errno;
    }

    // execve clears SUD and caught dispositions, but keeps the signal mask
    // and SIG_IGN. Roll back the carrier projection if replacement fails.
    constexpr int kernel_mask_bytes = sizeof(uint64_t);
    struct KernelAction { uintptr_t handler, flags, restorer; uint64_t mask; };
    static_assert(sizeof(KernelAction) == 32);
    const auto call = [](long nr, long a = 0, long b = 0, long c = 0, long d = 0) {
        return mine_arena_syscall(nr, a, b, c, d, 0, 0);
    };
    uint64_t previous_mask = 0, held = ~uint64_t(0) & ~bit(SIGSYS);
    if (long error = call(SYS_rt_sigprocmask, SIG_SETMASK, long(&held), long(&previous_mask),
                          kernel_mask_bytes))
        return int(-error);
    KernelAction dispatch{}, carrier{}, replacement{};
    long error = call(SYS_rt_sigaction, SIGSYS, 0, long(&dispatch), kernel_mask_bytes);
    if (!error)
        error = call(SYS_rt_sigaction, SIGSTKFLT, 0, long(&carrier), kernel_mask_bytes);
    const bool ignored = carrier.handler == reinterpret_cast<uintptr_t>(SIG_IGN);
    replacement.handler = ignored ? reinterpret_cast<uintptr_t>(SIG_IGN) : 0;
    bool dispatch_changed = false, carrier_changed = false;
    if (!error && ignored && !single_threaded)
        error = -ENOTSUP;
    if (!error && ignored) {
        error = call(SYS_rt_sigaction, SIGSYS, long(&replacement), 0, kernel_mask_bytes);
        dispatch_changed = !error;
    }
    if (!error && ignored) {
        replacement.handler = 0;
        error = call(SYS_rt_sigaction, SIGSTKFLT, long(&replacement), 0, kernel_mask_bytes);
        carrier_changed = !error;
    }
    uint64_t mask = previous_mask & ~(bit(SIGSYS) | bit(SIGSTKFLT));
    if (previous_mask & bit(SIGSTKFLT))
        mask |= bit(SIGSYS);
    if (sud_original_stkflt_blocked())
        mask |= bit(SIGSTKFLT);
    if (!error)
        error = call(SYS_rt_sigprocmask, SIG_SETMASK, long(&mask), 0, kernel_mask_bytes);
    if (!error)
        error = call(SYS_execve, long(path), long(args), long(env));
    // Keep SIGSYS available until the dispatch handler has been restored.
    (void)call(SYS_rt_sigprocmask, SIG_SETMASK, long(&held), 0, kernel_mask_bytes);
    if (dispatch_changed)
        (void)call(SYS_rt_sigaction, SIGSYS, long(&dispatch), 0, kernel_mask_bytes);
    if (carrier_changed)
        (void)call(SYS_rt_sigaction, SIGSTKFLT, long(&carrier), 0, kernel_mask_bytes);
    (void)call(SYS_rt_sigprocmask, SIG_SETMASK, long(&previous_mask), 0, kernel_mask_bytes);
    return int(-error);
}
ExecSpawn::ExecSpawn(int first_closed) : destination_(first_closed), normalized_(sud_enabled()) {
    if (!normalized_)
        return;
    if ((first_closed < 3 && first_closed != -1) || first_closed == INT_MAX) {
        error_ = EINVAL;
        return;
    }
    int fds[2];
    if (pipe2(fds, O_CLOEXEC)) {
        error_ = errno;
        return;
    }
    reader_ = fds[0];
    writer_ = fds[1];
    if (first_closed == -1) {
        error_ = move_outside(writer_, 3, {});
        destination_ = writer_;
        return;
    }
    error_ = move_outside(writer_, destination_ + 1, {});
}
ExecSpawn::ExecSpawn(std::span<const int> action_fds, uint32_t mitigations)
    : destination_(-1), normalized_(sud_enabled() || mitigations), mitigations_(mitigations) {
    if (!normalized_)
        return;
    int fds[2];
    if (pipe2(fds, O_CLOEXEC)) {
        error_ = errno;
        return;
    }
    reader_ = fds[0];
    writer_ = fds[1];
    error_ = move_outside(reader_, 3, action_fds);
    if (!error_)
        error_ = move_outside(writer_, 3, action_fds);
    destination_ = writer_;
}
ExecSpawn::~ExecSpawn() {
    close_fd(reader_);
    close_fd(writer_);
}
int ExecSpawn::prepare(posix_spawn_file_actions_t *actions) {
    if (error_)
        return error_;
    return normalized_ ? posix_spawn_file_actions_adddup2(actions, writer_, destination_) : 0;
}
int ExecSpawn::close_from() const { return destination_ + (normalized_ ? 1 : 0); }
int ExecSpawn::spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *actions,
                     const posix_spawnattr_t *attributes, char *const argv[], char *const env[]) {
    if (!normalized_)
        return posix_spawn(pid, path, actions, attributes, argv, env);
    if (error_)
        return error_;
    uint64_t mask, ignored;
    int error = state(attributes, mask, ignored);
    if (error)
        return error;
    posix_spawnattr_t boot;
    static_assert(std::is_trivially_copyable_v<posix_spawnattr_t>);
    if (attributes)
        boot = *attributes;
    else if ((error = posix_spawnattr_init(&boot)))
        return error;
    short flags = 0;
    error = posix_spawnattr_getflags(&boot, &flags);
    sigset_t held;
    sigfillset(&held);
    if (!error)
        error = posix_spawnattr_setsigmask(&boot, &held);
    if (!error)
        error = posix_spawnattr_setflags(&boot, flags | POSIX_SPAWN_SETSIGMASK);
    if (error) {
        posix_spawnattr_destroy(&boot);
        return error;
    }
    int child_handle = -1;
    try {
        std::array<char, 32> a{}, b{}, c{}, mitigation{};
        std::snprintf(a.data(), a.size(), "%llx", (unsigned long long)mask);
        std::snprintf(b.data(), b.size(), "%llx", (unsigned long long)ignored);
        std::snprintf(c.data(), c.size(), "%d", destination_);
        using PidfdSpawn = int (*)(int *, const char *, const posix_spawn_file_actions_t *,
                                   const posix_spawnattr_t *, char *const[], char *const[]);
        static auto function = reinterpret_cast<PidfdSpawn>(::dlsym(RTLD_DEFAULT, "pidfd_spawn"));
        if (!function) {
            posix_spawnattr_destroy(&boot);
            return ENOTSUP;
        }
        char executable[PATH_MAX];
        ssize_t length = ::readlink("/proc/self/exe", executable, sizeof(executable) - 1);
        if (length <= 0 || length == ssize_t(sizeof(executable) - 1)) {
            posix_spawnattr_destroy(&boot);
            return length < 0 ? errno : ENAMETOOLONG;
        }
        // The intermediary has a different executable. Preserve the original
        // caller-image meaning of Linux's self executable pseudo-path.
        std::string target(path);
        if (target == "/proc/self/exe" || target == "/proc/thread-self/exe")
            target = "/proc/" + std::to_string(::getpid()) + "/exe";
        executable[length] = 0;
        std::string helper(executable);
        auto slash = helper.rfind('/');
        if (slash == std::string::npos) {
            posix_spawnattr_destroy(&boot);
            return ENOENT;
        }
        helper.resize(slash + 1);
        helper += "mine-exec-normalize";
        std::vector<char *> command{helper.data(), const_cast<char *>(mitigations_ ? "v2" : "v1"),
                                    a.data(), b.data(), c.data()};
        if (mitigations_) {
            std::snprintf(mitigation.data(), mitigation.size(), "%x", (unsigned)mitigations_);
            command.push_back(mitigation.data());
        }
        command.push_back(const_cast<char *>("--"));
        command.push_back(target.data());
        for (size_t i = 0; argv[i]; ++i)
            command.push_back(argv[i]);
        command.push_back(nullptr);
        error = function(&child_handle, helper.c_str(), actions, &boot, command.data(), env);
    } catch (const std::bad_alloc &) {
        error = ENOMEM;
    }
    posix_spawnattr_destroy(&boot);
    if (error)
        return error;
    close_fd(writer_);
    bool prepared = false;
    Reply reply{};
    size_t done = 0;
    for (;;) {
        ssize_t n = ::read(reader_, reinterpret_cast<char *>(&reply) + done, sizeof(reply) - done);
        if (n < 0 && errno == EINTR)
            continue;
        if (n < 0) {
            error = errno;
            break;
        }
        if (!n) {
            if (done || !prepared)
                error = ENOEXEC;
            break;
        }
        done += n;
        if (done < sizeof(reply))
            continue;
        if (reply.magic != magic || (reply.kind != 1 && reply.kind != 2)) {
            error = EPROTO;
            break;
        }
        if (reply.kind == 2) {
            error = reply.error > 0 ? reply.error : EIO;
            break;
        }
        if (prepared || reply.pid <= 0) {
            error = EPROTO;
            break;
        }
        prepared = true;
        *pid = reply.pid;
        done = 0;
    }
    close_fd(reader_);
    if (error) {
        (void)::syscall(SYS_pidfd_send_signal, child_handle, SIGKILL, nullptr, 0);
        siginfo_t ended{};
        while (::waitid(P_PIDFD, child_handle, &ended, WEXITED) < 0 && errno == EINTR) {
        }
    }
    ::close(child_handle);
    return error;
}
} // namespace mine
