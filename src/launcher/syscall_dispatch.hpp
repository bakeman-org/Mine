// SPDX-License-Identifier: MIT
#pragma once
#include <cstdint>
#include <cstddef>
#include <atomic>
namespace mine {
// Default to SUD (TracerPid=0) when the kernel allows it. ptrace is only the
// fallback for an unsupported host or MINE_SYSCALL_BACKEND=ptrace. When the
// guest VA arena is reserved, inclusive SUD intercepts that interval only;
// native libc/driver syscalls are not SIGSYS. MINE_SUD_INCLUSIVE=0 forces
// exclusive. MINE_GUEST_VA_ARENA=0 keeps scattered maps and exclusive SUD.
struct SudMetrics { std::atomic<uint64_t> guest_calls{0}, native_calls{0}, native_relayed{0}, external_signals{0}, thread_setups{0}, libc_start{0}, libc_bytes{0}, native_bridge_direct_attempts{0}; };
void sud_set_metrics(SudMetrics *, size_t protected_size=sizeof(SudMetrics));
bool sud_original_stkflt_blocked();
bool sud_enabled();
/* True after a thread has enabled PR_SYS_DISPATCH_INCLUSIVE_ON. */
bool sud_inclusive();
void sud_select(bool);
/* parent_start is the supervisor's own /proc/<pid>/stat start tick, read once
 * before fork. 0 makes the identity builder fail instead of guessing. */
int sud_supervisor_identity(int child, uint64_t parent_start);
void sud_process_begin();
void sud_thread_enter();
void sud_thread_leave();
void sud_thread_retire();
void sud_report();
bool sud_guest_pc(uint64_t);
}
