/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
static int go, completed;
static pthread_key_t key;
static void destructor(void *value) {
    if (value != (void *)1)
        _exit(90);
    pthread_mutex_lock(&mutex);
    ++completed;
    pthread_cond_broadcast(&condition);
    pthread_mutex_unlock(&mutex);
}
static void *worker(void *argument) {
    char local;
    size_t size = pthread_get_stacksize_np(pthread_self());
    char *top = pthread_get_stackaddr_np(pthread_self());
    if (size < (size_t)argument || &local >= top || &local < top - size)
        _exit(91);
    if (pthread_setspecific(key, (void *)1))
        _exit(92);
    pthread_mutex_lock(&mutex);
    while (!go)
        pthread_cond_wait(&condition, &mutex);
    pthread_mutex_unlock(&mutex);
    return NULL;
}
int main(void) {
    pthread_attr_t attr;
    int state;
    size_t size;
    if (pthread_attr_init(&attr) || pthread_attr_getdetachstate(&attr, &state) ||
        state != PTHREAD_CREATE_JOINABLE || pthread_attr_getstacksize(&attr, &size) ||
        size != 512 * 1024 || pthread_attr_getguardsize(&attr, &size) || size != 4096)
        return 93;
    if (pthread_attr_setdetachstate(&attr, 99) != 22 ||
        pthread_attr_setstacksize(&attr, 8192) != 22 ||
        pthread_attr_setstacksize(&attr, 16385) != 22 || pthread_attr_setguardsize(&attr, 3) != 22)
        return 94;
    if (pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED) ||
        pthread_attr_setstacksize(&attr, 1024 * 1024) || pthread_attr_setguardsize(&attr, 8192) ||
        pthread_attr_getguardsize(&attr, &size) || size != 8192 ||
        pthread_key_create(&key, destructor))
        return 95;
    pthread_t detached, later;
    if (pthread_create(&detached, &attr, worker, (void *)(1024 * 1024)) ||
        pthread_join(detached, NULL) != 22 || pthread_detach(detached) != 22)
        return 96;
    if (pthread_create(&later, NULL, worker, (void *)(512 * 1024)) || pthread_detach(later) ||
        pthread_join(later, NULL) != 22)
        return 97;
    if (pthread_attr_destroy(&attr) || pthread_attr_destroy(&attr) != 22 ||
        pthread_create(&later, &attr, worker, NULL) != 22)
        return 98;
    pthread_mutex_lock(&mutex);
    go = 1;
    pthread_cond_broadcast(&condition);
    while (completed != 2)
        pthread_cond_wait(&condition, &mutex);
    pthread_mutex_unlock(&mutex);
    // Detaching after the exit destructor has run also releases its handle.
    if (pthread_create(&later, NULL, worker, (void *)(512 * 1024)))
        return 99;
    pthread_mutex_lock(&mutex);
    while (completed != 3)
        pthread_cond_wait(&condition, &mutex);
    pthread_mutex_unlock(&mutex);
    if (pthread_detach(later))
        return 100;
    puts("attrs:stack-guard detach:cleanup");
    return 0;
}
