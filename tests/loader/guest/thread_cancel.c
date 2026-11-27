/* SPDX-License-Identifier: MIT */
#include <mine/system.h>
#include <stdatomic.h>
static pthread_mutex_t mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t condition = PTHREAD_COND_INITIALIZER;
static int ready, release, cleanups, destructors;
static pthread_key_t key;
static pthread_t target;
static void unlock(void *value) {
    if (value != &mutex || pthread_mutex_unlock(&mutex))
        _exit(101);
    ++cleanups;
}
static void destructor(void *value) {
    if (value != (void *)1 || !pthread_self_is_exiting_np())
        _exit(102);
    ++destructors;
}
static void *waiter(void *argument) {
    int disabled = (argument == (void *)2), old = -1;
    if (disabled &&
        (pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, &old) || old != PTHREAD_CANCEL_ENABLE))
        _exit(103);
    pthread_setspecific(key, (void *)1);
    pthread_mutex_lock(&mutex);
    pthread_cleanup_push(unlock, &mutex);
    ready = 1;
    pthread_cond_broadcast(&condition);
    while (!release) {
        if (argument == (void *)1) {
            struct timespec deadline;
            clock_gettime(CLOCK_REALTIME, &deadline);
            deadline.tv_sec += 60;
            if (pthread_cond_timedwait(&condition, &mutex, &deadline))
                _exit(104);
        } else if (pthread_cond_wait(&condition, &mutex))
            _exit(105);
    }
    if (disabled) {
        if (pthread_setcancelstate(PTHREAD_CANCEL_ENABLE, &old) || old != PTHREAD_CANCEL_DISABLE)
            _exit(106);
        pthread_testcancel();
        _exit(107);
    }
    pthread_cleanup_pop(1);
    return (void *)42;
}
static void *joiner(void *argument) {
    (void)argument;
    pthread_setspecific(key, (void *)1);
    pthread_mutex_lock(&mutex);
    ready = 2;
    pthread_cond_broadcast(&condition);
    pthread_mutex_unlock(&mutex);
    pthread_join(target, NULL);
    return (void *)3;
}
static atomic_uint steps, acknowledged, resume;
static void canceled_cleanup(void *arg) {
    if (arg != &steps || !pthread_self_is_exiting_np())
        _exit(121);
    ++cleanups;
}
static void *async_worker(void *arg) {
    long mode = (long)arg;
    int old = -1;
    if (mode == 1 &&
        (pthread_setcancelstate(PTHREAD_CANCEL_DISABLE, &old) || old != PTHREAD_CANCEL_ENABLE))
        _exit(122);
    if (mode != 2 && (pthread_setcanceltype(PTHREAD_CANCEL_ASYNCHRONOUS, &old) ||
                      old != PTHREAD_CANCEL_DEFERRED))
        _exit(123);
    if (pthread_setspecific(key, (void *)1))
        _exit(124);
    pthread_cleanup_push(canceled_cleanup, &steps);
    atomic_store(&steps, 1);
    if (mode == 0) {
        // Deliberately no cancellation point, system call or host callback.
        for (;;)
            atomic_fetch_add_explicit(&steps, 1, memory_order_relaxed);
    } else if (mode == 3) {
        pthread_cancel(pthread_self());
    } else {
        while (atomic_load(&resume) != 1) {}
        atomic_store(&acknowledged, 1);
        while (atomic_load(&resume) != 2) {}
        if (mode == 1)
            pthread_setcancelstate(PTHREAD_CANCEL_ENABLE, &old);
        else
            pthread_setcanceltype(PTHREAD_CANCEL_ASYNCHRONOUS, &old);
    }
    pthread_cleanup_pop(0);
    _exit(125);
}
int main(void) {
    int old = 17;
    if (pthread_setcancelstate(8, &old) != 22 || old != 17 ||
        pthread_setcanceltype(8, &old) != 22 || old != 17 ||
        pthread_setcanceltype(PTHREAD_CANCEL_ASYNCHRONOUS, &old) || old != PTHREAD_CANCEL_DEFERRED ||
        pthread_setcanceltype(PTHREAD_CANCEL_DEFERRED, &old) || old != PTHREAD_CANCEL_ASYNCHRONOUS ||
        pthread_key_create(&key, destructor))
        return 110;
    for (long mode = 0; mode < 3; ++mode) {
        ready = release = 0;
        pthread_t thread;
        if (pthread_create(&thread, NULL, waiter, (void *)mode))
            return 111;
        pthread_mutex_lock(&mutex);
        while (!ready)
            pthread_cond_wait(&condition, &mutex);
        if (pthread_cancel(thread))
            return 112;
        if (mode == 2) {
            // The request stays pending while cancellation is disabled.
            release = 1;
            pthread_cond_broadcast(&condition);
        }
        pthread_mutex_unlock(&mutex);
        void *result;
        if (pthread_join(thread, &result) || result != PTHREAD_CANCELED || cleanups != mode + 1 ||
            destructors != mode + 1)
            return 113;
        if (pthread_mutex_trylock(&mutex) || pthread_mutex_unlock(&mutex))
            return 114;
    }
    ready = release = 0;
    if (pthread_create(&target, NULL, waiter, NULL))
        return 115;
    pthread_mutex_lock(&mutex);
    while (ready != 1)
        pthread_cond_wait(&condition, &mutex);
    pthread_mutex_unlock(&mutex);
    pthread_t joining;
    if (pthread_create(&joining, NULL, joiner, NULL))
        return 116;
    pthread_mutex_lock(&mutex);
    while (ready != 2)
        pthread_cond_wait(&condition, &mutex);
    // Give the joining thread a blocking wait before requesting cancellation.
    struct timespec deadline;
    clock_gettime(CLOCK_REALTIME, &deadline);
    deadline.tv_nsec += 50000000;
    if (deadline.tv_nsec >= 1000000000) {
        ++deadline.tv_sec;
        deadline.tv_nsec -= 1000000000;
    }
    int status;
    do {
        status = pthread_cond_timedwait(&condition, &mutex, &deadline);
    } while (status == 0);
    if (status != 60 || pthread_cancel(joining))
        return 117;
    pthread_mutex_unlock(&mutex);
    void *result;
    if (pthread_join(joining, &result) || result != PTHREAD_CANCELED)
        return 118;
    pthread_mutex_lock(&mutex);
    release = 1;
    pthread_cond_broadcast(&condition);
    pthread_mutex_unlock(&mutex);
    // A canceled joiner must release its exclusive claim on the target.
    if (pthread_join(target, &result) || result != (void *)42 || cleanups != 4 || destructors != 5)
        return 119;
    if (pthread_cond_destroy(&condition) || pthread_mutex_destroy(&mutex))
        return 120;
    for (long mode = 0; mode != 4; ++mode) {
        pthread_t t;
        atomic_store(&acknowledged, 0);
        atomic_store(&resume, 0);
        atomic_store(&steps, 0);
        if (pthread_create(&t, NULL, async_worker, (void *)mode))
            return 126;
        while (atomic_load(&steps) < (mode == 0 ? 64u : 1u)) {}
        if (mode != 3 && pthread_cancel(t))
            return 127;
        if (mode == 1 || mode == 2) {
            atomic_store(&resume, 1);
            while (!atomic_load(&acknowledged)) {}
            atomic_store(&resume, 2);
        }
        if (pthread_join(t, &result) || result != PTHREAD_CANCELED ||
            cleanups != mode + 5 || destructors != mode + 6)
            return 128;
    }
    puts("cancel:condition timed disabled join cleanup");
    return 0;
}
