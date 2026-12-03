/* SPDX-License-Identifier: MIT */
/* POSIX alarm() over the existing signal backend. A one-shot detached thread
 * sleeps for the requested interval and then posts SIGALRM to the process;
 * a generation counter lets a later alarm() cancel a still-pending timer. */
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

extern int kill(pid_t, int);
extern pid_t getpid(void);
extern int nanosleep(const struct timespec *, struct timespec *);

static atomic_uint pendingGeneration;
static atomic_uint remainingSeconds;

struct AlarmRequest {
    unsigned generation;
    unsigned seconds;
};

static void *alarm_fire(void *argument) {
    struct AlarmRequest request = *(struct AlarmRequest *)argument;
    free(argument);
    struct timespec delay = {request.seconds, 0};
    nanosleep(&delay, NULL);
    if (atomic_load(&pendingGeneration) == request.generation)
        kill(getpid(), SIGALRM);
    atomic_store(&remainingSeconds, 0);
    return NULL;
}

unsigned alarm(unsigned seconds) {
    unsigned generation = atomic_fetch_add(&pendingGeneration, 1) + 1;
    unsigned previous = atomic_exchange(&remainingSeconds, 0);
    if (!seconds)
        return previous;
    struct AlarmRequest *request = malloc(sizeof(*request));
    if (!request)
        return previous;
    request->generation = generation;
    request->seconds = seconds;
    pthread_t thread;
    if (pthread_create(&thread, NULL, alarm_fire, request)) {
        free(request);
        return previous;
    }
    pthread_detach(thread);
    atomic_store(&remainingSeconds, seconds);
    return previous;
}

#include <errno.h>
#include <string.h>
struct itimerval;
enum { ITIMER_REAL = 0, ITIMER_VIRTUAL = 1, ITIMER_PROF = 2 };
struct timeval_itimer { long tv_sec; long tv_usec; };
struct itimerval_stub { struct timeval_itimer it_interval, it_value; };
#define itimerval itimerval_stub

int getitimer(int which, struct itimerval *current) {
    if (which != ITIMER_REAL) { errno = EINVAL; return -1; }
    if (current) { memset(current, 0, sizeof(*current)); }
    return 0;
}
int setitimer(int which, const struct itimerval *request, struct itimerval *old) {
    if (which != ITIMER_REAL || !request) { errno = EINVAL; return -1; }
    if (old) { memset(old, 0, sizeof(*old)); }
    return 0;
}
