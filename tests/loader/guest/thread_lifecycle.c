/* SPDX-License-Identifier: MIT */
#include <mine/system.h>

_Static_assert(sizeof(*((pthread_t)0)) == 8192, "Darwin pthread storage");
_Static_assert(__builtin_offsetof(struct mine_pthread, __cleanup_stack) == 8,
               "Darwin cleanup stack offset");
_Static_assert(sizeof(pthread_attr_t) == 64, "Darwin attributes");
_Static_assert(sizeof(pthread_once_t) == 16, "Darwin once");
static pthread_key_t rearmed, repeated;
static int trace[16], count, rounds, repeats;
static __thread int local = 7;
static pthread_t main_thread;

static void append(int event) {
    if (count >= 16)
        _exit(40);
    trace[count++] = event;
}
static void cleanup(void *argument) {
    if (!pthread_self_is_exiting_np() || local != 17)
        _exit(41);
    append((int)(long)argument);
}
static void destructor(void *value) {
    if (pthread_getspecific(rearmed) || local != 17 || !pthread_self_is_exiting_np())
        _exit(42);
    append(10 + (int)(long)value);
    ++rounds;
    if (rounds < 3 && pthread_setspecific(rearmed, (void *)(long)(rounds + 1)))
        _exit(43);
}
static void repeated_destructor(void *value) {
    if (pthread_getspecific(repeated) || value != (void *)100)
        _exit(44);
    append(20);
    ++repeats;
    if (pthread_setspecific(repeated, value))
        _exit(45);
}
static void fixed_destructor(void *value) {
    if (value != (void *)0x1234 || pthread_getspecific(255))
        _exit(46);
    append(30);
}
static void *worker(void *argument) {
    (void)argument;
    pthread_t self = pthread_self(), direct_self;
    int *direct_errno;
    unsigned long long id, direct_id;
    __asm__ volatile("movq %%gs:0, %0" : "=r"(direct_self));
    __asm__ volatile("movq %%gs:8, %0" : "=r"(direct_errno));
    __asm__ volatile("movq %%gs:-8, %0" : "=r"(direct_id));
    if (self != direct_self || self == main_thread || pthread_main_np() ||
        pthread_main_thread_np() != main_thread || self->__cleanup_stack ||
        pthread_threadid_np(NULL, &id) || !id || id != direct_id || direct_errno != __error())
        return (void *)1;
    if (*(pthread_t *)((char *)self + 224) != self || pthread_join(self, NULL) != 11)
        return (void *)2;
    errno = 73;
    local = 17;
    if (pthread_getspecific(rearmed) || pthread_getspecific(repeated) ||
        pthread_setspecific(rearmed, (void *)1) || pthread_setspecific(repeated, (void *)100))
        return (void *)3;
    void *value;
    __asm__ volatile("movq %%gs:(%1), %0" : "=r"(value) : "r"(rearmed * 8) : "memory");
    if (value != (void *)1)
        return (void *)4;
    // Exercise direct framework TSD in an unused test slot, outside objc4 slots 40..44.
    __asm__ volatile("movq %0, %%gs:2040" : : "r"((void *)0x1234) : "memory");
    pthread_cleanup_push(cleanup, (void *)1);
    pthread_cleanup_push(cleanup, (void *)2);
    pthread_exit((void *)42);
    pthread_cleanup_pop(0);
    pthread_cleanup_pop(0);
    return (void *)5;
}
static void popped(void *argument) {
    append((int)(long)argument);
}
int main(void) {
    main_thread = pthread_self();
    if (!main_thread || !pthread_main_np() || pthread_self_is_exiting_np())
        return 50;
    pthread_cleanup_push(popped, (void *)99);
    pthread_cleanup_pop(0);
    pthread_cleanup_push(popped, (void *)98);
    pthread_cleanup_pop(1);
    if (count != 1 || trace[0] != 98 || main_thread->__cleanup_stack)
        return 51;
    count = 0;
    errno = 19;
    if (pthread_key_create(&rearmed, destructor) ||
        pthread_key_create(&repeated, repeated_destructor) ||
        pthread_key_init_np(255, fixed_destructor))
        return 52;
    if (pthread_setspecific(rearmed, (void *)71))
        return 53;
    pthread_t thread;
    void *result;
    if (pthread_create(&thread, NULL, worker, NULL) || pthread_join(thread, &result) ||
        result != (void *)42)
        return 54;
    const int expected[] = {2, 1, 11, 20, 30, 12, 20, 13, 20, 20};
    if (count != 10 || memcmp(trace, expected, sizeof(expected)) || rounds != 3 ||
        repeats != PTHREAD_DESTRUCTOR_ITERATIONS || errno != 19 || local != 7 ||
        pthread_getspecific(rearmed) != (void *)71)
        return 55;
    if (pthread_key_delete(rearmed) || pthread_key_delete(repeated))
        return 56;
    puts("thread:identity-gs cleanup:lifo tsd:4-rounds");
    return 0;
}
