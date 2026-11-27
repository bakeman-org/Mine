/* SPDX-License-Identifier: MIT */
__attribute__((noinline)) int backtrace_fixture(int (*callback)(void)) {
    int value = callback();
    __asm__ volatile("" : "+r"(value));
    return value;
}
