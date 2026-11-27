// SPDX-License-Identifier: MIT
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
typedef unsigned long long U;
extern unsigned long long cas_1_r(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_1_a(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_1_l(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_1_al(void *, unsigned long long, unsigned long long,
                                   unsigned long long, unsigned long long *);
extern unsigned long long cas_2_r(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_2_a(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_2_l(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_2_al(void *, unsigned long long, unsigned long long,
                                   unsigned long long, unsigned long long *);
extern unsigned long long cas_4_r(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_4_a(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_4_l(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_4_al(void *, unsigned long long, unsigned long long,
                                   unsigned long long, unsigned long long *);
extern unsigned long long cas_8_r(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_8_a(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_8_l(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long cas_8_al(void *, unsigned long long, unsigned long long,
                                   unsigned long long, unsigned long long *);
extern unsigned long long swp_1_r(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_1_a(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_1_l(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_1_al(void *, unsigned long long, unsigned long long,
                                   unsigned long long, unsigned long long *);
extern unsigned long long swp_2_r(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_2_a(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_2_l(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_2_al(void *, unsigned long long, unsigned long long,
                                   unsigned long long, unsigned long long *);
extern unsigned long long swp_4_r(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_4_a(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_4_l(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_4_al(void *, unsigned long long, unsigned long long,
                                   unsigned long long, unsigned long long *);
extern unsigned long long swp_8_r(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_8_a(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_8_l(void *, unsigned long long, unsigned long long,
                                  unsigned long long, unsigned long long *);
extern unsigned long long swp_8_al(void *, unsigned long long, unsigned long long,
                                   unsigned long long, unsigned long long *);
struct Test {
    U (*fn)(void *, U, U, U, U *);
    unsigned size;
    int cas;
    const char *name;
};
static struct Test tests[] = {
    {cas_1_r, 1, 1, "cas_1_r"},   {cas_1_a, 1, 1, "cas_1_a"},   {cas_1_l, 1, 1, "cas_1_l"},
    {cas_1_al, 1, 1, "cas_1_al"}, {cas_2_r, 2, 1, "cas_2_r"},   {cas_2_a, 2, 1, "cas_2_a"},
    {cas_2_l, 2, 1, "cas_2_l"},   {cas_2_al, 2, 1, "cas_2_al"}, {cas_4_r, 4, 1, "cas_4_r"},
    {cas_4_a, 4, 1, "cas_4_a"},   {cas_4_l, 4, 1, "cas_4_l"},   {cas_4_al, 4, 1, "cas_4_al"},
    {cas_8_r, 8, 1, "cas_8_r"},   {cas_8_a, 8, 1, "cas_8_a"},   {cas_8_l, 8, 1, "cas_8_l"},
    {cas_8_al, 8, 1, "cas_8_al"}, {swp_1_r, 1, 0, "swp_1_r"},   {swp_1_a, 1, 0, "swp_1_a"},
    {swp_1_l, 1, 0, "swp_1_l"},   {swp_1_al, 1, 0, "swp_1_al"}, {swp_2_r, 2, 0, "swp_2_r"},
    {swp_2_a, 2, 0, "swp_2_a"},   {swp_2_l, 2, 0, "swp_2_l"},   {swp_2_al, 2, 0, "swp_2_al"},
    {swp_4_r, 4, 0, "swp_4_r"},   {swp_4_a, 4, 0, "swp_4_a"},   {swp_4_l, 4, 0, "swp_4_l"},
    {swp_4_al, 4, 0, "swp_4_al"}, {swp_8_r, 8, 0, "swp_8_r"},   {swp_8_a, 8, 0, "swp_8_a"},
    {swp_8_l, 8, 0, "swp_8_l"},   {swp_8_al, 8, 0, "swp_8_al"}};
static unsigned checks;
static void check(int ok, const char *what) {
    ++checks;
    if (!ok) {
        printf("FAIL %s check=%u\n", what, checks);
        exit(1);
    }
}
extern U cas_base_alias(void *, U), cas_value_alias(void *, U), swp_base_target(void *, U),
    swp_base_source(void *, U);
extern U cas_zero_expected(void *, U), cas_zero_replacement(void *, U), swp_zero_source(void *, U),
    swp_zero_target(void *, U);
extern U reservation(void *, U, U, U *), atomic_loop(void *, U);
extern U cas_sp(U, U, U, U *), swp_sp(U, U, U, U *);
static const U values[] = {
    0, 1, 0x80, 0x8000, 0x80000000ULL, 0x8000000000000000ULL, 0xfedcba9876543210ULL, ~0ULL};
static volatile unsigned count;
static volatile unsigned lock;
static unsigned protected_count;
static void *worker(void *arg) {
    for (unsigned i = 0; i < 1000; i++) {
        unsigned old = __atomic_load_n(&count, __ATOMIC_RELAXED);
        while (!__atomic_compare_exchange_n(&count, &old, old + 1, 0, __ATOMIC_ACQ_REL,
                                            __ATOMIC_ACQUIRE)) {
        }
        while (__atomic_exchange_n(&lock, 1, __ATOMIC_ACQUIRE)) {
        }
        protected_count++;
        __atomic_store_n(&lock, 0, __ATOMIC_RELEASE);
    }
    return 0;
}
int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "hints")) {
        for (unsigned i = 0; i < 16; i++) {
            U flags = (U)i << 28, out;
            __asm__ volatile("msr nzcv,%1\nwfe\nsev\nsevl\nmrs %0,nzcv"
                             : "=r"(out)
                             : "r"(flags)
                             : "cc");
            check(out == flags, "WFE/SEV/SEVL NZCV");
        }
        printf("PASS hint_checks=%u\n", checks);
        return 0;
    }
    if (argc > 1) {
        unsigned char *p = mmap(0, 8192, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p == (void *)-1)
            return 3;
        U flags = 0;
        for (unsigned i = 0; i < 64; i++) {
            *(U *)p = i;
            tests[31].fn(p, i, 0, 0, &flags);
        }
        if (!strcmp(argv[1], "unaligned"))
            p++;
        else if (!strcmp(argv[1], "readonly"))
            mprotect(p, 8192, PROT_READ);
        else if (!strcmp(argv[1], "unmapped"))
            munmap(p, 8192);
        else
            return 4;
        tests[31].fn(p, 1, 0, 0, &flags);
        return 5;
    }
    for (unsigned t = 0; t < sizeof(tests) / sizeof(tests[0]); t++) {
        struct Test *x = &tests[t];
        U mask = x->size == 8 ? ~0ULL : ((1ULL << (8 * x->size)) - 1);
        for (unsigned v = 0; v < sizeof(values) / sizeof(values[0]); v++)
            for (unsigned miss = 0; miss < 2; miss++) {
                _Alignas(16) unsigned char mem[32], expected[32];
                memset(mem, 0xa5, sizeof(mem));
                U initial = values[v] & mask,
                  source = x->cas ? ((initial + miss) & mask) : (values[(v + 3) % 8] & mask);
                U replacement = values[(v + 5) % 8] & mask, flags = (U)((v + miss) & 15) << 28,
                  outflags = 0;
                memcpy(mem + 8, &initial, x->size);
                memcpy(expected, mem, sizeof(mem));
                U desired = x->cas ? replacement : source;
                if (!x->cas || source == initial)
                    memcpy(expected + 8, &desired, x->size);
                U high = x->size < 4 ? 0xaabbccdd00000000ULL : 0;
                U result = x->fn(mem + 8, source | high, replacement | high, flags, &outflags);
                check(result == initial, x->name);
                check(outflags == flags, "NZCV");
                check(!memcmp(mem, expected, sizeof(mem)), "memory/canaries");
            }
    }
    _Alignas(16) U a = 0x123456789abcdef0ULL;
    U initial = a, desired = 0x778899aabbccddeeULL;
    a = (uint32_t)(uintptr_t)&a;
    check(cas_base_alias(&a, desired) == (uint32_t)(uintptr_t)&a, "CAS base alias result");
    check(a == ((initial & 0xffffffff00000000ULL) | (uint32_t)desired) || a == (uint32_t)desired,
          "CAS base alias memory");
    a = initial;
    check(cas_value_alias(&a, 1) == initial && a == initial, "CAS operand alias fail");
    a = initial;
    check(cas_value_alias(&a, initial) == initial && a == initial, "CAS operand alias success");
    a = initial;
    check(swp_base_target(&a, desired) == initial && a == desired, "SWP base target alias");
    a = initial;
    check(swp_base_source(&a, 0) == initial && a == (U)(uintptr_t)&a, "SWP base source alias");
    a = 0;
    cas_zero_expected(&a, desired);
    check(a == desired, "CAS XZR expected");
    a = initial;
    check(cas_zero_replacement(&a, initial) == initial && a == 0, "CAS XZR replacement");
    a = initial;
    check(swp_zero_source(&a, 0) == initial && a == 0, "SWP XZR source");
    a = initial;
    swp_zero_target(&a, desired);
    check(a == desired, "SWP XZR target");
    U sp_result = 0;
    check(cas_sp(initial, initial, desired, &sp_result) == initial && sp_result == desired,
          "CAS SP base");
    check(swp_sp(initial, desired, 0, &sp_result) == initial && sp_result == desired,
          "SWP SP base");
    U pair[2];
    a = initial;
    check(reservation(&a, desired, ~desired, pair) == 1, "STXR invalidated");
    check(pair[0] == initial && pair[1] == initial && a == desired, "exclusive/LSE memory");
    a = initial;
    atomic_loop(&a, 1000);
    check(a == initial, "resident native atomic loop");
    pthread_t threads[3];
    for (unsigned i = 0; i < 3; i++)
        check(!pthread_create(threads + i, 0, worker, 0), "pthread_create");
    for (unsigned i = 0; i < 3; i++)
        check(!pthread_join(threads[i], 0), "pthread_join");
    check(count == 3000, "concurrent CAS counter");
    check(protected_count == 3000, "concurrent SWP lock");
    printf("PASS checks=%u count=%u protected=%u\n", checks, count, protected_count);
    return 0;
}
