# Dispatch and the Linux event bridge

Mine builds `libdispatch.dylib` as x86_64 Darwin Mach-O from the official Swift
`swift-6.1.2-RELEASE` source, commit
`886ca22f659c53dae66a40ee8266c7aae9bb97cd`. The archive SHA-256 is
`26e8f6d661415502c10f909835961cac4edf56a0ab9512a9988489fe98601385`.
The component, 30-file platform patch, before/after file hashes, 25 translation
units, configuration, class order and exported aliases are locked in `third_party/`. The build
copies the official source before applying patches; it leaves the shared
Blocks source cache unmodified. Only the existing source-built Swift Blocks
runtime owns captured Blocks. `libSystem.B.dylib` reexports dispatch.

## Implemented profile

The scheduler, queue/group state machines, Block operations, data graph and I/O
logic come from upstream. The Mine patch selects upstream pthread workqueues,
epoll and POSIX semaphores while retaining Mach-O and Darwin `$V2` aliases.
It preserves the public concurrent-queue attribute alias, including its export
visibility. App probes compile against normal Darwin dispatch headers, without
backend-selection defines, and link through the libSystem umbrella.

The production profile now uses `HAVE_OBJC=1`, including upstream `object.m`.
Real OS_dispatch queue, group, semaphore, source, data and I/O objects share
their C/Objective-C reference counts. Upstream weak hooks and final destruction
use objc4; associations are removed and weak references are cleared. Work-item
autorelease pools and client-callout exception handling come from upstream.
Both ObjC and C++ exceptions escaping a client callback terminate at that
boundary; this does not support unwinding across arbitrary Linux frames.

The class objects and dispatch extra vtables must remain adjacent. The patched
upstream order file preserves that ABI and places `OS_dispatch_data` in the
dispatch class interval. Mine currently disables NSData bridging and declares
that class as an OS_dispatch_object subclass. This is essential: using
NSObject's independent reference count for this data layout would leak internal
dispatch ownership and its target queue. A private NSString declaration header
only compiles upstream's optional dynamic diagnostic formatting; it supplies no
Foundation implementation and is not installed as a public SDK header.

The build first compiles a separate C-profile dispatch fixture to resolve the
libSystem/dispatch/objc4 link cycle, then links objc4, the real ObjC dispatch
library and the final libSystem umbrella. The fixture is not installed.
Production C programs now load libobjc through dispatch. The loader invokes
Mine's idempotent libSystem core hook before `_objc_init`, so CRT, stdio and
character state exist before runtime bootstrap. Ordinary dependency and `+load`
ordering is preserved; an application `+load` probe executes dispatch work
before its constructor. See `dyld-objc.md`.

The private `mine_dispatch_*` ABI connects typed eventfd, epoll, timerfd,
signalfd, futex, ioctl and fadvise operations to Linux. Its constants and packed
records are private bridge types, not advertised Darwin system-call layouts.
Darwin signal numbers, masks and errors cross explicit conversion boundaries.
The epoll backend's uptime uses a separate private clock identity: Linux
CLOCK_MONOTONIC excludes suspend, while Darwin's public clock with that name
includes it. Timerfd deadlines and the scheduler now read the same clock.
Public `dispatch_time_t` values are opaque; interoperation with externally
constructed Mach absolute-time values and native macOS suspend behavior has
not been verified.

Four-byte process-private POSIX semaphores use atomic counts and Linux futexes.
Waits support immediate acquisition, EINTR, absolute realtime deadlines and
Mine's existing deferred cancellation through bounded waits. Post wakes a real
waiter and supports signal-handler use; overflow uses Darwin's SEM_VALUE_MAX
32767. These unnamed/timed primitives enable the portable upstream backend;
this is not a claim that native Darwin implements those deprecated/extended
interfaces identically. Shared and named semaphores are not implemented.

Signal support covers one-argument handlers, mapped POSIX signal masks,
thread-mask inheritance, sigsuspend, process/thread sends and the supported
sigaction flags. Newly created threads keep guest signals blocked until GS and
thread identity are installed, and block them again before detaching. A
lock-free per-thread send count prevents a native TID from disappearing during
pthread_kill; sends from handlers take no registry mutex. Callers must keep
pthread handles alive. Joined or expired detached handles are invalid.
Fatal-signal reports and exit codes use Darwin numbering (including BUS and
USR1). SIGEMT and SIGINFO have no backend delivery implementation and return
ENOTSUP for action/send/source registration; masks omit these unmapped bits.
SA_SIGINFO and alternate signal stacks return ENOTSUP. Full signal-context,
real-time, process-control and arbitrary handler reentrancy semantics remain
open. Only the exercised async-safe interfaces are claimed here.

Additional dependencies are actual pipe creation, pwrite, dprintf/vdprintf,
strcasecmp, sleep/usleep and getpagesize. Getsockopt currently supports only
the Darwin SOL_SOCKET/SO_ACCEPTCONN query used by dispatch; this does not
provide a complete socket stack. The public kqueue bridge implements Mach
receive and port-set readiness, timers, process exit readiness, and read/write
readiness for pollable descriptors. Its process-exit event does not reap the
process or report the exit status. Other filters and flags return errors.

## Verification

`tests/loader/guest/dispatch.c` checks serial FIFO and current labels; two
simultaneously running tasks; concurrent barriers; group enter/leave/notify and
wait; targets, specifics and asynchronous destruction; parallel once/apply;
Block cancellation; timer/after, pipe-read, custom-data and signal sources;
source cancellation; data slicing/mapping/shared ownership; asynchronous
sparse-file I/O above 4 GiB; and main-queue execution after dispatch_main.
Recursive synchronous dispatch traps through upstream's actual misuse check.
`dispatch_ownership.cpp` checks heap C++ captures, last release, worker TLV and
exceptions caught within a callback. Exceptions escaping through host code
remain outside the supported boundary.

`signals_semaphores.c` checks Darwin layouts/numbers, mask inheritance,
handler-to-other-thread relay, errno preservation, unsupported signal options,
semaphore contention, timeout, overflow, destruction and deferred cancellation.
Separate processes verify default BUS/USR1 termination. Existing key-exhaustion
tests now account for dynamic keys owned by loaded runtime libraries while
still checking unique keys, the ABI range and EAGAIN at exhaustion.

Six further checks cover the ObjC integration:

- `dispatch_objc_arc.m` and its MRC pool helper: early `+load`, queue/group/
  semaphore/data ARC ownership, weak references, finalizers and eight objects
  destroyed by runtime work-item pools without explicit callback pools.
- `dispatch_objc_mrc.m`: shared C/message reference counts, data maps,
  associations, weak clearing, autorelease and immortal global queues.
- `dispatch_objc_source.m`: weak handler references, object captures, data-add
  events, cancellation, associated-object cleanup and finalization.
- Three modes of `dispatch_objc_exceptions.mm`: typed ObjC catch/finally and C++
  catches inside a callback, plus uncaught ObjC/C++ termination before host code.

The suite has 159 checks. The clean offline verification entry point is
`tools/verify_isolated.py --output artifacts/isolated-dispatch-objc`; it also
compiles, links and executes C dispatch modes and ARC/MRC dispatch-object probes
using only the installed SDK/runtime. Evidence includes source/patch/configuration
hashes, commands, runtime binaries and installed source/header/license hashes.
The initial 143-check dispatch and 153-check NSBlock checkpoints remain in
`artifacts/isolated-dispatch/` and `artifacts/isolated-objc-blocks/`.

Three loader-specific late-registration probes use the separately built C
fixture in a temporary runtime namespace, where libobjc is not loaded eagerly.
The thread-lifecycle probe uses fixed slot 255 for its direct GS test rather
than overwriting objc4's reserved slot 40. Ordinary application tests use the
production ObjC dispatch runtime.

The source-built objc4 runtime now resolves `_dispatch_queue_get_label` to this
implementation and passes separate class/message/ARC/weak/exception probes.
See `objc4-port.md` for the locked recipe and initializer-section handling.
Mine's NSBlock classes now support real ObjC captures and weak references.
The earlier explicit-pool capture probe remains a C-API client of the new
runtime; the new checks also exercise runtime-managed work-item pools.

## Limits and references

Foundation/NSData bridging is not implemented. Apple QoS priority donation,
workloop/workqueue kernel SPI, vouchers,
Mach sources, process/vnode sources, memory-pressure sources and the MUNMAP
data destructor are not supported. Main-queue dispatch uses the portable
pthread-exit mechanism; AppKit/CFRunLoop main-thread integration is not present.
Unsupported exports must not be inferred from the presence of declarations in
upstream public headers. No native Mac oracle result, VLC GUI, Metal or SwiftUI
support follows from these tests. mac-on-wayland and proprietary macOS libraries
are reference-only and are absent from all build/runtime/install inputs.

- [Official scheduler and events](https://github.com/swiftlang/swift-corelibs-libdispatch/tree/886ca22f659c53dae66a40ee8266c7aae9bb97cd/src).
- [Official configuration](https://github.com/swiftlang/swift-corelibs-libdispatch/blob/886ca22f659c53dae66a40ee8266c7aae9bb97cd/cmake/config.h.in).
- [Darwin signal ABI reference](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/bsd/sys/signal.h).
- [Darwin semaphore ABI reference](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/bsd/sys/semaphore.h).
- [Mach message header ABI reference](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/osfmk/mach/message.h).

Apple headers above were consulted for ABI facts; their implementations are not
compiled or copied. Generic source notices and the full Swift license accompany
the locked source and installed headers.
