# Diagnostic and backtrace interfaces

Mine provides `backtrace`, `backtrace_symbols`, `backtrace_symbols_fd`,
`abort_with_reason`, `_simple_asl_log`, and an SDK crash-annotation archive.
These are prerequisites for the objc4 port; they do not implement an Apple
CrashReporter service or complete signal handling.

## Guest stack frames

`backtrace` walks the current thread with the source-built LLVM libunwind,
starting with its caller and stopping at the requested capacity or the guest
unwind boundary. It uses the loaded Mach-O compact/DWARF unwind data. It does
not synthesize frames from symbol names or attempt to unwind host ELF frames.
`dladdr` now also examines section-defined local symbols, so unstripped static
functions can be named. Stripped images retain image/export-level information.

`backtrace_symbols` returns one allocation containing both the pointer array
and its strings; callers release it with one `free`. Unknown addresses retain
their numeric address. Negative counts return EINVAL. `backtrace_symbols_fd`
formats each frame into a bounded stack buffer, appends a newline, and handles
partial writes and EINTR. This path has no explicit guest allocation, but the
loader, formatter and unwinder can use locks; async-signal safety is not claimed.
The caller-first and allocation contracts were checked against Apple's public
[Libc implementation](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/gen/backtrace.c).

## Image-local crash annotations

`CrashReporterClient.h` declares the 64-byte version-5 annotation layout and
inline message accessors. The hidden `gCRAnnotations` record belongs to each
image, in `__DATA,__crash_info`. Message pointers are borrowed: callers must keep
the pointed-to storage alive. Accessors use atomic pointer loads/stores.
This layout was checked against the official
[Swift runtime header](https://github.com/swiftlang/swift/blob/swift-6.1.2-RELEASE/include/swift/Runtime/Debug.h).

Mine's MIT-licensed `src/support/crash_annotations.c` defines the record.
The source-built `llvm-ar` produces `libCrashReporterClient.a`; installation
places it in `share/mine/sdk/lib`. Code using the inline accessors links this
archive once per executable/dylib. The symbol is hidden from dynamic lookup,
and each dylib keeps its own message. The existing, unmodified LLVM libc++ and
libc++abi sources use this SDK header and archive for their abort messages.
No replacement CRSet/CRGet function exports are added to libSystem.

Explicit guest `abort()` and `abort_with_reason()` collect loaded version-4/5
records, then terminate with SIGABRT. Diagnostics on stderr are JSON lines:

- `abort_reason`: namespace, 64-bit code, flags and supplied message.
- `crash_annotation`: image path, version, message/message2 and abort cause.
- `crash_annotations_unavailable`: the loader is busy on another thread.

Each message is limited to 4096 bytes, with `*_truncated` and `*_unreadable`
fields. Host `process_vm_readv` reads the records and messages without
dereferencing a damaged guest pointer. Fatal collection does not wait for
another thread's loader lock. Normal exit finalizers are not called.
`OS_REASON_FLAG_NO_CRASH_REPORT` suppresses annotation collection and disables
the process's core-file soft limit; the reason and final supervisor diagnostic
remain visible. The numeric reason constants were checked against
[XNU's public header](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/bsd/sys/reason.h).
Mine records the remaining flags without implementing Darwin crash services.

The collector currently runs on these explicit abort paths. Arbitrary fatal
signals and direct termination syscalls do not collect these annotations.
Signature/backtrace/thread/dialog annotation fields, native crash-report
delivery, and comparison with a macOS oracle remain unimplemented/unverified.

## Logging

`_simple_asl_log` sends a Linux Unix-domain syslog datagram to `/dev/log`.
It preserves the guest errno and includes severity, program/PID, the facility
as a text field, and the literal message. It does not interpret `%` in a message
as formatting. `ASL_DISABLE=1` suppresses the call; `MINE_SYSLOG_SOCKET` selects
another socket for a controlled receiver. Each call closes its nonblocking
socket. Missing/full receivers can drop a message, as expected for this void,
best-effort interface; a completed call is not proof of delivery. This is a
Linux transport adapter, not Apple's ASL wire protocol or unified logging.
The interface was checked against the public
[libplatform implementation](https://github.com/apple-oss-distributions/libplatform/blob/main/src/simple/asl.c).

## Toolchain correction

The new libSystem-to-libunwind import exposed a real LLD 20.1.8 ordinal issue.
Its Mach-O writer emits both LC_LOAD_DYLIB and LC_REEXPORT_DYLIB for a reexport,
but originally advanced the dependency ordinal only once. Consequently
`_unw_get_reg` bound to the duplicate Host dependency instead of libunwind.
Mine's loader counts dependency commands as Darwin does; it was not changed
to accept the incorrect ordinal.

`third_party/patches/llvm-reexport-ordinals.patch` advances the ordinal for the
extra command. It changes only the build tool, not LLVM runtime sources.
The lock records patch and before/after source hashes. `fetch_sources.py llvm`
verifies/applies the patch and records the built tool hashes; isolated
verification checks that provenance alongside the exact pinned version.
The backtrace probes exercise imports after multiple reexports and would fail
with the original linker. Relevant source:
[LLD writer](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/lld/MachO/Writer.cpp),
[Darwin dependency enumeration](https://github.com/apple-oss-distributions/dyld/blob/dyld-852.2/src/ImageLoaderMachO.cpp).

## Verification

`MINE_TRACE_FAULTS=1` additionally emits a supervisor `guest_fault` record when
the ptrace fallback observes SIGSEGV, SIGBUS or SIGILL. Registers come from
`/proc/<tid>/syscall` (IP/SP, TracerPid=0 safe) and, only on the ptrace
fallback, `PTRACE_GETREGS` for RBP. Stack words use `process_vm_readv`, not
`PTRACE_PEEKDATA`. The record includes RIP/RSP/RBP, a best-effort
frame-pointer chain and executable-range candidates from up to 1,024 stack words.
Candidates are not an unwound backtrace and may include non-return addresses.
`MINE_TRACE_IMAGES=1` logs each mapped guest image's path, start, size and slide
for symbolization. Both diagnostics are opt-in and preserve normal signal
delivery; they do not catch or turn an application crash into success.

`MINE_TRACE_KVO=1` logs observation additions, removals, candidate registrations
and detachments (object addresses, key paths and contexts). It is disabled by
default. This diagnosed VLC's dealloc-time removal after its observer weak
reference had become nil; it does not suppress invalid-removal exceptions.

The diagnostics checkpoint had 134 checks. Its probes exercise compact and forced-DWARF
frames with frame pointers omitted, static symbol names, cross-dylib/worker
stacks, one-allocation strings, FD output and invalid counts/addresses.
Diagnostics probes check independent hidden records, borrowed pointers, actual
Unix-datagram receipt, disabled/unavailable logging, 64-bit reason values from a
worker, skipped finalizers, malformed/truncated messages and no-report flags.
An unmodified libc++abi termination path supplies its own real annotation.
The clean offline build and installation evidence is recorded in
`artifacts/isolated-diagnostics/`, including a compile/link/run using only the
installed annotation archive and SDK headers.

All 31 objc4 staging units were recompiled with these production declarations.
That checkpoint left one unresolved import, `dispatch_queue_get_label`, now
resolved by the source-built runtime in `dispatch.md` (143 checks). The former
CRSet/CRGet imports were incorrect staging declarations; upstream macOS callers
use inline access to their own annotation record. No production objc4 dylib is
installed yet, and no Apple-ABI object/message/ARC/weak behavior is claimed.
