/* SPDX-License-Identifier: MIT -- typed new/delete used by recent libc++ clients. */
#include <new>
#include <cstdlib>

namespace std {
struct __type_descriptor_t {};
}

__attribute__((visibility("default")))
void *operator new(std::size_t size, std::__type_descriptor_t) {
    void *memory = std::malloc(size ? size : 1);
    if (!memory)
        throw std::bad_alloc();
    return memory;
}

__attribute__((visibility("default")))
void operator delete(void *pointer, std::__type_descriptor_t) noexcept {
    std::free(pointer);
}
