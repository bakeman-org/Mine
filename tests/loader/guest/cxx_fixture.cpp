/* SPDX-License-Identifier: MIT */
#include "cxx_fixture.hpp"
extern "C" __attribute__((noinline)) void throw_from_dylib(int value, int *order) {
    Cleanup cleanup{order, 2, true};
    throw ExceptionDerived(value);
}
extern "C" int catch_in_dylib(void (*callback)(int *), int *order) {
    Cleanup cleanup{order, 3, false};
    try {
        callback(order);
    } catch (const ExceptionBase &error) {
        return error.value;
    }
    return -1;
}
extern "C" const std::type_info *dylib_exception_type() {
    return &typeid(ExceptionDerived);
}
extern "C" ExceptionBase *dylib_cross_cast(SideBase *value) {
    return dynamic_cast<ExceptionBase *>(value);
}
extern "C" HiddenRequestBase *dylib_hidden_request() {
    static HiddenRequest request;
    return &request;
}
