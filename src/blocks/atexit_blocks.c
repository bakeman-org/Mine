/* SPDX-License-Identifier: MIT -- retained exit handlers for the Blocks ABI. */
#include <stdlib.h>

extern void *_Block_copy(const void *);
extern void _Block_release(const void *);
extern int __cxa_atexit(void (*)(void *), void *, void *);

static void invoke_exit_block(void *context) {
    ((void (^)(void))context)();
    _Block_release(context);
}

int atexit_b(void (^block)(void)) {
    if (!block) return -1;
    void *owned = _Block_copy(block);
    if (!owned) return -1;
    int result = __cxa_atexit(invoke_exit_block, owned, NULL);
    if (result) _Block_release(owned);
    return result;
}
