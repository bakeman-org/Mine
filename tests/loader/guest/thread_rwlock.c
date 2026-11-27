/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
_Static_assert(sizeof(pthread_rwlock_t) == 200, "Darwin rwlock");
_Static_assert(sizeof(pthread_rwlockattr_t) == 24, "Darwin rwlock attributes");
static pthread_rwlock_t lock = PTHREAD_RWLOCK_INITIALIZER;
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition;
static int reader_ready, writer_ready, go, value;
static void *reader(void *argument) {
    (void)argument;
    if (pthread_rwlock_rdlock(&lock))
        return (void *)1;
    pthread_mutex_lock(&mutex);
    reader_ready = 1;
    pthread_cond_broadcast(&condition);
    while (!go)
        pthread_cond_wait(&condition, &mutex);
    pthread_mutex_unlock(&mutex);
    return (void *)(long)pthread_rwlock_unlock(&lock);
}
static void *writer(void *argument) {
    (void)argument;
    pthread_mutex_lock(&mutex);
    writer_ready = 1;
    pthread_cond_broadcast(&condition);
    pthread_mutex_unlock(&mutex);
    if (pthread_rwlock_wrlock(&lock))
        return (void *)2;
    value = 42;
    return (void *)(long)pthread_rwlock_unlock(&lock);
}
int main(void) {
    pthread_condattr_t cond_attr;
    pthread_mutexattr_t mutex_attr;
    int shared;
    if (pthread_condattr_init(&cond_attr) ||
        pthread_condattr_setpshared(&cond_attr, PTHREAD_PROCESS_PRIVATE) ||
        pthread_condattr_setpshared(&cond_attr, PTHREAD_PROCESS_SHARED) != 45 ||
        pthread_condattr_getpshared(&cond_attr, &shared) || shared != PTHREAD_PROCESS_PRIVATE ||
        pthread_cond_init(&condition, &cond_attr) || pthread_condattr_destroy(&cond_attr) ||
        pthread_condattr_getpshared(&cond_attr, &shared) != 22)
        return 121;
    if (pthread_mutexattr_init(&mutex_attr) ||
        pthread_mutexattr_setpshared(&mutex_attr, PTHREAD_PROCESS_PRIVATE) ||
        pthread_mutexattr_setpshared(&mutex_attr, PTHREAD_PROCESS_SHARED) != 45 ||
        pthread_mutexattr_getpshared(&mutex_attr, &shared) || shared != PTHREAD_PROCESS_PRIVATE ||
        pthread_mutexattr_destroy(&mutex_attr))
        return 122;
    if (pthread_rwlock_rdlock(&lock))
        return 123;
    pthread_t reading, writing;
    if (pthread_create(&reading, NULL, reader, NULL) ||
        pthread_create(&writing, NULL, writer, NULL))
        return 124;
    pthread_mutex_lock(&mutex);
    while (!reader_ready || !writer_ready)
        pthread_cond_wait(&condition, &mutex);
    // The second reader entered while main retained its own read lock.
    if (value || pthread_rwlock_trywrlock(&lock) != 16 || pthread_rwlock_destroy(&lock) != 16)
        return 125;
    go = 1;
    pthread_cond_broadcast(&condition);
    pthread_mutex_unlock(&mutex);
    pthread_rwlock_unlock(&lock);
    void *result;
    if (pthread_join(reading, &result) || result || pthread_join(writing, &result) || result ||
        pthread_rwlock_tryrdlock(&lock) || value != 42 || pthread_rwlock_unlock(&lock) ||
        pthread_rwlock_destroy(&lock))
        return 126;
    pthread_rwlockattr_t attr;
    if (pthread_rwlockattr_init(&attr) ||
        pthread_rwlockattr_setpshared(&attr, PTHREAD_PROCESS_SHARED) != 45 ||
        pthread_rwlockattr_getpshared(&attr, &shared) || shared != PTHREAD_PROCESS_PRIVATE ||
        pthread_rwlock_init(&lock, &attr) || pthread_rwlockattr_destroy(&attr) ||
        pthread_rwlock_trywrlock(&lock) || pthread_rwlock_unlock(&lock) ||
        pthread_rwlock_destroy(&lock))
        return 127;
    if (pthread_cond_destroy(&condition) || pthread_mutex_destroy(&mutex))
        return 128;
    puts("rwlock:parallel-readers exclusive-writer attributes:private");
    return 0;
}
