/* SPDX-License-Identifier: MIT -- private portable libdispatch backend. */
#define MINE_DISPATCH_BACKEND_IMPL
#include <mine/dispatch_linux.h>
#include <sys/socket.h>
#if defined(__arm64__)
#define mine_host_dispatch_futex mine_host_arm64_dispatch_futex
#define mine_host_dispatch_gettid mine_host_arm64_dispatch_gettid
#define mine_host_dispatch_epoll_create1 mine_host_arm64_dispatch_epoll_create1
#define mine_host_dispatch_epoll_ctl mine_host_arm64_dispatch_epoll_ctl
#define mine_host_dispatch_epoll_wait mine_host_arm64_dispatch_epoll_wait
#define mine_host_dispatch_eventfd mine_host_arm64_dispatch_eventfd
#define mine_host_dispatch_eventfd_write mine_host_arm64_dispatch_eventfd_write
#define mine_host_dispatch_eventfd_read mine_host_arm64_dispatch_eventfd_read
#define mine_host_dispatch_timerfd_create mine_host_arm64_dispatch_timerfd_create
#define mine_host_dispatch_timerfd_settime mine_host_arm64_dispatch_timerfd_settime
#define mine_host_dispatch_signalfd mine_host_arm64_dispatch_signalfd
#define mine_host_dispatch_ioctl mine_host_arm64_dispatch_ioctl
#define mine_host_dispatch_clock mine_host_arm64_dispatch_clock
#define mine_host_dispatch_fadvise mine_host_arm64_dispatch_fadvise
#define mine_host_getsockopt mine_host_arm64_getsockopt
#endif
extern int mine_host_dispatch_futex(uint32_t *, int, uint32_t, const struct timespec *, uint32_t *,
                                    uint32_t);
extern pid_t mine_host_dispatch_gettid(void);
extern int mine_host_dispatch_epoll_create1(int);
extern int mine_host_dispatch_epoll_ctl(int, int, int, struct epoll_event *);
extern int mine_host_dispatch_epoll_wait(int, struct epoll_event *, int, int);
extern int mine_host_dispatch_eventfd(unsigned, int);
extern int mine_host_dispatch_eventfd_write(int, eventfd_t);
extern int mine_host_dispatch_eventfd_read(int, eventfd_t *);
extern int mine_host_dispatch_timerfd_create(clockid_t, int);
extern int mine_host_dispatch_timerfd_settime(int, int, const struct itimerspec *,
                                              struct itimerspec *);
extern int mine_host_dispatch_signalfd(int, const sigset_t *, int);
extern int mine_host_dispatch_ioctl(int, unsigned long, void *);
extern int mine_host_dispatch_clock(int, struct timespec *);
extern int mine_host_dispatch_fadvise(int, off_t, off_t, int);
extern int mine_host_getsockopt(int, int, int, void *, socklen_t *);
int mine_dispatch_futex(uint32_t *address, int operation, uint32_t value,
                        const struct timespec *timeout, uint32_t *other, uint32_t third) {
    return mine_host_dispatch_futex(address, operation, value, timeout, other, third);
}
pid_t mine_dispatch_gettid(void) {
    return mine_host_dispatch_gettid();
}
int mine_dispatch_epoll_create1(int flags) {
    return mine_host_dispatch_epoll_create1(flags);
}
int mine_dispatch_epoll_ctl(int fd, int operation, int target, struct epoll_event *event) {
    return mine_host_dispatch_epoll_ctl(fd, operation, target, event);
}
int mine_dispatch_epoll_wait(int fd, struct epoll_event *events, int count, int timeout) {
    return mine_host_dispatch_epoll_wait(fd, events, count, timeout);
}
int mine_dispatch_eventfd(unsigned value, int flags) {
    return mine_host_dispatch_eventfd(value, flags);
}
int mine_dispatch_eventfd_write(int fd, eventfd_t value) {
    return mine_host_dispatch_eventfd_write(fd, value);
}
int mine_dispatch_eventfd_read(int fd, eventfd_t *value) {
    return mine_host_dispatch_eventfd_read(fd, value);
}
int mine_dispatch_timerfd_create(clockid_t clock, int flags) {
    return mine_host_dispatch_timerfd_create(clock, flags);
}
int mine_dispatch_timerfd_settime(int fd, int flags, const struct itimerspec *value,
                                  struct itimerspec *old) {
    return mine_host_dispatch_timerfd_settime(fd, flags, value, old);
}
int mine_dispatch_signalfd(int fd, const sigset_t *mask, int flags) {
    return mine_host_dispatch_signalfd(fd, mask, flags);
}
int mine_dispatch_ioctl(int fd, unsigned long request, void *argument) {
    return mine_host_dispatch_ioctl(fd, request, argument);
}
int mine_dispatch_clock_gettime(clockid_t clock, struct timespec *value) {
    return clock == CLOCK_BOOTTIME || clock == MINE_DISPATCH_CLOCK_UPTIME
               ? mine_host_dispatch_clock(clock, value)
               : clock_gettime(clock, value);
}
int mine_dispatch_fadvise(int fd, off_t offset, off_t count, int advice) {
    return mine_host_dispatch_fadvise(fd, offset, count, advice);
}
int getsockopt(int fd, int level, int name, void *value, socklen_t *size) {
    return mine_host_getsockopt(fd, level, name, value, size);
}
