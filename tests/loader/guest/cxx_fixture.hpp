/* SPDX-License-Identifier: MIT */
#include <cxxabi.h>
#include <typeinfo>
struct ExceptionBase {
    int value = 0;
    virtual ~ExceptionBase() = default;
};
struct SideBase {
    int side = 23;
    virtual ~SideBase() = default;
};
struct ExceptionDerived : SideBase, virtual ExceptionBase {
    explicit ExceptionDerived(int value) {
        this->value = value;
    }
};
struct __attribute__((visibility("hidden"))) HiddenRequestBase {
    virtual ~HiddenRequestBase() = default;
};
struct __attribute__((visibility("hidden"))) HiddenRequest : HiddenRequestBase {};
struct __attribute__((visibility("hidden"))) UnrelatedRequest : HiddenRequestBase {};
struct Cleanup {
    int *order;
    int digit;
    bool unwinding;
    ~Cleanup() {
        if ((__cxxabiv1::__cxa_uncaught_exceptions() != 0) != unwinding)
            *order = -1000;
        else
            *order = *order * 10 + digit;
    }
};
extern "C" void throw_from_dylib(int, int *);
extern "C" int catch_in_dylib(void (*)(int *), int *);
extern "C" const std::type_info *dylib_exception_type();
extern "C" ExceptionBase *dylib_cross_cast(SideBase *);
extern "C" HiddenRequestBase *dylib_hidden_request();
