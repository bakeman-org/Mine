/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
static pthread_once_t once = PTHREAD_ONCE_INIT, retry = PTHREAD_ONCE_INIT;
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
static int ready, go, count, value, attempts;
static void initialize(void) {
    ++count;
    value = 42;
}
static void initialize_retry(void) {
    if (++attempts == 1)
        pthread_exit((void *)77);
    value = 99;
}
static void *worker(void *argument) {
    (void)argument;
    pthread_mutex_lock(&mutex);
    ++ready;
    pthread_cond_broadcast(&condition);
    while (!go)
        pthread_cond_wait(&condition, &mutex);
    pthread_mutex_unlock(&mutex);
    if (pthread_once(&once, initialize) || value != 42)
        return (void *)1;
    return NULL;
}
static void *retry_worker(void *argument) {
    (void)argument;
    if (pthread_once(&retry, initialize_retry) || value != 99)
        return (void *)2;
    return NULL;
}
int main(void) {
    pthread_t threads[8];
    for (int i = 0; i < 8; ++i)
        if (pthread_create(&threads[i], NULL, worker, NULL))
            return 80;
    pthread_mutex_lock(&mutex);
    while (ready != 8)
        pthread_cond_wait(&condition, &mutex);
    go = 1;
    pthread_cond_broadcast(&condition);
    pthread_mutex_unlock(&mutex);
    for (int i = 0; i < 8; ++i) {
        void *result;
        if (pthread_join(threads[i], &result) || result)
            return 81;
    }
    if (count != 1 || pthread_once(&once, initialize) || count != 1)
        return 82;
    void *result;
    if (pthread_create(threads, NULL, retry_worker, NULL) || pthread_join(threads[0], &result) ||
        result != (void *)77)
        return 83;
    if (pthread_create(threads, NULL, retry_worker, NULL) || pthread_join(threads[0], &result) ||
        result || attempts != 2 || value != 99)
        return 84;
    puts("once:8-threads exit:retry");
    return 0;
}
