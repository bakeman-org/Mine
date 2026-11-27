/* SPDX-License-Identifier: MIT */
#include <libunwind.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
extern "C" void c_cleanup_frame(void (*)(int *), int *);
struct Cleanup {
    int *order;
    int digit;
    ~Cleanup() {
        *order = *order * 10 + digit;
    }
};
static void throw_callback(int *order) {
    Cleanup cleanup{order, 3};
    throw 71;
}
static void normal_callback(int *order) {
    *order = 9;
}
extern "C" void c_cleanup_middle(int *);
__attribute__((noinline)) static bool caller_format() {
    unw_context_t context;
    unw_cursor_t cursor;
    if (unw_getcontext(&context) || unw_init_local(&cursor, &context))
        return false;
    while (unw_step(&cursor) > 0) {
        unw_proc_info_t info{};
        if (unw_get_proc_info(&cursor, &info))
            return false;
        if (info.start_ip == (unw_word_t)&c_cleanup_middle) {
            bool dwarf = (info.format & 0x0f000000) == 0x04000000;
#ifdef MINE_FORCE_DWARF
            return dwarf;
#else
            return !dwarf;
#endif
        }
    }
    return false;
}
extern "C" __attribute__((noinline)) void c_cleanup_middle(int *order) {
#ifdef MINE_FORCE_DWARF
    __asm__ volatile(".cfi_escape 0x2e, 0");
#endif
    if (!caller_format()) {
        fprintf(stderr, "c-cleanup: unexpected C++ frame format\n");
        abort();
    }
    Cleanup cleanup{order, 4};
    c_cleanup_frame(throw_callback, order);
}
static void exercise() {
    int order = 0;
    c_cleanup_frame(normal_callback, &order);
    if (order != 912) {
        fprintf(stderr, "c-cleanup: normal order=%d\n", order);
        abort();
    }
    order = 0;
    try {
        c_cleanup_middle(&order);
        abort();
    } catch (int value) {
        if (value != 71 || order != 3124) {
            fprintf(stderr, "c-cleanup: exception=%d order=%d\n", value, order);
            abort();
        }
    }
}
static void *worker(void *) {
    for (int i = 0; i < 40; ++i)
        exercise();
    return nullptr;
}
extern "C" int main() {
    exercise();
    pthread_t threads[4];
    for (auto &thread : threads)
        if (pthread_create(&thread, nullptr, worker, nullptr))
            return 1;
    for (auto thread : threads)
        if (pthread_join(thread, nullptr))
            return 2;
    puts("c-cleanup:source-personality dwarf-c cross-dylib normal-return cpp-exception lifo "
         "threads");
    return 0;
}
