/* SPDX-License-Identifier: MIT */
__attribute__((noinline)) int unwind_dylib(int (*callback)(void)) {
    int value = callback();
    __asm__ volatile("" : "+r"(value));
    return value;
}
