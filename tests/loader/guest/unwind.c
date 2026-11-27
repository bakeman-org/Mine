/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <libunwind.h>
#include <mach-o/compact_unwind_encoding.h>
#include <mine/unwind_abi.h>
#include <stdio.h>
#include <string.h>
#include <unwind.h>

extern int unwind_dylib(int (*)(void));
int unwind_leaf(void);
int unwind_middle(void);
int main(int, char **);
static __thread unsigned mask, count;
static __thread unsigned expected_mask = 15;
static int section_kind;
static int record(void *address, void *start) {
    Dl_info info;
    if (!dladdr(address, &info) || !info.dli_fname || !info.dli_fbase)
        return 0;
    if (start == (void *)unwind_leaf)
        mask |= 1;
    else if (start == (void *)unwind_dylib)
        mask |= 2;
    else if (start == (void *)unwind_middle)
        mask |= 4;
    else if (start == (void *)main)
        mask |= 8;
    return 1;
}
static _Unwind_Reason_Code trace(struct _Unwind_Context *frame, void *argument) {
    (void)argument;
    if (++count > 40)
        return _URC_NORMAL_STOP;
    void *ip = (void *)_Unwind_GetIP(frame);
    record(ip, (void *)_Unwind_GetRegionStart(frame));
    return _URC_NO_REASON;
}
__attribute__((noinline)) int unwind_leaf(void) {
#ifdef MINE_FORCE_DWARF
    // DW_CFA_GNU_args_size(0) leaves the machine state unchanged but cannot be
    // represented by x86_64 compact unwind. Clang must emit a DWARF FDE here.
    __asm__ volatile(".cfi_escape 0x2e, 0" : : : "memory");
#endif
    struct dyld_unwind_sections sections;
    if (!_dyld_find_unwind_sections((void *)unwind_leaf, &sections) || !sections.mh)
        return 140;
    if (section_kind == 1 &&
        (!sections.compact_unwind_section || !sections.compact_unwind_section_length))
        return 141;
    if (section_kind == 2 && (!sections.dwarf_section || !sections.dwarf_section_length))
        return 142;
    mask = count = 0;
    if (_Unwind_Backtrace(trace, NULL) != _URC_END_OF_STACK || mask != expected_mask || count < 4)
        return 143;
    unw_context_t context;
    unw_cursor_t cursor;
    if (unw_getcontext(&context) || unw_init_local(&cursor, &context))
        return 144;
    unw_proc_info_t info;
    if (unw_get_proc_info(&cursor, &info))
        return 149;
    int uses_dwarf = (info.format & UNWIND_X86_64_MODE_MASK) == UNWIND_X86_64_MODE_DWARF;
    if ((section_kind == 2) != uses_dwarf)
        return 150;
    mask = count = 0;
    int step;
    do {
        unw_word_t ip;
        if (unw_get_reg(&cursor, UNW_REG_IP, &ip) || ++count > 40)
            return 145;
        if (unw_get_proc_info(&cursor, &info) == 0)
            record((void *)ip, (void *)info.start_ip);
        step = unw_step(&cursor);
    } while (step > 0);
    if (step != 0 || mask != expected_mask || count < 4)
        return 146;
    return 0;
}
__attribute__((noinline)) int unwind_middle(void) {
    int result = unwind_dylib(unwind_leaf);
    __asm__ volatile("" : "+r"(result));
    return result;
}
static void *worker(void *argument) {
    (void)argument;
    expected_mask = 7; // This stack contains the worker entry instead of main.
    return (void *)(long)unwind_middle();
}
int main(int argc, char **argv) {
    if (argc != 2)
        return 147;
    section_kind = !strcmp(argv[1], "compact") ? 1 : 2;
    if (_dyld_find_unwind_sections((void *)1, &(struct dyld_unwind_sections){0}))
        return 148;
    int result = unwind_middle();
    if (result)
        return result;
    pthread_t threads[2];
    for (int i = 0; i < 2; ++i)
        if (pthread_create(&threads[i], NULL, worker, NULL))
            return 151;
    for (int i = 0; i < 2; ++i) {
        void *value;
        if (pthread_join(threads[i], &value) || value)
            return 152;
    }
    printf("unwind:%s cross-dylib backtrace cursor\n", argv[1]);
    return 0;
}
