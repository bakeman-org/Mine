# Guest C++ runtime

Mine builds unmodified LLVM 20.1.8 libc++abi as the application-side Mach-O
`/usr/lib/libc++abi.dylib`, with the official exception, personality, guard,
demangler, RTTI and allocation implementations. It links Mine's libSystem and
the source-built LLVM libunwind reexport. No host libstdc++ exception object or
ELF unwind registration is used for guest code.

It also builds the stable `libc++.1.dylib` from all 53 upstream Apple translation
units selected with threads, filesystem, localization, Unicode, wide characters
and random_device enabled. New/delete come from libc++abi, which libc++
reexports; compiler-rt supplies the required 128-bit integer division,
remainder and overflow multiplication helpers. LLVM libc common utilities are
an internal header dependency for floating-point charconv. Every component
shares the immutable LLVM release, with its own recipe and source manifest.

The source set and C++23 language mode follow upstream's Apple build. Exceptions,
RTTI, threads and new/delete definitions are enabled. The source components
are pinned with archive SHA-256, commit, license, recipe and dependencies.
The build manifest records source/header hashes, exact compiler invocations,
generated headers and output hashes. The recipes do not permit unresolved
imports or fall back to a private macOS SDK.

The libc++ header configuration uses ABI version 1, namespace `std::__1`, the
Darwin target's Itanium ABI, pthread support and upstream's default assertion
handler. OS availability annotations are disabled for Mine's independent
distribution, rather than claiming that the host is an Apple OS release. No
unstable ABI extensions or no-exception configuration are selected. Dynamic
cast uses upstream's strict default; Apple's optional hidden-RTTI forgiving
fallback is not enabled.

## Verified behavior

- Cross-dylib throw/catch in both directions, rethrow, stack destruction order,
  and simultaneous repeated exceptions on four guest threads.
- Actual compact and DWARF encoding of the exception-carrying probe frame,
  checked by the source-built unwind cursor before throwing.
- Shared RTTI identity across dylibs, virtual/multiple inheritance cross-casts,
  failed casts, `bad_cast`, `bad_typeid`, and pointer exception adjustment.
- Primary-exception retain/rethrow/release across threads, final exception
  destructor timing, and nested exceptions with an active outer unwind.
- C++ static local initialization across eight threads, retry after a throwing
  constructor, one successful instance and its process-exit destruction.
- Aligned new/delete, throwing and nothrow allocation failure, new handlers,
  demangling success/failure, and terminate handlers for noexcept and uncaught
  exceptions.
- Required C support: posix_memalign error/errno behavior, aligned allocation,
  byte search and classification, integer division, nanosleep, yield, thread
  port identity and RTLD_NOLOAD reference handling.
- libc++ strings/containers, standard exception classes, PMR allocation,
  round-trip floating-point charconv including subnormal values, format, regex,
  locale facets, narrow/wide string streams, random_device and clocks.
- Real fstream and Unicode wfstream I/O, filesystem directory traversal, hard
  and symbolic links, copy/rename/resize, file timestamps and error propagation.
- std::thread, once, barrier, atomic wait/notify, condition timeouts, shared_mutex,
  async/future results and exceptions, promise completion at thread exit,
  jthread stop tokens, sleep and hardware_concurrency.
- std::messages<char/wchar_t> reading independently generated Darwin catalogs.

Mine's C support translates Darwin FILE (152 bytes), stat (144 bytes), dirent,
DIR, lconv, tm and 128-byte multibyte state explicitly. Host glibc objects are
kept private. Filesystem device IDs preserve identity within a process; they
are Mine IDs rather than raw Linux device numbers. `fcopyfile` currently
implements COPYFILE_DATA, preserving source/destination offsets as specified.
Other copyfile flag combinations fail with ENOTSUP.

Locale objects support global and per-thread selection, category copies,
Darwin C byte semantics and strict UTF-8 conversion including incremental state.
Locale names other than C depend on installed host locale data. Numeric,
collation and calendar behavior outside the tested C/C.UTF-8 cases is not
claimed to match Apple's locale database. Stdio buffering, positioning,
recursive locks, wide orientation and exit flushing are tested; the entire C
stdio and libc API surface is not implemented.

Darwin raw clock ID 4 combines Linux MONOTONIC_RAW with an estimated suspend
offset from BOOTTIME minus MONOTONIC; successive readings are clamped to stay
monotonic. Actual suspend/resume and native-Mac calibration remain untested.
Clock ID 8 uses Linux MONOTONIC_RAW directly.

## Boundaries

The installed upstream headers expose declarations beyond the tested runtime.
Declaring a function does not supply it: unsupported symbols still fail at
link/load time. Experimental libc++ libraries, including the time zone database,
are not built. LLD 20.1.8 ignores Apple's `force_symbols_weak_list` and
`force_symbols_not_weak_list`; Mine omits these ignored flags and retains
compiler-emitted symbol strength. Exact Apple export-strength parity remains
unverified. This does not disable exceptions or localization.

Exceptions currently unwind guest Mach-O frames only. Unwinding through a host
callback, loader constructor callback or host lock/RAII frame is unsupported.
Thread-local dynamic initialization and `_tlv_atexit` remain unimplemented.
`pthread_once` retry after explicit pthread_exit is tested separately; retry
after a C++ exception through that C wrapper is not claimed. Asynchronous and
blocked-I/O cancellation are not implemented, including nanosleep cancellation.

The probes are independently authored and built as Darwin Mach-O. No native
macOS oracle result is available yet, so these results do not establish complete
Apple binary compatibility or an original application's successful startup.

## Sources

- [LLVM libc++abi source and build definition](https://github.com/llvm/llvm-project/tree/llvmorg-20.1.8/libcxxabi).
- [LLVM libc++ configuration](https://github.com/llvm/llvm-project/blob/llvmorg-20.1.8/libcxx/include/__config_site.in).
- [Apple Darwin errno values](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/errno.h),
  [x86 type layouts](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/i386/_types.h),
  [time layouts](https://github.com/apple-oss-distributions/Libc/blob/main/include/_time.h),
  [FP classification values](https://github.com/apple-oss-distributions/Libm/blob/main/Source/Intel/math.h),
  and [dlopen flags](https://github.com/apple-oss-distributions/dyld/blob/main/include/dlfcn.h)
  were consulted for ABI facts. The separately pinned open-source Apple error
  table is compiled without modification; see `THIRD_PARTY_NOTICES.md`.
