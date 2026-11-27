/* SPDX-License-Identifier: MIT */
#include "cxx_fixture.hpp"
#include <pthread.h>
#include <stdio.h>
static int destroyed, nested_count;
struct Captured : ExceptionBase {
    Captured() {
        value = 71;
    }
    ~Captured() override {
        __atomic_add_fetch(&destroyed, 1, __ATOMIC_SEQ_CST);
    }
};
static void *consume_exception(void *primary) {
    if (__cxxabiv1::__cxa_current_primary_exception())
        return (void *)1;
    try {
        __cxxabiv1::__cxa_rethrow_primary_exception(primary);
    } catch (const Captured &error) {
        if (error.value != 71 || destroyed || __cxxabiv1::__cxa_uncaught_exceptions())
            return (void *)2;
        void *retained = __cxxabiv1::__cxa_current_primary_exception();
        if (retained != primary)
            return (void *)3;
        __cxxabiv1::__cxa_decrement_exception_refcount(retained);
        return nullptr;
    }
    return (void *)4;
}
struct Inner {
    ~Inner() {
        nested_count = (int)__cxxabiv1::__cxa_uncaught_exceptions();
    }
};
struct Nested {
    ~Nested() {
        try {
            Inner inner;
            throw 3;
        } catch (int) {
            if (__cxxabiv1::__cxa_uncaught_exceptions() != 1)
                nested_count = -1;
        }
    }
};
extern "C" int main() {
    void *primary = nullptr;
    try {
        throw Captured();
    } catch (const Captured &) {
        primary = __cxxabiv1::__cxa_current_primary_exception();
    }
    if (!primary || destroyed || __cxxabiv1::__cxa_current_primary_exception())
        return 1;
    pthread_t threads[4];
    for (auto &thread : threads)
        if (pthread_create(&thread, nullptr, consume_exception, primary))
            return 2;
    for (auto thread : threads) {
        void *result;
        if (pthread_join(thread, &result) || result)
            return 3;
    }
    if (destroyed)
        return 4;
    __cxxabiv1::__cxa_decrement_exception_refcount(primary);
    if (destroyed != 1)
        return 5;
    try {
        Nested nested;
        throw 5;
    } catch (int value) {
        if (value != 5 || nested_count != 2 || __cxxabiv1::__cxa_uncaught_exceptions())
            return 6;
    }
    ExceptionDerived object(99);
    try {
        throw &object;
    } catch (const ExceptionBase *base) {
        if (base != static_cast<const ExceptionBase *>(&object) || base->value != 99)
            return 7;
    }
    ExceptionBase *empty = nullptr;
    try {
        (void)typeid(*empty);
        return 8;
    } catch (const std::bad_typeid &) {
    }
    puts("exceptions:primary-refcount cross-thread nested pointer-adjustment");
    return 0;
}
