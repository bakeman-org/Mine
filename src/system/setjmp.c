/* SPDX-License-Identifier: MIT -- guest signal-mask portion of non-local jumps. */
#include <setjmp.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
/* The saved register area precedes the signal mask in each guest ABI. */
#if defined(__arm64__)
enum { mask_offset = 176 };
#else
enum { mask_offset = 80 };
#endif
__attribute__((visibility("hidden"))) void mine_jump_save_mask(jmp_buf env) {
    sigset_t mask;
    if(pthread_sigmask(SIG_BLOCK,NULL,&mask))abort();
    memcpy((char *)env+mask_offset,&mask,sizeof(mask));
}
__attribute__((visibility("hidden"))) void mine_jump_restore_mask(jmp_buf env) {
    sigset_t mask;memcpy(&mask,(const char *)env+mask_offset,sizeof(mask));
    if(pthread_sigmask(SIG_SETMASK,&mask,NULL))abort();
}
