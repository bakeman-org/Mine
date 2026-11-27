/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
int mine_arena_initialize(int(*)(uint64_t),void(*)(void*),void(*)(int),int);
int mine_arena_enter(int already_physical);
int mine_arena_fork_begin(uint64_t *mask);
int mine_arena_fork_attach(int child);
void mine_arena_fork_restore(uint64_t mask);
void mine_arena_leave(void);
void mine_arena_retire(void);
int mine_arena_attached(void);
/* One guest executable interval. Zero-size clears it. Inclusive SUD, when the
 * kernel accepts it, intercepts only that interval so native libc/driver
 * syscalls are not a SIGSYS tax. Exclusive remains the fallback. */
void mine_arena_use_inclusive(uint64_t base, uint64_t size);
int mine_arena_inclusive(void);
long mine_arena_syscall(long,long,long,long,long,long,long);
/* Linux errno convention, for Mine-owned non-cancelling syscall boundaries. */
long mine_native_bridge_syscall(long,long,long,long,long,long,long);
/* Enabled by default; exact call-site gate still checks attached-thread state. */
int mine_native_bridge_fast_enabled(void);
uint64_t mine_arena_address(void);
uint64_t mine_arena_size(void);
/* Optional, pre-fork shared storage. Never allocated or resolved in SIGSYS. */
enum { MINE_NATIVE_PROFILE_SLOTS=8192, MINE_NATIVE_PROFILE_NUMBERS=1024 };
struct MineNativeProfileRow { uint64_t number,continuation,kernel_address,count,stack_word;int64_t stack_read_result; };
struct MineNativeProfileSummary { uint64_t total,overflow,other_numbers,stack_reads,stack_read_failures; };
size_t mine_native_profile_size(void);
void mine_native_profile_initialize(void *zeroed_shared_storage);
/* Normal-context opt-in only. A stack word is a candidate, never an unwind. */
void mine_native_profile_set_return(int enabled);
struct MineNativeProfileSummary mine_native_profile_summary(void);
uint64_t mine_native_profile_number(unsigned index);
int mine_native_profile_row(unsigned index,struct MineNativeProfileRow *row);
#ifdef __cplusplus
}
#endif
