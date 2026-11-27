# CRT, environment and process services

Mine's libSystem now supplies the CRT slots used by dynamically linked Darwin
programs: `NXArgc`, `NXArgv`, `environ`, `__progname` and the corresponding
`_NSGetArgc`, `_NSGetArgv`, `_NSGetEnviron`, `_NSGetProgname` accessors.
The idempotent `mine_libsystem_init` core hook obtains the launch arguments/
environment from the loader and initializes stdio/rune state before objc4
bootstrap. Its ordinary constructor is a fallback for profiles without objc4;
it does not initialize the state twice. The program name
initially points to the basename within `argv[0]`; `getprogname` observes the
same writable slot. This does not implement kernel process-name mutation.

## Environment

The guest `environ` slot is authoritative. `getenv`, `setenv`, `unsetenv`,
`putenv`, and the locale/catalog bridges all observe it. Mutations use the
host's C environment allocation under a Mine mutex, passing only ABI-identical
character pointers and synchronizing the result back to the guest slot.
Returned environment strings are borrowed, not caller-owned allocations.
Replacing the array through `_NSGetEnviron` is supported with externally
synchronized access. Concurrent writes directly to the exported pointer/array
or to a `putenv` string are not made safe by the API lock.

Darwin-specific validation is applied before host calls. A `putenv` input
without `=` is rejected with `EINVAL`; `setenv` copies its value, while UNIX03
`putenv` keeps the supplied buffer. No-overwrite updates leave existing values
intact, and `unsetenv` removes duplicate entries. As in the referenced Darwin
finder, `getenv` stops its lookup name at the first `=`. Null environment arrays
are readable and can be populated again. Separate environment-state SPIs and
the pre-UNIX03 copying form of `putenv` remain unimplemented.

## Identity, I/O and clocks

`getpid`, `getppid`, `getuid`, `geteuid`, `getgid` and `getegid` return the actual
supervised Linux process identities. `issetugid` retains Linux's secure-exec
auxiliary-vector bit and any observed real/effective identity mismatch.
Credential-changing Darwin calls and their full historical taint rules are
not implemented; no privileged-launch acceptance is claimed.

`pread` translates errors to Darwin errno, uses a signed 64-bit file offset and
leaves the open file's position unchanged. The probe checks EOF, bad descriptor,
negative offset and a sparse-file read beyond 4 GiB. General signal interruption
and blocked-I/O cancellation remain outside current coverage.

`clock_gettime_nsec_np` returns nanoseconds from the same clocks as
`clock_gettime`, returning zero and setting errno on failure. Process and current
thread CPU clocks now use the corresponding Linux clocks. The existing raw
continuous clock retains the documented suspend-offset approximation; native
macOS suspend/resume parity remains unverified. Approximate-clock identifiers
are still unsupported.

`_Exit` uses immediate process termination. It runs no registered finalizers
and does not flush buffered guest streams. Normal `exit` behavior is unchanged.

## Thread metadata and libc helpers

Each guest thread has separate 64-byte name storage. `pthread_setname_np`
accepts at most 63 bytes and clears the name for null/empty input. Oversize input
returns the referenced XNU syscall's `-1`/`ENAMETOOLONG` result without changing
the stored name. The Linux kernel-visible thread name is also set, subject to
Linux's 15-byte limit. `pthread_getname_np` reads the complete Darwin name,
truncates to the caller's buffer with a terminator, and succeeds for small or
zero-size buffers. Unknown/reaped handles return `ESRCH`. New guest threads
start with an empty Darwin name independently of Linux name inheritance.

`pthread_is_threaded_np` becomes true after a successful guest thread creation
and stays true after every worker has exited. A rejected creation does not set
it. This reports whether the process has had another guest thread, rather than
the current live-thread count.

`bcopy` handles overlapping ranges with its source-first argument order;
`strlcpy` returns the full source length and terminates nonempty destination
buffers; `fls` uses the 32-bit Darwin `int` width. `reallocf` preserves contents
on success and frees the original allocation on nonzero-size failure, including
custom-zone callbacks, while preserving the allocation error. The existing
Darwin zero-size reallocation behavior remains in effect.

## Evidence and remaining objc4 work

`process_fixture.c` and `process_runtime.c` verify constructor ordering, shared
CRT slots across dylibs, direct environment replacement, locale visibility,
concurrent API mutation, host identity, file/clock behavior and allocation
lifetime. A separate invocation verifies `_Exit` skips finalizers and flushing.
`thread_names.c` checks long names, truncation, clearing, live cross-thread
queries, kernel-visible naming and persistent threaded state. The allocation
probe also forces a custom-zone reallocation failure whose free callback changes
errno. All 122 checks and the installed C++/Blocks SDK probes pass in the clean
offline build at `artifacts/isolated-process/`.

All 31 staged objc4 source units compiled using these production declarations.
At this checkpoint the actual link failed on eight imports: `abort_with_reason`,
`_simple_asl_log`, `CRSetCrashLogMessage`, `CRGetCrashLogMessage`, `backtrace`,
`backtrace_symbols`, `backtrace_symbols_fd`, and `dispatch_queue_get_label`.
The subsequent diagnostics implementation and image-local annotation archive
left only `dispatch_queue_get_label` at the 134-check diagnostics checkpoint.
The source-built dispatch runtime now satisfies that final import; all 31 units
compile and link, with the 143-check system baseline described in `dispatch.md`.
No stub exports were added to bypass missing behavior.
The later source-built objc4 integration now passes object/message/ARC/weak
and exception probes; see `objc4-port.md`. Real NSBlock ownership and
Block-to-IMP probes also pass; see `blocks-runtime.md`. Complete native parity
and VLC GUI execution remain unverified.

Primary ABI/behavior references, consulted without copying their source:

- [Darwin CRT declarations](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/include/crt_externs.h)
  and [program-name accessor](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/gen/FreeBSD/getprogname.c).
- [Environment lookup](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/stdlib/FreeBSD/getenv.c),
  [mutation](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/stdlib/FreeBSD/setenv.c),
  and [UNIX03 putenv](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/stdlib/FreeBSD/putenv.c).
- [libpthread name/threaded-state interfaces](https://github.com/apple-oss-distributions/libpthread/blob/42d026df5b07825070f60134b980a1ec2552dfee/src/pthread.c)
  and [XNU thread-name validation](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/bsd/kern/proc_info.c).
- [Nanosecond clock behavior](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/gen/clock_gettime.c)
  and [reallocf failure semantics](https://github.com/apple-oss-distributions/Libc/blob/Libc-1439.141.1/stdlib/FreeBSD/reallocf.c).
