/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
static pthread_t main_thread;
static pthread_key_t key;
static void cleanup(void *value) {
    if (value != (void *)11)
        _exit(70);
    puts("main:cleanup");
}
static void destructor(void *value) {
    if (value != (void *)12)
        _exit(71);
    puts("main:tsd");
}
static void process_exit(void) {
    puts("process:atexit");
}
static void *worker(void *argument) {
    (void)argument;
    void *result;
    if (pthread_join(main_thread, &result) || result != (void *)77)
        _exit(72);
    puts("main:joined");
    return NULL;
}
int main(void) {
    main_thread = pthread_self();
    pthread_t thread;
    if (atexit(process_exit) || pthread_key_create(&key, destructor) ||
        pthread_setspecific(key, (void *)12) || pthread_create(&thread, NULL, worker, NULL))
        return 73;
    pthread_cleanup_push(cleanup, (void *)11);
    pthread_exit((void *)77);
    pthread_cleanup_pop(0);
    return 74;
}
