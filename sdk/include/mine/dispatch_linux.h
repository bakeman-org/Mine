/* SPDX-License-Identifier: MIT -- private bridge ABI, not a macOS system header. */
#pragma once
#include <signal.h>
#include <stdint.h>
#include <sys/cdefs.h>
#include <time.h>
#define FUTEX_WAIT 0
#define FUTEX_WAKE 1
#define FUTEX_LOCK_PI 6
#define FUTEX_UNLOCK_PI 7
#define FUTEX_WAIT_BITSET 9
#define FUTEX_PRIVATE_FLAG 128
#define FUTEX_CLOCK_REALTIME 256
#define FUTEX_WAITERS 0x80000000u
#define FUTEX_OWNER_DIED 0x40000000u
#define FUTEX_TID_MASK 0x3fffffffu
#define EPOLLIN 1u
#define EPOLLOUT 4u
#define EPOLLHUP 16u
#define EPOLLONESHOT (1u << 30)
#define EPOLL_CTL_ADD 1
#define EPOLL_CTL_DEL 2
#define EPOLL_CTL_MOD 3
#define EPOLL_CLOEXEC 0x80000
#define EFD_CLOEXEC EPOLL_CLOEXEC
#define EFD_NONBLOCK 0x800
#define SFD_CLOEXEC EPOLL_CLOEXEC
#define SFD_NONBLOCK EFD_NONBLOCK
#define TFD_CLOEXEC EPOLL_CLOEXEC
#define TFD_NONBLOCK EFD_NONBLOCK
#define TFD_TIMER_ABSTIME 1
#define SIOCINQ 0x541b
#define SIOCOUTQ 0x5411
#define CLOCK_BOOTTIME 0x10000
#define MINE_DISPATCH_CLOCK_UPTIME 0x10001
typedef uint64_t eventfd_t;
struct epoll_event {
    uint32_t events;
    union {
        void *ptr;
        int fd;
        uint32_t u32;
        uint64_t u64;
    } data;
} __attribute__((packed));
/* The backend consumes a signalfd record only as an opaque 128-byte message. */
struct signalfd_siginfo {
    uint64_t opaque[16];
};
struct itimerspec {
    struct timespec it_interval, it_value;
};
__BEGIN_DECLS
int mine_dispatch_futex(uint32_t *, int, uint32_t, const struct timespec *, uint32_t *, uint32_t);
pid_t mine_dispatch_gettid(void);
int mine_dispatch_epoll_create1(int);
int mine_dispatch_epoll_ctl(int, int, int, struct epoll_event *);
int mine_dispatch_epoll_wait(int, struct epoll_event *, int, int);
int mine_dispatch_eventfd(unsigned, int);
int mine_dispatch_eventfd_write(int, eventfd_t);
int mine_dispatch_eventfd_read(int, eventfd_t *);
int mine_dispatch_timerfd_create(clockid_t, int);
int mine_dispatch_timerfd_settime(int, int, const struct itimerspec *, struct itimerspec *);
int mine_dispatch_signalfd(int, const sigset_t *, int);
int mine_dispatch_ioctl(int, unsigned long, void *);
int mine_dispatch_clock_gettime(clockid_t, struct timespec *);
__END_DECLS
#ifndef MINE_DISPATCH_BACKEND_IMPL
/* The portable backend's MONOTONIC excludes sleep. Darwin's public clock
 * with that name includes sleep, so use a distinct private clock identity. */
#undef CLOCK_MONOTONIC
#define CLOCK_MONOTONIC MINE_DISPATCH_CLOCK_UPTIME
#define epoll_create1 mine_dispatch_epoll_create1
#define epoll_ctl mine_dispatch_epoll_ctl
#define epoll_wait mine_dispatch_epoll_wait
#define eventfd mine_dispatch_eventfd
#define eventfd_write mine_dispatch_eventfd_write
#define eventfd_read mine_dispatch_eventfd_read
#define timerfd_create mine_dispatch_timerfd_create
#define timerfd_settime mine_dispatch_timerfd_settime
#define signalfd mine_dispatch_signalfd
#define ioctl mine_dispatch_ioctl
#define clock_gettime mine_dispatch_clock_gettime
#endif

#define major(dev) ((unsigned int)(dev) >> 24)
#define POSIX_FADV_WILLNEED 3
__BEGIN_DECLS
int mine_dispatch_fadvise(int, off_t, off_t, int);
__END_DECLS
#ifndef MINE_DISPATCH_BACKEND_IMPL
#define posix_fadvise mine_dispatch_fadvise
#endif
