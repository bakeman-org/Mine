# Source-built Darwin Swift core

`MINE_BUILD_SWIFT_RUNTIME=ON` adds `mine_swift_runtime` after `mine_guest`. It builds official Swift 6.0.3 core and its ObjC runtime from locked sources for x86_64 Darwin. Configure/build never download. Populate `.cache/downloads` with the locked source and official host compiler archives, or explicitly run `python3 tools/fetch_swift_runtime.py --download`. The package's ELF libraries serve only the Linux compiler; none is installed in the guest runtime.

```sh
python3 tools/fetch_swift_runtime.py
cmake -S . -B build -DMINE_BUILD_SWIFT_RUNTIME=ON
cmake --build build --target mine_swift_runtime --parallel 1
cmake --install build --prefix /your/prefix --component SwiftRuntime
```

The install component contains the newly source-built guest closure in `lib/mine/runtime`, module/Shims resources in `share/mine/swift`, licenses and provenance. It does not require native video/GPU target builds. The builder calls the locked `swift-frontend` directly, checks archives and frontend version/hash, isolates generated headers/GYB/module resources in `build/swift-runtime`, and links strictly against the current normal guest build using its syslibroot. It writes no SDK/upstream headers and accepts no prebuilt guest SwiftCore input. Existing locked LLVM, OpenLibm, libdispatch, objc4 and Foundation/ICU sources remain in use.

`tools/check_swift_runtime.py` compiles two own fixtures using that frontend and checks exact output across ptrace/SUD and guest 10.13/10.14. Its explicit arguments identify the normal Mine runner, source/build/runtime locations, guest Clang/linker and headers; use `--help` for details. The eight cases cover dynamic CLI input, native class/ARC, ObjC messaging/retention, weak deallocation, Array COW, generic/existential metadata, dictionary, Unicode, SIMD, KeyPath, Mirror, errors, Float80 operations, selected OS profile versions and constant-image classification.

This is a real Swift **core** bootstrap. It does not implement SwiftUI, CoreData or Darwin Foundation/Concurrency Swift overlays. The audited FCP has 468 strong SwiftCore import names, all matched; total coverage is 469/470 because the absent `swift_coroFrameAlloc` is a **weak** import. That weak absence does not establish a necessary loader stop. Jianying's 1265 strong and two weak Core names match. Name matches do not establish application ABI/semantic compatibility or complete startup.

Foundation/NSString value bridging beyond the tested native ObjC object round trip remains outside this fixture's coverage. An optional `--targets 15.6` fixture run is available for a Mine runner that supports the FCP execution profile.
Use `--swift-resource /your/prefix/share/mine/swift` to verify compilation against the installed resources rather than the build directory. The isolated install component also carries Mine and existing guest dependency license notices.

With `MINE_BUILD_SWIFT_FOUNDATION=ON`, `mine_swift_coregraphics` builds the genuine
nominal `CoreGraphics.CGFloat` from the matching licensed Corelibs source. The
Foundation Swift module re-exports it, so `import Foundation` exposes the real
scalar and C geometry types. Normal build order is guest C/ObjC frameworks,
uninstalled Foundation+CoreGraphics bootstrap, source SwiftCore, source Swift
CoreGraphics final relink, then Swift Foundation final relink and compatibility
re-export. Both compile stages use resource views containing only the current
source Swift module and required earlier-stage modules. The runtime retains
ordinary Core/CF/Foundation and Foundation/CoreGraphics dependency cycles.
This does not implement full CoreGraphics or SwiftUI.
