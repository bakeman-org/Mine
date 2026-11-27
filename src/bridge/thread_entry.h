/* SPDX-License-Identifier: MIT */
#ifndef MINE_THREAD_ENTRY_H
#define MINE_THREAD_ENTRY_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
/* A C-only nonlocal exit boundary: Darwin pthread_exit runs explicit cleanup
 * records rather than Linux's forced C++ unwind through Mach-O stack frames. */
int mine_invoke_thread(void *(*function)(void *), void *argument, void **result);
/* The table and the nonlocal-exit record both stay live until the last guest
 * thread and the process finalizers have finished. */
void mine_invoke_unixthread(uintptr_t pc, size_t word_count, void (*setup)(uintptr_t *, void *),
                            void *context, void (*on_exit)(void *));
__attribute__((noreturn)) void mine_leave_thread(void *result);
#ifdef __cplusplus
}
#endif
#endif
