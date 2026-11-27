/* SPDX-License-Identifier: MIT -- ARM64 exclusive read-modify-write fusion probe. */
#include <pthread.h>
#include <stdio.h>
#include <stdint.h>
#include <stdlib.h>

static inline int fused_add(volatile int *p, int v) {
    int old, res;
    __asm__ volatile(
        "1: ldaxr %w0, [%1]\n"
        "   add %w0, %w0, %w2\n"
        "   stlxr %w3, %w0, [%1]\n"
        "   cbnz %w3, 1b\n"
        : "=&r"(old)
        : "r"(p), "r"(v), "r"(res)
        : "memory");
    return old;
}

static inline uint32_t fused_xor(volatile uint32_t *p, uint32_t v) {
    uint32_t old;
    int res;
    __asm__ volatile(
        "1: ldaxr %w0, [%1]\n"
        "   eor %w0, %w0, %w2\n"
        "   stlxr %w3, %w0, [%1]\n"
        "   cbnz %w3, 1b\n"
        : "=&r"(old)
        : "r"(p), "r"(v), "r"(res)
        : "memory");
    return old;
}

static inline uint8_t fused_addb(volatile uint8_t *p, uint8_t v) {
    uint8_t old;
    int res;
    __asm__ volatile(
        "1: ldaxrb %w0, [%1]\n"
        "   add %w0, %w0, %w2\n"
        "   stxrb %w3, %w0, [%1]\n"
        "   cbnz %w3, 1b\n"
        : "=&r"(old)
        : "r"(p), "r"(v), "r"(res)
        : "memory");
    return old;
}

static inline uint16_t fused_addh(volatile uint16_t *p, uint16_t v) {
    uint16_t old;
    int res;
    __asm__ volatile(
        "1: ldaxrh %w0, [%1]\n"
        "   add %w0, %w0, %w2\n"
        "   stxrh %w3, %w0, [%1]\n"
        "   cbnz %w3, 1b\n"
        : "=&r"(old)
        : "r"(p), "r"(v), "r"(res)
        : "memory");
    return old;
}

static inline uint64_t fused_add64(volatile uint64_t *p, uint64_t v) {
    uint64_t old;
    int res;
    __asm__ volatile(
        "1: ldaxr %0, [%1]\n"
        "   add %0, %0, %2\n"
        "   stlxr %w3, %0, [%1]\n"
        "   cbnz %w3, 1b\n"
        : "=&r"(old)
        : "r"(p), "r"(v), "r"(res)
        : "memory");
    return old;
}

static volatile int counter;
static volatile uint32_t flag;
static volatile uint8_t bytes;
static volatile uint16_t halves;
static volatile uint64_t wide;

static void *worker(void *arg) {
    (void)arg;
    for (int i = 0; i < 100000; ++i) fused_add(&counter, 1);
    return NULL;
}

static void *toggle_worker(void *arg) {
    (void)arg;
    for (int i = 0; i < 500000; ++i) fused_xor(&flag, 0x2);
    return NULL;
}

int main(void) {
    /* Warm single-threaded: crosses the JIT threshold into the fused path. */
    for (int i = 0; i < 1000000; ++i) fused_add(&counter, 1);
    if (counter != 1000000) {
        fprintf(stderr, "FAIL single-thread counter=%d want=1000000\n", counter);
        return 1;
    }

    /* Contended increments: 8 threads x 100k. */
    counter = 0;
    pthread_t threads[8];
    for (unsigned i = 0; i < 8; ++i) {
        if (pthread_create(&threads[i], NULL, worker, (void *)(uintptr_t)i)) return 2;
    }
    for (unsigned i = 0; i < 8; ++i) pthread_join(threads[i], NULL);
    if (counter != 800000) {
        fprintf(stderr, "FAIL contended counter=%d want=800000\n", counter);
        return 3;
    }

    for (int i = 0; i < 100000; ++i) fused_addb(&bytes, 1);
    for (int i = 0; i < 100000; ++i) fused_addh(&halves, 3);
    for (int i = 0; i < 100000; ++i) fused_add64(&wide, 7);

    if (bytes != (uint8_t)(100000 & 0xff)) {
        fprintf(stderr, "FAIL byte rmw bytes=%u want=%u\n", (unsigned)bytes, (unsigned)(100000 & 0xff));
        return 4;
    }
    if (halves != (uint16_t)(300000 & 0xffff)) {
        fprintf(stderr, "FAIL half rmw halves=%u want=%u\n", (unsigned)halves, (unsigned)(300000 & 0xffff));
        return 5;
    }
    if (wide != 700000ULL) {
        fprintf(stderr, "FAIL wide rmw wide=%llu want=700000\n", (unsigned long long)wide);
        return 6;
    }

    /* Two-thread exclusive toggle: bit0 must survive untouched (xor 0x2). */
    flag = 1;
    pthread_t a, b;
    pthread_create(&a, NULL, toggle_worker, NULL);
    pthread_create(&b, NULL, toggle_worker, NULL);
    pthread_join(a, NULL);
    pthread_join(b, NULL);
    if ((flag & 1) != 1) {
        fprintf(stderr, "FAIL toggle invariant flag=%u\n", (unsigned)flag);
        return 7;
    }

    printf("EXCLUSIVE_FUSED_OK(counter=%d wide=%llu bytes=%u halves=%u flag=%u)\n",
           counter, (unsigned long long)wide, (unsigned)bytes, (unsigned)halves, (unsigned)flag);
    return 0;
}
