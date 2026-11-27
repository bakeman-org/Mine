/* SPDX-License-Identifier: MIT */
#include <libunwind.h>
#include <objc/objc.h>
#include <stdlib.h>
struct Guard {
    int *value;
    ~Guard() {
        ++*value;
    }
};
extern "C" void objc_throw_from_fixture(id, int *);
static __attribute__((noinline)) void check_frame_format(void) {
    unw_context_t context;
    unw_cursor_t cursor;
    if (unw_getcontext(&context) || unw_init_local(&cursor, &context))
        abort();
    while (unw_step(&cursor) > 0) {
        unw_proc_info_t info;
        if (unw_get_proc_info(&cursor, &info))
            abort();
        if (info.start_ip == (unw_word_t)&objc_throw_from_fixture) {
            bool dwarf = (info.format & 0x0f000000) == 0x04000000;
#ifdef MINE_FORCE_DWARF
            if (!dwarf)
                abort();
#else
            if (dwarf)
                abort();
#endif
            return;
        }
    }
    abort();
}
extern "C" __attribute__((noinline)) void objc_throw_from_fixture(id object, int *value) {
    Guard guard{value};
#ifdef MINE_FORCE_DWARF
    asm volatile(".cfi_escape 0x2e, 0" ::: "memory");
#endif
    check_frame_format();
    @throw object;
}
extern "C" __attribute__((noinline)) void objc_cpp_throw_from_fixture(int *value) {
    Guard guard{value};
    throw 42L;
}
