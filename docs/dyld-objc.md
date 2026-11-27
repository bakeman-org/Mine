# Loader metadata and Objective-C notifications

Mine implements the loader side of the objc4 image contract. C observer probes
isolate notification ordering, and the source-built upstream objc4 now exercises
real objects on top of that contract. See `objc4-port.md` for the separate
class/message/ARC/weak/exception tests, and `blocks-runtime.md` for real Block
ownership and Block-to-IMP integration.

## Image metadata

`_NSGetMachExecuteHeader` returns the mapped main Mach-O header. Address-to-image
header/path queries and `dladdr` check actual segments, excluding `__PAGEZERO`
and reserved gaps. Image paths remain stable while the image is pinned.
`getsectiondata`/`getsegmentdata` walk caller-provided readable x86_64 headers,
derive the slide from `__TEXT`, and return VM addresses and sizes. They do not
require the header to belong to the loader. A missing section/segment leaves
the size output unchanged, following cctools-973.0.1 libmacho. Invalid command
sizes/section counts are rejected within the header's advertised command area.

`_dyld_is_memory_immutable` requires a fixed, pinned image's originally readable,
nonwritable segment and current readable/nonwritable VM coverage. Stack/heap,
standalone VM, gaps and overflowing ranges return false. Temporarily removing
read permission invalidates the answer; making writable image data temporarily
read-only does not turn it into immutable storage. Ordinary `dlclose` still
pins all images; unloading and concurrent destructive self-remapping are not
promised safe by this query.

`dyld_program_sdk_at_least` compares native macOS platform/version requests with
the main image's explicit `LC_VERSION_MIN_MACOSX` or `LC_BUILD_VERSION` SDK field.
Other platforms do not match. The SDK's fall-2018/fall-2020 aliases intentionally
use the equivalent macOS thresholds for source-built x86_64 objc4. These are
not encodings of Apple's private release-set constants. The private
`platform == 0xffffffff` table is generated from an unpublished SDK input in
dyld-852.2; precompiled release-set queries currently terminate with the explicit
`dyld_version_set` unsupported diagnostic. No native OS version is invented.

Mine has no dyld shared cache or precomputed ObjC closure lookup tables. The
range query returns null (leaving its size output unchanged, the dyld2 behavior),
the override query returns false, optimized selector lookup returns null, and
optimized class/protocol enumeration invokes no Blocks. These optional queries
are separate from objc4's ordinary class/protocol/selector registries.

## Bootstrap and image lifecycle

After binding and protecting all loaded images, the loader recognizes the
runtime install name `/usr/lib/libobjc.A.dylib`, invokes Mine libSystem's
`mine_libsystem_init` core hook and then the runtime's exported `_objc_init`
once, before ordinary dependent constructors. The idempotent core hook installs
CRT, stdio and rune state; it is also libSystem's ordinary constructor. This
avoids recursing into dispatch before objc4 bootstrap, which would both expose
an uninitialized environment and register `+load` callbacks too late. Production
dispatch depends on real libobjc, including for C executables. The guard is set
before calling guest code, allowing the runtime
to load its trampoline library recursively. A missing bootstrap export is an
explicit error. No fixture runtime is installed in the production runtime tree.

`_dyld_objc_notify_register` retains one complete runtime callback triple.
It batches fixed images containing an eight-byte `__objc_imageinfo` section in
`__DATA`, `__DATA_CONST` or `__DATA_DIRTY`, marks the whole batch before calling
out, and replays previously initialized images when the runtime registers late.
Subsequent loads deliver mapped notifications before initialization. Each image's
init notification runs after non-upward dependencies and before its ordinary
constructors. Recursive loads do not duplicate mapped/init notifications.
An actually removed notified image invokes the retained unmap handler; ordinary
`dlclose` pins images and therefore does not send an unmap notification.
Multiple runtime registrations, thread exit/unwinding through loader callbacks,
and arbitrary threaded constructor dependencies are not supported.

The production objc4 recipe follows upstream `markgc.cpp` using
`tools/prepare_objc.py`: initializer sections become `__objc_init_func` or
`__objc_init_offs`, terminators become `__objc_term_func`, and their section types
become regular data. Only `_objc_init` runs those runtime statics. The build
manifest records the transformations. Actual class/category `+load`, constructor
ordering, dynamic plugin registration and object behavior are now exercised.
The separate trampoline library and its actual objc4 consumer pass real
assembly/remapping and 2,400-IMP allocation/removal/reuse probes. An application
`+load` also creates a dispatch queue and runs work before its constructor.

## Dynamic symbol visibility

`RTLD_LOCAL` hides a newly opened top image from flat/global searches after its
initial fixups, including subsequent weak coalescing. As in the referenced
Darwin implementation, dependencies retain their own visibility. Two-level
imports and lookups through the image's own handle still work. Reopening without
LOCAL, including GLOBAL with NOLOAD, promotes visibility; reopening a global
image with LOCAL cannot demote it. NOLOAD never runs pending constructors.

`RTLD_FIRST` is per handle. It searches that image and its explicit reexports,
excluding the ordinary dependency closure. Normal and FIRST handles can coexist
with independent reference counts. FIRST with `dlopen(NULL)` searches only the
main image. Ordinary `dlopen(NULL)` and RTLD_DEFAULT search globally visible
images. LAZY/NOW remain eagerly bound; NODELETE and other unimplemented modes
still report unsupported flags.

## Evidence and sources

Independent Mach-O probes cover real/synthetic sections, legacy/modern SDK
commands, read protections, reserved gaps, absent optional caches, symbol
visibility/promotion/reexports, local weak coalescing, startup bootstrap, late
registration, recursive mapped callbacks and dependency/constructor order.
The observer with the libobjc install name is test-only and is copied into a
temporary runtime by the test runner; it is never an installation artifact.
Late-runtime and observer probes use a separately source-built C dispatch
fixture there, preserving the no-runtime initial condition despite production
dispatch's eager libobjc dependency. The fixture is never installed.
Native macOS oracle comparison remains open. Real objc4 checks are listed in
`objc4-port.md`; these C notification fixtures remain separate tests.

Primary references (consulted for semantics, not compiled into Mine):

- [dyld-852.2 private API contract](https://github.com/apple-oss-distributions/dyld/blob/3f24a36068a96722cf3acbd5087983ce658e9d70/include/mach-o/dyld_priv.h).
- [dyld2 APIs](https://github.com/apple-oss-distributions/dyld/blob/3f24a36068a96722cf3acbd5087983ce658e9d70/src/dyldAPIs.cpp)
  and [dyld3 image lifecycle](https://github.com/apple-oss-distributions/dyld/blob/3f24a36068a96722cf3acbd5087983ce658e9d70/dyld3/AllImages.cpp).
- [libmacho section queries](https://github.com/apple-oss-distributions/cctools/blob/cctools-973.0.1/libmacho/getsecbyname.c).
- [objc4 bootstrap](https://github.com/apple-oss-distributions/objc4/blob/62b60ba0e56440e265ca576cc9f197e9af54c1bd/runtime/objc-os.mm)
  and [initializer postprocessing](https://github.com/apple-oss-distributions/objc4/blob/62b60ba0e56440e265ca576cc9f197e9af54c1bd/markgc.cpp).
