/* SPDX-License-Identifier: MIT */
#include <cxxabi.h>
#include <errno.h>
#include <new>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int constructions, exceptions, new_handler_calls;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t changed = PTHREAD_COND_INITIALIZER;
static int arrived;
struct Guarded {
    int value;
    Guarded() {
        int attempt = __atomic_add_fetch(&constructions, 1, __ATOMIC_SEQ_CST);
        if (attempt == 1)
            throw 37;
        value = 73;
    }
    ~Guarded() {
        puts("static:destroyed");
    }
};
static Guarded &guarded() {
    static Guarded value;
    return value;
}
static void *worker(void *) {
    pthread_mutex_lock(&lock);
    if (++arrived == 8)
        pthread_cond_broadcast(&changed);
    else
        while (arrived != 8)
            pthread_cond_wait(&changed, &lock);
    pthread_mutex_unlock(&lock);
    try {
        return &guarded();
    } catch (int value) {
        if (value != 37)
            return nullptr;
        __atomic_add_fetch(&exceptions, 1, __ATOMIC_SEQ_CST);
        return &guarded();
    }
}
static void failing_new_handler() {
    ++new_handler_calls;
    throw std::bad_alloc();
}
extern "C" int main() {
    pthread_t threads[8];
    for (auto &thread : threads)
        if (pthread_create(&thread, nullptr, worker, nullptr))
            return 1;
    void *first = nullptr;
    for (auto thread : threads) {
        void *value = nullptr;
        if (pthread_join(thread, &value) || !value)
            return 2;
        if (!first)
            first = value;
        if (first != value || static_cast<Guarded *>(value)->value != 73)
            return 3;
    }
    if (constructions != 2 || exceptions != 1)
        return 4;
    void *aligned = ::operator new(21, std::align_val_t(128));
    if ((unsigned long)aligned % 128)
        return 5;
    memset(aligned, 0x5a, 21);
    ::operator delete(aligned, std::align_val_t(128));
    auto old = std::set_new_handler(failing_new_handler);
    try {
        void *unexpected = ::operator new((size_t)-1);
        ::operator delete(unexpected);
        return 6;
    } catch (const std::bad_alloc &error) {
        if (!*error.what())
            return 7;
    }
    // The global std::nothrow object belongs to libc++; test libc++abi's
    // nothrow allocation overload with the same public tag type here.
    if (::operator new((size_t)-1, std::nothrow_t{}))
        return 8;
    std::set_new_handler(old);
    if (new_handler_calls != 2)
        return 9;
    int status = -10;
    size_t size = 0;
    char *demangled = __cxxabiv1::__cxa_demangle("_Z3fooi", nullptr, &size, &status);
    if (status || !demangled || strcmp(demangled, "foo(int)") || size < 9)
        return 10;
    free(demangled);
    if (__cxxabiv1::__cxa_demangle("not-mangled", nullptr, nullptr, &status) || status != -2)
        return 11;
    puts("cxx:static-retry threads aligned-new bad-alloc demangle");
    return 0;
}
