# Syscall backends

Mine has two shared Linux x86-64 execution backends. Normal source builds probe
SUD in an owned child before running application code. With the backend variable
unset, a usable facility selects SUD; an unavailable facility or incompatible
signal owner selects ptrace. This preserves the Linux 5.3 minimum: the kernel
added SUD in Linux 5.11. Explicitly select SUD for a process with:

```sh
MINE_SYSCALL_BACKEND=sud build/bin/mine run --runtime build/runtime app-or-program
```

An installed build uses the same environment setting. Normal CMake builds and
installs `bin/mine-exec-normalize` beside `bin/mine`; native child creation uses
this static helper to restore the intended signal state before exec. The helper
has no shared-library interpreter or dependencies. Keep both installed binaries.

SUD uses Linux syscall user dispatch. When the guest VA arena is reserved
(the default; `MINE_GUEST_VA_ARENA=0` turns it off), Mine enables
`PR_SYS_DISPATCH_INCLUSIVE_ON` on that one interval. Guest syscalls inside the
interval still raise SIGSYS. Native libc and driver syscalls outside it do
not. That is the removal of the ptrace / per-native-syscall tax on kernels
that implement inclusive dispatch (Linux 6.4+). `MINE_SUD_INCLUSIVE=0` forces
the older exclusive arena, which still SIGSYS-traps native text. ptrace is
only the fallback when SUD itself is unavailable or explicitly requested.
The eight-MiB trusted executable syscall arena remains the relay for guest
Darwin calls and for Mine-owned fast syscalls. SUD does not patch original
application text or depend on LD_PRELOAD. Its running guest has no external
ptrace supervisor. Guest signal 12 is delivered on SIGSTKFLT in inclusive
mode so the dispatch signal stays available; exclusive mode still rewrites
native masks in the SIGSYS handler. An explicitly
requested SUD backend reports an unavailable kernel facility or conflicting
signal state as an error. Explicit selection does not fall back or retry the
application. Set `MINE_SYSCALL_BACKEND=ptrace` to require ptrace.

Mine-owned passthrough Linux calls use the trusted restart/projection entry by
default: identity, discovery-stat, descriptor control, epoll wait without a
mask, openat/fcntl/ioctl, mmap family, and socket metadata. The 8–16MiB
trusted arena is unchanged. `MINE_NATIVE_BRIDGE_FAST=0` provides an explicit
comparison mode. Signal/mask/sigreturn and any wait that carries a temporary
mask (ppoll/pselect/epoll_pwait/sigsuspend) keep the classified path in
exclusive mode. Ordinary execution also skips the shared atomic diagnostic
counters; `MINE_SUD_METRICS=1` or explicit profiling enables exact counting.
In inclusive mode Mine's own bridge code executes outside the guest VA arena,
so its syscalls run directly without a gate hop or SIGSYS.

The focused 200,000-call comparison retained signal interruption/restart and
descriptor semantics while reducing Native SIGSYS from 200,000 to zero for
these owned calls. This is a boundary measurement, not an application speedup
percentage. The complete original-VLC sample run in
`work/goal-gpu-audio-20261111/VLC-NVIDIA-AV-3/result.json` used default fast
selection, actual TracerPid zero and no attribution profiler, but still recorded
379,491 Native traps. Remaining Native execution overhead is not eliminated.

The local VLC launchers select the normal SUD/FS/GPU installation and default to
SUD. Set `MINE_SYSCALL_BACKEND=ptrace` to override them. Their selected installed
release predates the automatic generic selection now in the source build.
Both backends passed the installed
GUI/sound/media gates and a new, explicit main-window bounds gate. An ordinary
Qt tray fixture had taken focus and exposed a pre-existing inactive-window
positioning gap in both backends. The faithful layer-shell panel does not take
keyboard focus; its two actual 2x VLC runs pass all22 bounds observations.
Global inactive/background NSWindow positioning remains incomplete. Current
selection is recorded in `work/shared-foundation-modern-integration-private/CHECKPOINT.json`;
the earlier immutable candidate checkpoint retains its historical withheld gate.
The backend contains no application-name tests.

For a diagnostic summary, set `MINE_SUD_METRICS=1`. The JSON written to stderr
reports guest calls, Native traps/relays, external SIGSYS, thread setup count and
the arena's size. This is production counting, without the private NR/IP
attribution observer. In inclusive mode ordinary Native syscalls execute
directly; only guest calls inside the VA arena enter SIGSYS and the trusted
relay. Removing ptrace therefore also removes the per-native-call trap tax on
kernels that implement inclusive dispatch. Trap counts are not CPU-time,
frame-rate or input-latency percentages.

`MINE_NATIVE_TRAP_PROFILE=1` enables bounded Native syscall-number and instruction
site attribution. It defaults off, uses pre-fork shared storage and lock-free
handler counters, and resolves inherited ELF names only in the supervising
parent after the child exits. Late mappings keep raw addresses for correlation
with owned-child maps; there is no allocator, logging or symbol lookup in the
handler. A genuine original-VLC A/V run is recorded in
`work/native-sigsys-vlc-profile-20261110/PROFILE-REVIEW.json`:455231 Native traps,
matching number/site totals and overflow0. Most instruction sites are libc
wrappers; these sites alone do not identify the higher-level caller. The
workload includes diagnostics, so counts do not establish production CPU or
input latency shares.

Inclusive SUD is the default on Linux 6.4+ with the reserved guest VA arena.
The historical exclusive protocol rewrote Native mask/action/return calls
inside the SIGSYS handler and carried Guest signal 12 on logical SIGSYS; that
projection depended on trapping every Native call. Inclusive mode therefore
stops intercepting Native signal calls entirely: Guest Darwin signal 12 is
delivered on SIGSTKFLT and the SIGSYS handler serves only guest dispatch
traps, with `sud_process_begin` still verifying signal ownership before the
backend starts. `work/native-sud-inclusive-design-private/DESIGN.md` records
the design analysis that preceded this implementation. A Native `rt_sigaction`
or mask operation on SIGSYS itself is now the known accepted incompatibility
rather than an intercepted call.

The raw Darwin syscall subset remains read/write/close/getpid/exit; other raw
calls return ENOSYS. Framework/LibSystem bridges provide the broader implemented
API surface. Unsupported signal/thread boundaries remain explicit limitations.
This backend does not make Mine a security sandbox or a complete Darwin kernel.

Both backends pass the current 36-test CTest suite and 421-case loader matrix.
The normal installed combination also exercises namespace paths, pipe close and
reopen, child ownership, error cleanup, resource-failure recovery and concurrent
stdio. Run the shared regression suite under each backend:

```sh
MINE_SYSCALL_BACKEND=ptrace ctest --test-dir build --output-on-failure
MINE_SYSCALL_BACKEND=sud ctest --test-dir build --output-on-failure
```

Exact selection is recorded in `work/shared-foundation-modern-integration-private/CHECKPOINT.json`.
The combined source successor and its normal-build admission records are in
`work/platform-shared-normal-integration-private`; its installed application
acceptance is pending. Decoded-video zero-copy,
remaining Native overhead, full VLC functionality and original editor GPU paths
are separate unfinished requirements.
