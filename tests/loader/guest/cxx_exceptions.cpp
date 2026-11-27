/* SPDX-License-Identifier: MIT */
#include "cxx_fixture.hpp"
#include <libunwind.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>

extern "C" void exception_middle(int, int *);
__attribute__((noinline)) static int frame_format() {
    unw_context_t context;
    unw_cursor_t cursor;
    if (unw_getcontext(&context) || unw_init_local(&cursor, &context))
        return -1;
    while (unw_step(&cursor) > 0) {
        unw_proc_info_t info{};
        if (unw_get_proc_info(&cursor, &info))
            return -1;
        if (info.start_ip == (unw_word_t)&exception_middle) {
            bool dwarf = (info.format & 0x0f000000) == 0x04000000;
#ifdef MINE_FORCE_DWARF
            return dwarf;
#else
            return !dwarf;
#endif
        }
    }
    return -1;
}
extern "C" __attribute__((noinline)) void exception_middle(int value, int *order) {
#ifdef MINE_FORCE_DWARF
    __asm__ volatile(".cfi_escape 0x2e, 0");
#endif
    if (frame_format() != 1)
        abort();
    Cleanup cleanup{order, 1, true};
    throw_from_dylib(value, order);
}
static void callback(int *order) {
    Cleanup cleanup{order, 4, true};
    throw ExceptionDerived(19);
}
static int exercise(int value) {
    if (__cxxabiv1::__cxa_uncaught_exceptions() ||
        dylib_exception_type() != &typeid(ExceptionDerived))
        return 1;
    int order = 0;
    try {
        try {
            exception_middle(value, &order);
        } catch (ExceptionBase &error) {
            if (error.value != value || order != 21 || __cxxabiv1::__cxa_uncaught_exceptions())
                return 2;
            error.value++;
            throw;
        }
    } catch (const ExceptionDerived &error) {
        if (error.value != value + 1 || order != 21)
            return 3;
    }
    order = 0;
    if (catch_in_dylib(callback, &order) != 19 || order != 43)
        return 4;
    ExceptionDerived object(77);
    SideBase *side = &object;
    if (dylib_cross_cast(side) != static_cast<ExceptionBase *>(&object) ||
        dynamic_cast<ExceptionDerived *>(static_cast<ExceptionBase *>(&object)) != &object)
        return 5;
    ExceptionBase plain;
    if (dynamic_cast<ExceptionDerived *>(&plain))
        return 6;
    try {
        (void)dynamic_cast<ExceptionDerived &>(plain);
        return 7;
    } catch (const std::bad_cast &) {
    }
    return __cxxabiv1::__cxa_uncaught_exceptions() ? 8 : 0;
}
static void *worker(void *argument) {
    for (int i = 0; i < 30; ++i)
        if (int error = exercise((int)(long)argument + i))
            return (void *)(long)error;
    return nullptr;
}
extern "C" int main() {
    HiddenRequestBase *request = dylib_hidden_request();
    if (!request || &typeid(*request) == &typeid(HiddenRequest))
        return 31;
    if (dynamic_cast<HiddenRequest *>(request) != request ||
        dynamic_cast<UnrelatedRequest *>(request))
        return 32;
    if (int error = exercise(5))
        return error;
    pthread_t threads[4];
    for (int i = 0; i < 4; ++i)
        if (pthread_create(&threads[i], nullptr, worker, (void *)(long)(i * 100)))
            return 9;
    for (auto thread : threads) {
        void *value = nullptr;
        if (pthread_join(thread, &value) || value)
            return 10 + (int)(long)value;
    }
    puts("exceptions:cross-dylib rethrow destructors rtti threads");
    return 0;
}
