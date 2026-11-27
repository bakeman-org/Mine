/* SPDX-License-Identifier: MIT */
#include <crt_externs.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static pthread_t main_thread;
static char **initial_argv;
static void check_vector(void) {
    if (initial_argv != *_NSGetArgv() || *_NSGetArgc() != 2 ||
        strcmp(initial_argv[1], "after-exit") || initial_argv[2])
        _exit(71);
}
static void finish(void) {
    check_vector();
    puts("legacy:finalizer sees argv");
}
static void *worker(void *unused) {
    void *result;
    if (pthread_join(main_thread, &result) || result != (void *)77)
        _exit(72);
    check_vector();
    puts("legacy:worker sees argv");
    return NULL;
}
int check_start(uintptr_t *sp) {
    initial_argv = (char **)(sp + 1);
    main_thread = pthread_self();
    pthread_t thread;
    if (atexit(finish) || pthread_create(&thread, NULL, worker, NULL))
        return 73;
    pthread_exit((void *)77);
}
