/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
static int ready, proceed;
static pthread_key_t old_key, new_key;
static void forbidden_destructor(void *value) {
    (void)value;
    _exit(60);
}
static void *worker(void *argument) {
    (void)argument;
    if (pthread_setspecific(old_key, (void *)21))
        return (void *)1;
    pthread_mutex_lock(&mutex);
    ready = 1;
    pthread_cond_signal(&condition);
    while (!proceed)
        pthread_cond_wait(&condition, &mutex);
    pthread_mutex_unlock(&mutex);
    void *direct;
    __asm__ volatile("movq %%gs:(%1), %0" : "=r"(direct) : "r"(new_key * 8) : "memory");
    if (pthread_getspecific(new_key) || direct)
        return (void *)2;
    return NULL;
}
int main(void) {
    if (pthread_key_create(&old_key, forbidden_destructor) ||
        pthread_setspecific(old_key, (void *)22))
        return 61;
    pthread_t thread;
    if (pthread_create(&thread, NULL, worker, NULL))
        return 62;
    pthread_mutex_lock(&mutex);
    while (!ready)
        pthread_cond_wait(&condition, &mutex);
    if (pthread_key_delete(old_key) || pthread_key_create(&new_key, NULL) || new_key != old_key ||
        pthread_getspecific(new_key))
        return 63;
    proceed = 1;
    pthread_cond_signal(&condition);
    pthread_mutex_unlock(&mutex);
    void *result;
    if (pthread_join(thread, &result) || result || pthread_key_delete(new_key))
        return 64;
    if (pthread_key_delete(new_key) != 22 || pthread_setspecific(new_key, (void *)1) != 22 ||
        pthread_key_init_np(0, NULL) != 22 || pthread_key_init_np(256, NULL) != 22 ||
        pthread_getspecific(768))
        return 65;
    pthread_key_t all[PTHREAD_KEYS_MAX], extra;
    // Runtime libraries can own dynamic keys before main. Exhaust the actual
    // remaining space and verify unique keys in the advertised ABI range.
    int available = 0, error = 0;
    while (available < PTHREAD_KEYS_MAX && !(error = pthread_key_create(&all[available], NULL))) {
        if (all[available] < 256 || all[available] >= 768)
            return 66;
        for (int i = 0; i < available; ++i)
            if (all[i] == all[available])
                return 66;
        ++available;
    }
    if (!available || (available < PTHREAD_KEYS_MAX && error != 35))
        return 66;
    errno = 77;
    if (pthread_key_create(&extra, NULL) != 35 || errno != 77)
        return 67;
    for (int i = 0; i < available; ++i)
        if (pthread_key_delete(all[i]))
            return 68;
    pthread_cond_destroy(&condition);
    pthread_mutex_destroy(&mutex);
    puts("keys:reuse-cleared capacity:bounded-exhaustion");
    return 0;
}
