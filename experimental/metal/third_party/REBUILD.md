# Rebuilding the owned Metal backend

`dependencies.lock.json` records every own backend source and public enum/Vulkan header hash, exact tested host package versions and retained licenses. All own implementations and fixtures are MIT. External LLVM/SPIRV-Tools/EGL/Vulkan-loader packages are not bundled; use the recorded versions for reproduction. CMake requires LLVM major23, SPIRV-Tools headers/library, the generic Vulkan loader, and libdrm FOURCC headers. No Apple SDK/extracted library, proprietary GPU driver source or other Metal translation project is a build input. Keep the tested driver as a user-installed runtime dependency.

Use the normal Mine build from the repository root (the existing locked Guest LLVM20 toolchain and Guest dependency fetch steps still apply):

```
cmake -S . -B build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DMINE_GUEST_CLANG="$GUEST_LLVM_PREFIX/bin/clang" \
  -DMINE_GUEST_LD="$GUEST_LLVM_PREFIX/bin/ld64.lld" \
  -DMINE_GUEST_AR="$GUEST_LLVM_PREFIX/bin/llvm-ar" \
  -DMINE_METAL_GPU_TESTS=OFF -DCMAKE_INSTALL_PREFIX="$MINE_INSTALL_PREFIX"
cmake --build build -j2
ctest --test-dir build -R 'metal_external_states|metal_msl_semantics|metal_air_semantics|metal_metallib_semantics' --output-on-failure
cmake --install build
```

All product source/build references are repository-relative or normal CMake target paths. Installed own host libraries use `$ORIGIN`; the launcher adds its relative prefix library directory while retaining existing video RPATH. Runtime framework aliases and share/mine/sdk headers use the normal builder/install rules. GPU tests are an explicit opt-in and require serialized hardware access; no configure/build/CPU-state test creates a Vulkan instance/device or changes a driver.

If host dependency packages need to be rebuilt, fetch the exact recorded upstream source refs from their official repositories. These commands explain the build configuration; this integration does not execute a dependency download or modify system packages:

```
git clone --branch llvmorg-23.1.4 --depth 1 https://github.com/llvm/llvm-project.git llvm-source
cmake -S llvm-source/llvm -B llvm-build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DLLVM_BUILD_LLVM_DYLIB=ON -DLLVM_LINK_LLVM_DYLIB=ON \
  -DLLVM_TARGETS_TO_BUILD=X86 -DLLVM_INCLUDE_TESTS=OFF \
  -DCMAKE_INSTALL_PREFIX="$METAL_DEPS_PREFIX"
cmake --build llvm-build --target LLVM -j2
cmake --install llvm-build

git clone https://github.com/KhronosGroup/SPIRV-Tools.git spirv-tools-source
git -C spirv-tools-source checkout --detach ef96ed763b43b59b33b31b362f09a02b729fa1c9
(cd spirv-tools-source && python3 utils/git-sync-deps)
cmake -S spirv-tools-source -B spirv-tools-build -G Ninja -DCMAKE_BUILD_TYPE=Release \
  -DBUILD_SHARED_LIBS=ON -DSPIRV_SKIP_TESTS=ON -DSPIRV_SKIP_EXECUTABLES=ON \
  -DCMAKE_INSTALL_PREFIX="$METAL_DEPS_PREFIX"
cmake --build spirv-tools-build -j2
cmake --install spirv-tools-build
```

SPIRV-Tools' own pinned DEPS determines its matching SPIRV-Headers revision. Recheck that upstream ref and verify licenses before vendoring additional dependency source. The LLVM/Vulkan annotated tags and full SPIRV-Tools commit were resolved against the official GitHub API; full commits and the upstream pinned SPIRV-Headers revision are recorded in dependencies.lock.json. No new tarball SHA is invented. The vendored public headers themselves are fully content locked. The generic Vulkan loader, libdrm and EGL/GL dispatch can be supplied by the distribution's recorded development/runtime packages. NVIDIA/Mesa ICD capability is checked at runtime rather than packaged as a source dependency.

The admitted language/AIR/container subset remains documented in the adjacent files. Normal compilation/install success does not imply complete Metal coverage, original editor execution, or NV12 video zero-copy. Packed GPU presentation, explicit CPU fallback, synchronization-state and lifetime evidence must be tested against the final integrated source separately.

The real hardware probe is built as `build/probes/metal_present`, outside the default CPU loader matrix. Under an existing Wayland session with the chosen device/ICD and matching EGL renderer, an explicit manual run is:

```
MINE_GPU_UI=1 MINE_METAL_ZERO_COPY=1 MINE_METAL_VALIDATION=1 \
  "$MINE_INSTALL_PREFIX/bin/mine" run --runtime "$MINE_INSTALL_PREFIX/lib/mine/runtime" \
  --guest-target 10.14 build/probes/metal_present experimental/metal/fixtures/metal-present.metal
```

It renders actual asymmetric MSL triangles, checks zero CPU transfers for the first two direct frames, then invokes the real NSView compositor in an owned CPU bitmap with an oval mask. That fallback must trigger one counted readback, produce checked real pixels, and leave the surface valid for a subsequent GPU presentation. The standalone `build/experimental/metal/mine-metal-dmabuf-interop VENDOR FIXTURE` is an independent native RGBA/BGRA/Fence oracle; it does not load the Darwin UI. GPU execution is intentionally not part of configure/build/CPU tests, and no private work-directory library/helper path is required by either program.
