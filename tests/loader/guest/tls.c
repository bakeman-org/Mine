#include <mine/system.h>
static __thread int initialized = 17;
static __thread int zero;
static __thread int aligned __attribute__((aligned(64))) = 5;
extern int fixture_tls_increment(void);
static void *worker(void *argument) {
    if (((unsigned long)&aligned & 63) || aligned != 5)
        return (void *)3;
    aligned = 8;
    if (initialized != 17 || zero || fixture_tls_increment() != 10)
        return (void *)1;
    initialized = 99;
    zero = 2;
    if (pthread_self() == *(pthread_t *)argument)
        return (void *)2;
    return (void *)42;
}
int main(void) {
    if (((unsigned long)&aligned & 63) || aligned != 5)
        return 30;
    pthread_t thread, main_id = pthread_self();
    void *result = 0;
    initialized = 23;
    zero = 4;
    if (fixture_tls_increment() != 10 || pthread_create(&thread, NULL, worker, &main_id) ||
        pthread_join(thread, &result))
        return 12;
    if (result != (void *)42 || initialized != 23 || zero != 4 || aligned != 5 ||
        fixture_tls_increment() != 11)
        return 13;
    puts("tls:isolated");
    return 0;
}
