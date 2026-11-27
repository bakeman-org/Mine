/* SPDX-License-Identifier: MIT */
#include <stdlib.h>

unsigned long __stack_chk_guard[8];
__attribute__((noreturn)) void __stack_chk_fail(void) {
    abort();
}

void mine_initialize_mach(void);
void mine_initialize_process(void);
void mine_initialize_stdio(void);
void mine_initialize_runes(void);
void mine_initialize_timezone(void);
__attribute__((constructor)) void mine_libsystem_init(void) {
    // The loader calls this before _objc_init; the ordinary constructor is a
    // fallback for profiles without libobjc. Both run under loader serialization.
    static int initialized;
    if (initialized)
        return;
    initialized = 1;
    do {
        arc4random_buf(__stack_chk_guard, sizeof(__stack_chk_guard));
    } while (!__stack_chk_guard[0]);
    mine_initialize_mach();
    mine_initialize_process();
    mine_initialize_stdio();
    mine_initialize_runes();
    mine_initialize_timezone();
}
