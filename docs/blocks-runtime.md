# Blocks core, Objective-C ownership and x86_64 trampolines

Mine now source-builds `/usr/lib/system/libsystem_blocks.dylib` and reexports it
from libSystem. This is the unmodified Blocks core in Swift libdispatch
`swift-6.1.2-RELEASE`, commit `886ca22f659c53dae66a40ee8266c7aae9bb97cd`.
The archive SHA-256 is
`26e8f6d661415502c10f909835961cac4edf56a0ab9512a9988489fe98601385`.
The source lock, `third_party/recipes/blocks.json`, and complete upstream
Apache-2.0/Swift Runtime Library Exception license define the build inputs.
This Blocks component compiles only `runtime.c` and `data.c`. The separate
source-built dispatch component reuses it; see `dispatch.md`.
The original `Block.h` and `Block_private.h` are installed in the SDK.

## Measured Blocks behavior

Real Clang-generated Mach-O probes exercise stack/global/heap Blocks, capture
by value, nested Blocks, shared `__block` forwarding after the creating frame
returns, copy/retain/release, descriptor signatures, large structure returns,
and allocation failure without altering the source Block. Cross-dylib probes
check a single concrete-class storage namespace, C++ capture construction and
destruction, byref C++ objects, and a C++ exception thrown through a Block and a
C guest frame. The core is built with exception/unwind tables enabled.

RR/RR2 ownership interfaces are compiled with `HAVE_OBJC=1`. A separate probe
installs RR2 callbacks and verifies compiler-generated object copy/dispose
helpers. Six workers concurrently retain/release one Block, with the last
worker releasing the captured object and destroying the Block exactly once.
The callback-owned test object is ordinary C++ data; this measures the callback
contract, not an NSObject implementation or ARC/weak acceptance.

## Objective-C integration

Mine's MIT-licensed `src/blocks/nsblock.mm` is compiled into libobjc alongside
the 31 upstream runtime units. Its `NSBlock +load` uses objc4's
`objc_initializeClassPair` and `objc_registerClassPair` to register
`__NSStackBlock__`, `__NSMallocBlock__` and `__NSGlobalBlock__` directly in the
existing upstream `_NSConcrete*Block` storage. The upstream C source is
unchanged. Existing C Blocks retain their class addresses when libobjc is
loaded later; no second Blocks namespace or libSystem/libobjc dependency cycle
is introduced.

The same `+load` installs RR2 callbacks backed by real `objc_retain`,
`objc_release` and `objc_destructInstance`. Heap Block methods use the upstream
Block reference count. Weak-reference hooks use `_Block_tryRetain` and
`_Block_isDeallocating`; final destruction clears weak references and associated
objects before upstream frees the allocation. Stack/global retain and
autorelease return the same object, without promoting a stack Block. Copying a
stack Block uses `_Block_copy` and its compiler-generated capture helpers.

Five authored probes exercise this integration:

- `objc_blocks_mrc.m`: object capture during application `+load`, concrete-class
  storage identity, stack/global behavior, heap copies, associations and pools.
- `objc_blocks_arc.m`: strong object captures, copy properties, weak Blocks,
  strong/weak byref variables, nested captures and final destruction.
- `objc_blocks_threads.m`: four workers concurrently acquire a weak Block and
  release its last owners; dispatch callbacks retain real ObjC captures and use
  explicit worker autorelease pools. This C-API client also runs with the
  current ObjC dispatch implementation.
- `objc_block_imp.m`: actual Block-to-IMP ownership and messaging, integer/FP
  register and stack arguments, structure returns, 2,400 simultaneous IMPs,
  multiple trampoline page groups and reuse after removing 800 entries.
- `objc_blocks_late.c`: C Blocks created before loading libobjc acquire ObjC
  methods in place and remain usable under the loader's runtime-pinning policy.
  Its temporary test namespace uses a source-built C dispatch fixture because
  production dispatch now loads libobjc eagerly.

These checks use Clang's long descriptor layout. Apple's private small/relative
descriptor formats, garbage collection, Foundation protocol membership such as
`NSCopying`, and complete modern Blocks ABI parity are not implemented or
validated here. No native Mac oracle comparison has been performed.

## Apple trampoline assembly

`/usr/lib/libobjc-trampolines.dylib` uses the unmodified x86_64 assembly from
Apple `objc4-818.2`, commit `62b60ba0e56440e265ca576cc9f197e9af54c1bd`.
The archive SHA-256 is
`82db90f0455c6ef4be0ce1efda548594eeee4ca7026b29ac9398a3d070981555`.
Its lock, recipe and APSL-2.0 license are separate from the Blocks core.
The original assembly and complete license are included in the installation.

Darwin's x86_64 user ABI has a 4 KiB actual page here and a 16 KiB
`PAGE_MAX_SIZE`. The latter controls objc4's template layout: header region,
normal forwarding page, and structure-return forwarding page. Mine supplies
assembler-safe `mach/vm_param.h` constants. A separate Mine assembly section
adds one trailing byte because upstream objc4 requires the final slot to be
strictly before the end of `__TEXT`; LLD otherwise ends the segment exactly at
that slot. No upstream instructions or slot offsets are patched.

The probe loads all six template exports with LOCAL/FIRST visibility, checks
the actual Mach-O layout, and remaps the text into two independently allocated
data-plus-code groups. It invokes the upstream instructions with real copied
Blocks. First/last slots, different captured data per group, integer and
floating-point register/stack arguments, and the hidden large-structure return
pointer are checked. Remapped text retains read/execute maximum permissions,
rejects write permission and is released through Mine's VM service. This is
actual template execution, not the earlier synthetic executable-remap fixture.

The actual objc4 consumer now passes `imp_implementationWithBlock`,
`imp_getBlock` and `imp_removeBlock` lifecycle checks in addition to direct
template execution. Callers stop using an IMP and replace any installed method
before removing its owned trampoline once. Removed addresses can be reused;
repeated removal or concurrent invocation during removal is not a supported
ownership contract.

## Sources and evidence

- [Swift Blocks source](https://github.com/swiftlang/swift-corelibs-libdispatch/tree/886ca22f659c53dae66a40ee8266c7aae9bb97cd/src/BlocksRuntime)
  and [complete license](https://github.com/swiftlang/swift-corelibs-libdispatch/blob/886ca22f659c53dae66a40ee8266c7aae9bb97cd/LICENSE).
- [Apple trampoline assembly](https://github.com/apple-oss-distributions/objc4/blob/62b60ba0e56440e265ca576cc9f197e9af54c1bd/runtime/objc-blocktramps-x86_64.s)
  and [its runtime consumer](https://github.com/apple-oss-distributions/objc4/blob/62b60ba0e56440e265ca576cc9f197e9af54c1bd/runtime/objc-block-trampolines.mm).
- [XNU x86_64 page ABI reference](https://github.com/apple-oss-distributions/xnu/blob/xnu-7195.141.2/osfmk/mach/i386/vm_param.h)
  (consulted for constants, not compiled or copied).

`tests/loader/guest/blocks.c`, `blocks_ownership.cpp`, `blocks_fixture.c` and
`block_trampolines.c` contain the authored probes. `artifacts/isolated-blocks/`
records the earlier clean offline build, all 119 checks, installation and an additional
Blocks compile/link/run using only the installed SDK. `mac-on-wayland`, its
extracted proprietary libraries and Apple libclosure are not build inputs.
The CRT/process baseline is retained in `artifacts/isolated-process/` with 122 checks.
The diagnostics baseline is `artifacts/isolated-diagnostics/` with 134
checks; the dispatch checkpoint has 143 checks in
`artifacts/isolated-dispatch/`, and the initial objc4 checkpoint has 148 checks
in `artifacts/isolated-objc/`. The 153-check NSBlock checkpoint remains in
`artifacts/isolated-objc-blocks/`. The current suite has 159 checks. Its clean offline
verification entry is `tools/verify_isolated.py --output
artifacts/isolated-dispatch-objc`; this also compiles and runs ARC-capture and
Block-to-IMP and ARC/MRC dispatch probes against only the installed SDK/runtime.
The late-runtime probe runs in the separate C fixture namespace. See `objc4-port.md`.
