# Source-built Objective-C runtime

Mine builds and installs `/usr/lib/libobjc.A.dylib` from 31 Apple objc4
translation units plus Mine's NSBlock implementation. Authored Mach-O probes execute its real class registration,
message dispatch, object ownership and exception implementation. This is an
experimental x86_64 port, not complete macOS/Foundation compatibility.
No native Mac oracle comparison has been performed.

## Source and recipe

- Official [objc4-818.2](https://github.com/apple-oss-distributions/objc4/tree/62b60ba0e56440e265ca576cc9f197e9af54c1bd),
  commit `62b60ba0e56440e265ca576cc9f197e9af54c1bd`.
- Archive SHA-256: `82db90f0455c6ef4be0ce1efda548594eeee4ca7026b29ac9398a3d070981555`.
- APSL 2.0: `third_party/licenses/Apple-ObjC.txt`; upstream per-file notices remain.
- `third_party/recipes/objc4.json` records sources, public headers, compiler
  options and output. `sources.lock.json` records the platform patch and each
  modified file's original/patched hashes. Patches apply to a build copy.
- The unchanged `objc-shared-cache.h` is a private build dependency from official
  dyld-852.2, commit `3f24a36068a96722cf3acbd5087983ce658e9d70`, archive SHA-256
  `bc4747d3a35a7ea94f463e3fc351eac64f17463527650719d668a18817ca8e26`.
  Its separate recipe and APSL license are recorded. No dyld binary or shared
  cache is supplied.

`tools/fetch_sources.py objc4` verifies and extracts those archives. The normal
CMake build compiles against Mine's SDK and pinned LLVM libc++ headers, then
links against the source-built guest libraries without unresolved imports.
Installation includes the runtime, selected upstream public headers, runtime
source build copy, patches, recipes and licenses. No staging `work/` directory,
mac-on-wayland files or extracted proprietary libraries are inputs.

## Platform adaptations

The six-file upstream patch removes unavailable Apple feature/Cambria includes,
uses native Mach thread sampling instead of task restartable ranges, disables
preoptimized-cache assumptions, adds a standard C++ utility include and matches
the private upstream `__cxa_atexit` declaration to its three-argument ABI.
Upstream intentionally suppresses its own static destructors; application
`__cxa_atexit` continues to use libSystem. No class-data validation is disabled.

The recipe retains upstream's C++14/manual-reference-counting profile and its
exceptions-enabled source selection. `-fno-delete-null-pointer-checks` is needed
with Clang 20: this release calls C++ helpers on nullable ObjC pointers, including
`objc_release(nil)`. Removing those checks caused an actual ARC property-store
crash. The ARC probe covers that path. Mine's allocator now reserves and reports
16-byte-rounded guest capacities so a 32-byte `class_rw_t` allocation satisfies
upstream's exact `malloc_size` validation; see `allocation.md`.

Mine's private build headers supply GS-backed direct TSD access, x86_64 types,
DTrace-disabled instrumentation and declarations for unused platform branches.
Those declarations do not add unimplemented APIs to the installed SDK. Atomic
helpers are compiler atomics. The public SDK keeps Darwin target selection and
API attributes; compiler pointer-authentication helpers retain ordinary x86_64
pointer behavior. This does not implement ARM64 pointer authentication.

`tools/prepare_objc.py` follows upstream `markgc.cpp`: runtime initializer and
terminator sections become `__objc_init_func`/`__objc_term_func`, and offset
initializers become `__objc_init_offs`, with regular section types. This runs
only on the new dylib. The manifest records each change. The loader initializes
libSystem before calling `_objc_init`; objc4 then runs its own statics and
registers image notifications. Real `+load` executes before ordinary image
constructors. See `dyld-objc.md`.

## Behavioral checks and remaining scope

The initial five probes augment the existing loader/system tests:

- `objc_runtime.m`: classes/metaclasses, selectors, protocols, ivars, early
  category load, initialization, superclass dispatch, integer/FP/long-double/
  structure-return ABI, cache invalidation after method exchange, method
  resolution and normal/stret forwarding, associations, dynamic class creation
  and disposal, and a dynamically loaded class/protocol/category. The plugin's
  constructor verifies its `+load` methods already ran. `dlclose` retains mapped
  images under Mine's documented pinning policy.
- `objc_arc.m`: strong properties, generated `.cxx_destruct`, weak clearing,
  growth to 96 weak references, autorelease pools and exception object lifetime.
- `objc_threads.m`: four threads, `+initialize` once, recursive `@synchronized`,
  exception unlock, autorelease and TSD cleanup across 320 objects.
- `objc_exceptions.mm` plus its fixture: cross-dylib typed catches/rethrows,
  `@finally`, C++ destructors, C++ exceptions through ObjC cleanup, and a throwing
  `+initialize`. Separate compact and DWARF runs inspect the actual frame format.

Five additional probes now exercise Mine's NSBlock classes registered in the
upstream concrete storage, real object capture callbacks, MRC/ARC ownership,
weak references, byref/nested captures, concurrent last-owner destruction,
dispatch callbacks and late loading of libobjc. The actual Block-to-IMP API is
tested with 2,400 simultaneous normal/stret trampolines and released-slot reuse.
See `blocks-runtime.md` for implementation and ownership limits.

The suite contains 159 checks. `tools/verify_isolated.py --output
artifacts/isolated-dispatch-objc` rebuilds offline with sibling projects absent,
runs the suite, installs, and compiles/links/runs ARC/weak/exception,
ARC-capture, Block-to-IMP and ARC/MRC dispatch-object probes using only the installed SDK/runtime in
addition to the existing installation probes. Its evidence includes source,
patch, tool and installed-file hashes. The 148-check initial runtime checkpoint
remains in `artifacts/isolated-objc/`.

Dispatch now uses real OS_dispatch classes and runtime work-item pools; see
`dispatch.md`. Foundation APIs,
NSInvocation-based forwarding (the separate Foundation fast-forward path is
documented in [Cocoa frameworks](cocoa-frameworks.md)), modern Swift interoperation and comprehensive
ABI/native-Apple comparison remain future work. This runtime alone does not
start VLC; the current application load still lacks CoreFoundation. M2 as a
whole and M3–M8 remain incomplete.
