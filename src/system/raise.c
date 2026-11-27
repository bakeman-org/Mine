/* SPDX-License-Identifier: MIT -- standard raise over the existing thread signal API. */
#include <errno.h>
#include <pthread.h>
#include <signal.h>

int raise(int signal) {
    int error = pthread_kill(pthread_self(), signal);
    if (error) {
        errno = error;
        return -1;
    }
    return 0;
}
