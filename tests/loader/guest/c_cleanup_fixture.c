/* SPDX-License-Identifier: MIT -- compiled as C, requiring __gcc_personality_v0. */
#include <libunwind.h>
#include <stdio.h>
#include <stdlib.h>
struct cleanup {
    int *order;
    int digit;
};
static void release(struct cleanup *value) {
    *value->order = *value->order * 10 + value->digit;
}
extern void c_cleanup_frame(void (*callback)(int *), int *order);
__attribute__((noinline)) static int frame_format(void) {
    unw_context_t context;
    unw_cursor_t cursor;
    if (unw_getcontext(&context) || unw_init_local(&cursor, &context))
        return 0;
    while (unw_step(&cursor) > 0) {
        unw_proc_info_t info;
        if (unw_get_proc_info(&cursor, &info))
            return 0;
        if (info.start_ip == (unw_word_t)&c_cleanup_frame) {
            int dwarf = (info.format & 0x0f000000) == 0x04000000;
            if (!dwarf)
                fprintf(stderr, "c-cleanup: expected DWARF, format=%x\n", info.format);
            return dwarf;
        }
    }
    fprintf(stderr, "c-cleanup: frame not found\n");
    return 0;
}
__attribute__((noinline)) void c_cleanup_frame(void (*callback)(int *), int *order) {
    /* LLVM deliberately selects DWARF for __gcc_personality_v0 on Darwin. */
    struct cleanup outer __attribute__((cleanup(release))) = {order, 2};
    struct cleanup inner __attribute__((cleanup(release))) = {order, 1};
    if (!frame_format())
        abort();
    callback(order);
}
