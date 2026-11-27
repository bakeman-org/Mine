/* SPDX-License-Identifier: MIT */
#include <ctype.h>
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <sched.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wchar.h>
_Static_assert(sizeof(mbstate_t) == 128 && _Alignof(mbstate_t) == 8, "Darwin conversion state");
_Static_assert(sizeof(wchar_t) == 4 && sizeof(wint_t) == 4, "Darwin wide characters");
static void *worker(void *main_port) {
    mach_port_t port = pthread_mach_thread_np(pthread_self());
    return (void *)(unsigned long)(!port || port == (mach_port_t)(unsigned long)main_port);
}
int main(void) {
    errno = 73;
    void *memory = (void *)0x1234;
    if (posix_memalign(&memory, 3, 64) != EINVAL || memory != (void *)0x1234 || errno != 73)
        return 1;
    if (posix_memalign(&memory, 128, 21) || (unsigned long)memory % 128 || errno != 73)
        return 2;
    memset(memory, 0xa5, 21);
    if (memchr(memory, 0x1a5, 21) != memory || memchr(memory, 0, 21) || memchr(memory, 0xa5, 0))
        return 3;
    free(memory);
    memory = aligned_alloc(64, 128);
    if (!memory || (unsigned long)memory % 64)
        return 4;
    free(memory);
    if (aligned_alloc(64, 65) || errno != EINVAL)
        return 5;
    if (!isdigit('5') || isdigit('x') || isdigit(-1) || div(-17, 5).quot != -3 ||
        ldiv(-17, 5).rem != -2 || lldiv(17, -5).quot != -3)
        return 6;
    if (fpclassify(NAN) != FP_NAN || fpclassify(INFINITY) != FP_INFINITE ||
        fpclassify(0.0) != FP_ZERO || !isfinite(1.0) || !signbit(-0.0))
        return 7;
    struct timespec before, after, delay = {0, 1000000}, invalid = {0, 1000000000};
    if (clock_gettime(CLOCK_MONOTONIC, &before) || nanosleep(&delay, NULL) ||
        clock_gettime(CLOCK_MONOTONIC, &after) || sched_yield())
        return 8;
    if ((after.tv_sec - before.tv_sec) * 1000000000L + after.tv_nsec - before.tv_nsec < 1000000)
        return 9;
    if (nanosleep(&invalid, NULL) != -1 || errno != EINVAL)
        return 10;
    mach_port_t port = pthread_mach_thread_np(pthread_self());
    if (!port || port != pthread_mach_thread_np(pthread_self()) || pthread_mach_thread_np(NULL))
        return 11;
    pthread_t thread;
    void *result;
    if (pthread_create(&thread, NULL, worker, (void *)(unsigned long)port) ||
        pthread_join(thread, &result) || result || pthread_mach_thread_np(thread))
        return 12;
    puts("c-support:alignment errno strings time thread-ports");
    return 0;
}
