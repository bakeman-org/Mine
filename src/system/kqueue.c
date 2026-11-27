/* SPDX-License-Identifier: MIT */
#include <pthread.h>
#include <sys/event.h>

extern int mine_host_kqueue(void);
extern int mine_host_kevent(int, const struct kevent *, int, struct kevent *, int,
                            const struct timespec *);
extern int mine_host_kevent64(int, const struct kevent64_s *, int, struct kevent64_s *, int,
                              unsigned, const struct timespec *);

int kqueue(void) {
    return mine_host_kqueue();
}
int kevent(int fd, const struct kevent *changes, int nchanges, struct kevent *events,
           int nevents, const struct timespec *timeout) {
    pthread_testcancel();
    int result = mine_host_kevent(fd, changes, nchanges, events, nevents, timeout);
    pthread_testcancel();
    return result;
}
int kevent64(int fd, const struct kevent64_s *changes, int nchanges, struct kevent64_s *events,
             int nevents, unsigned flags, const struct timespec *timeout) {
    pthread_testcancel();
    int result = mine_host_kevent64(fd, changes, nchanges, events, nevents, flags, timeout);
    pthread_testcancel();
    return result;
}
