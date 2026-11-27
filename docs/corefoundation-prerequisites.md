# CoreFoundation system prerequisites

This checkpoint extends libSystem and the SDK for the ongoing official
CoreFoundation source port. It does not install a CoreFoundation framework.

## Implemented interfaces

- `bsearch`, `strlcat`, 64-bit `flsl`, `strncasecmp` and `strncasecmp_l`.
  The search calls the guest comparator directly. Bounded concatenation reports
  the attempted length and never searches beyond the destination capacity.
- `fprintf_l` and `vfprintf_l` reuse Mine's Darwin FILE ownership and varargs
  conversion with an explicit locale. They do not change the caller's selected
  locale.
- `getpwuid`, `getpwnam` and their reentrant variants query the host's real NSS
  service and convert to the 72-byte x86_64 Darwin `passwd` layout. Reentrant
  results point into the caller's buffer; ordinary calls borrow per-thread
  storage. Native Linux `passwd` objects never cross the ABI boundary. Linux
  has no corresponding login-class or password-change/expiration fields:
  Mine reports an empty class and zero times, rather than inferring those fields
  from a different account database. Reentrant errors are returned as Darwin
  error numbers without changing guest `errno`.
- `gethostname` and `chown` use actual host services and translated errors.
- `mach_absolute_time`, `mach_continuous_time` and `mach_timebase_info` expose
  the existing raw uptime/continuous clock services in nanosecond ticks.
  `mach_wait_until` waits until the absolute deadline, rechecks after sleeping,
  and returns `KERN_ABORTED` when interrupted by a signal. Suspend/resume
  calibration remains subject to the clock limits in `process-runtime.md`.
- `getsectbynamefromheader_64` returns a section descriptor from the supplied
  readable Mach-O header, preserving its file VM addresses. This differs from
  `getsectiondata`, which returns the slid data address. Command and section
  counts are bounded by the header's advertised command storage.

The passwd ABI was checked against Apple's official
[Libinfo header](https://github.com/apple-oss-distributions/Libinfo/blob/39b70c515baee5b609e7e91693edbd934b6845a1/lookup.subproj/pwd.h).
The declarations and translation implementation are original Mine code.

## C exception cleanup

LLVM 20.1.8's unmodified `gcc_personality_v0.c` and `int_util.c` are compiled
into libSystem after libunwind is built. The new source component and recipe
share the existing locked LLVM archive, commit and license. Installation
includes the recipe and complete builtin-source directory with its notices.

`c_cleanup_fixture.c` is a real C translation unit with cleanup attributes;
the C++ executable throws through it across a dylib boundary. The probes check
normal-return and exceptional LIFO cleanup and concurrent calls. The C++ caller
uses compact or deliberately forced DWARF frames; the C frame uses DWARF in
both cases, as required by LLVM's Darwin personality policy in
`llvm/lib/MC/MCAsmBackend.cpp`. Each variant inspects both frame encodings with
libunwind, so a repeated test name cannot stand in for a distinct encoding.
This adds no support for unwinding through host ELF callbacks.

## Verification

The authored `cf_system_support` and `accounts_runtime` Mach-O probes exercise
bounded writes, comparator results, locale-specific stream output, malformed
section command bounds, real clock waits and signal interruption, account
buffer ownership, errors and simultaneous borrowed results. Hostname is
compared with the kernel value; ownership changes apply only to a newly created
temporary file. No system accounts or existing file ownership are modified.

The clean namespace gives NSS deterministic read-only `/etc/passwd` and
`/etc/nsswitch.conf` test fixtures for the current uid/gid. Their contents and
hashes are recorded as host-service test inputs; they are not installed in the
runtime. The installed SDK rebuilds and executes all four new probe variants.
These are authored behavioral checks, not native-macOS parity results.
