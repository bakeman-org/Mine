# Mine MSL graphics compiler, first slice

This independently authored MIT compiler is integrated only into this standalone
experimental host module as `mine_msl`. It is not integrated into Mine's default
runtime, Metal.framework, CAMetalLayer or Jianying. Original application files
are never product/fixture inputs or installed assets.

`src/msl.cpp` implements a lexer, parser, typed AST and binary SPIR-V emitter.
It does not rewrite source text, call another shader translator, select a shader
by name/hash, or run application-supplied source as host code.

## Actual application interface facts

The read-only Qt extraction inventory contains 71 MSL variants from 53 QSB files.
The two input shapes reviewed and independently compiled here are:

* Fragment SHA `fe06e444f378a4b5a39a81c0183e1a8e2b6830ce39e9f42e780cdacf422768ae`:
  a structure `stage_in` with a float4 user location, a structure color output,
  an aggregate local initialized with `{}`, member assignment and return.
* Vertex SHA `de1ef7ac917595d377ce0491d6f6dcdde56c225a16a2e1509ea153c59fb1f6fc`:
  a float4 vertex attribute, constant structure reference at buffer 0,
  a column-major float4x4 member times the attribute, and position output.

Original files remain in `work/jianying-runtime-private/qt-metal-readonly/msl-inputs`.
They are **test inputs only**, not implementation sources, copied fixtures,
dependencies or installed assets. The two authored fixtures in this directory
have independently chosen names, data, expressions, layouts and test purpose.
The other 69 variants have not been claimed supported. Compiling these two
individual stages does not prove their pipelines, the full 71 inputs or QtQuick.

## C ABI and ownership

`include/mine_msl.h` defines the experimental host C ABI. Sizes are asserted:
options 16 bytes, resource record 32 bytes, metrics 32 bytes.

1. `mine_msl_parse_library` copies the supplied bytes and parses all entries once.
   The library owns an immutable typed AST. Caller source storage may immediately
   change or disappear. Unsupported syntax fails with line/byte-column diagnostic.
2. Entry count/name/stage queries refer to the library's immutable storage.
3. `mine_msl_compile_stage` checks entry/stage/options and emits/validates SPIR-V
   once per entry. A mutex protects the per-library immutable module cache.
   Subsequent PSO requests reuse exactly the same validated word storage.
4. Module word/resource/entry views remain valid until module destruction.
   Modules share ownership of immutable payloads and outlive the parsed library.
5. Destroying the library concurrently with an active API call is not supported;
   callers retain normal object ownership while using it. Compilation on a live
   library may be concurrent; six concurrent cache hits are exercised.

Phase metrics expose one-time library parse, first lower/emit and validator time,
and a cache-hit flag. A module's `parse_ns` describes its library's one-time parse;
it is not a new parse charge on a cache hit. No end-to-end latency claim is made.
No guest pointers, Metal/LLVM objects or Vulkan objects cross this ABI. Root can
add a POD host bridge later; these read-only host views are not guest addresses.

## Supported source subset

* Whitelisted standard include declarations and `using namespace metal`.
* Named, non-nested structs containing `float`, `float2/3/4` or `float4x4` fields.
* One or more non-overloaded `vertex` / `fragment` entry definitions, returning
  named structs. Single optional structure `stage_in` parameter; zero or more
  `constant Structure&` parameters with distinct `buffer(n)` attributes.
* Vertex `attribute(n)` inputs, vertex `position` plus `user(locnN)` outputs,
  fragment `user(locnN)` inputs and `color(n)` outputs. Location indices 0..31
  are compiler limits, not a promise that every physical device supports them.
* Local aggregate `{}` initialization, typed primitive local initialization,
  complete member/local assignments and final local-structure return.
* Finite decimal/scientific float literals (locale-independent parsing), unary
  negation, parentheses, same-type add/subtract, componentwise multiplication,
  vector/scalar multiplication, float4x4-vector multiplication, scalar splat and
  vector constructors with scalar/vector constituents.
* Vector component selections use one family (`xyzw` or `rgba`), with bounds
  checked against the actual float2/3/4 width. Rvalue repetitions and reordering
  are supported. Local vector or local-struct vector fields support one write
  swizzle, with no repeated destination lane; the whole RHS is evaluated before
  modifying any lane, including same-source assignments such as `v.xy=v.yx`.
  Chained assignment swizzles, input/constant-buffer writes and scalar/matrix
  component selection remain explicit errors. Chained rvalue selections work.

Only SPIR-V 1.0 / Vulkan 1.0 is emitted. The emitter uses standard instruction
enumerants and validates every newly generated module with SPIRV-Tools before
returning it or admitting it to the cache.

The source path accepts macros from `MTLCompileOptions.preprocessorMacros`, source-defined
macros, conditional groups and the built-in Metal and SIMD headers. Clang expands
macros before Mine type-checks the resulting shader. Other restrictions include no arbitrary
headers, no function overloading, no half/double types, no arrays, no pointer
arithmetic and no threadgroup memory. Unsupported constructs are rejected; there
is no fallback shader or success/empty-module placeholder.

## Feature coverage added by the 2026-11-14 slice

Added and validated on a real GPU with independent CPU oracles:

* `int`, `int2/3/4`, `uint`, `uint2/3/4` scalars/vectors, hexadecimal and `u`
  suffixed literals, and conversions among float/signed/unsigned types
  (`OpConvertFToS/FToU/SToF/UToF/FConvert`).
* Integer arithmetic (`+ - * / %`), bitwise `& | ^`, shifts, `~`, comma-free
  unary `-`/`!`, and comparisons producing bool/boolN.
* `if`/`else` including **early return**, `for`, `while`, `do`/`while`, `break`,
  `continue`, `switch`/`case`/`default` with fallthrough, ternary `?:`, and
  `discard_fragment()`. These functions use Function-storage locals, so loop and
  switch writes are visible without ambiguous SSA rewriting.
* Sampled `texture2d`, `texture2d_array`, `texture3d` and `texturecube` with
  independent texture/sampler argument slots and dedicated SPIR-V image types.
* More `GLSL.std.450` intrinsics: `abs`, `sign`, `ceil`, `trunc`, `round`,
  `fract`, `sin/cos/tan`, `sinh/cosh/tanh`, `exp/exp2/log/log2`, `inverseSqrt`,
  `fmin/fmax`, `smoothstep`, `fma`, `select`, `saturate`, plus fragment
  derivatives `dfdx/dfdy/fwidth` and their `Fine`/`Coarse` variants.
* Vector subscript by constant or dynamic index and free-function helpers with
  scalar parameters, as already present in Qt-generated MSL.
* Multi render target: several fields carrying distinct `[[color(n)]]`.
* `!` is `OpLogicalNot`; `~` is `OpNot`; `-` on an unsigned value is
  `OpSNegate`, matching MSL's wrapping arithmetic.

Still explicitly unsupported: `half`/`double`, arrays and dynamic struct
indexing, pointers and references beyond `constant T&`, threadgroup memory,
atomics, barriers, `texture2d_ms`, depth textures with comparison samplers,
`[[function_constant]]` specialization, `[[sample_id]]`/`[[front_facing]]` and
other built-ins, non-`{}` aggregate initializers, and helper functions that
mutate their arguments.

## Constant buffers and coordinates

Metal buffer indices belong independently to each graphics stage. A vertex
`buffer(n)` becomes descriptor **set 0 / binding n**; a fragment `buffer(n)` becomes
**set 1 / binding n**. These graphics bindings do not alter the separate existing
compute ABI (whose set 1 is used for images).

Natural Metal member alignment/size is used: float 4/4, float2 8/8, float3 16/16,
float4 16/16 and float4x4 16/64. Struct fields are naturally aligned and struct
extent rounds to its maximum member alignment. Matrices are column-major with
16-byte matrix stride. SPIR-V uniform blocks receive explicit member offsets,
matrix stride/major decorations; host data is never repacked as a different
layout. Reflection includes block byte extent and every member's offset/type.

Metal clip Y is upward while a Vulkan **positive-height** viewport maps positive
NDC Y downward. The emitter negates the final vertex position Y once. The host
must use a positive-height Vulkan viewport and must not additionally invert Y.
Both APIs clip depth to `0 <= z <= w`; Z is preserved, not remapped from -1..1.
Fragment mode is `OriginUpperLeft`. Culling/front-face mapping and fragment
position are not established by this first test (culling is disabled).

Sources: [Apple Metal Programming Guide, viewport/NDC](https://developer.apple.com/library/archive/documentation/Miscellaneous/Conceptual/MetalProgrammingGuide/Render-Ctx/Render-Ctx.html),
[Apple MSL specification, data types/layout](https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf),
[Khronos Vulkan clipping/viewport](https://docs.vulkan.org/spec/latest/chapters/vertexpostproc.html),
[Khronos SPIR-V](https://registry.khronos.org/SPIR-V/specs/1.0/SPIRV.html).
These are format/interface references, not copied implementation sources.

## Validation and real GPU result

Build with the standalone CMake project described in README.md. CPU test:
`ctest --test-dir YOUR_BUILD -R metal_msl_semantics --output-on-failure`.
With `MINE_METAL_GPU_TESTS=ON`, `metal_msl_graphics` and
`metal_msl_graphics_constants` run the two authored offscreen cases. The current
graphics fixture explicitly requires Intel hardware; it does not silently use a
software/other-device fallback. This hardware requirement is a test scope, not
an MSL ABI requirement. Full private pre-integration commands/results remain in
project work evidence; no application input audit is run by public CTest.

* Typed AST/ABI/ownership/cache suite: 47 checks. Includes source mutation after
  parse, module survival after library destruction, six concurrent cache hits,
  independent stage buffer namespace/field offsets and malformed/unsupported
  source negatives (including unknown calls, wrong types/component count,
  duplicate locations/entries, missing return, preprocessing and truncation).
* The private first-slice record validated four self-authored stages plus two
  original read-only input stages with the compiler and external `spirv-val`;
  public CTest only uses self-authored inputs and the compiler validator.
* Two real offscreen graphics executions on **Intel Iris Xe ADL GT2**, each 64x64:
  one reads distinct VS0/FS0 uniform blocks, the other uses literal constants,
  nested vector constructors, arithmetic locals and vector/scalar multiplication.
* Both executions compare all 4096 pixels to an independent CPU barycentric
  oracle: 552 triangle pixels / 3544 clear pixels, **maximum error 0**. An
  asymmetric triangle and non-identity matrix expose Y and matrix-layout errors.
  Later white geometry behind it, below z=0 and beyond z=w must not overwrite it.
* Khronos API and synchronization validation are enabled. Final runs have empty
  validation stderr. `output/*.rgba` and SPIR-V/disassemblies are retained.

This establishes this compiler slice and offscreen Vulkan execution on one real
driver. It does not establish Metal framework object compatibility, native macOS
shader equivalence, CAMetalLayer/Wayland presentation, general interpolation,
front-face/cull behavior, the complete Qt inventory or Jianying playback/UI.

## Dependencies and implementation boundary

The compiler, C ABI, AST, emitter, fixtures and CPU oracle are own MIT code.
Khronos SPIR-V enumerants (MIT) are unmodified definitions, not a translator.
SPIRV-Tools 2026.4.1 (Apache-2.0) is the generic validator. Vulkan-Headers are
Apache-2.0 OR MIT; the installed Vulkan loader/Iris implementation is a dynamic
system dependency. Notices/licenses are in `third_party`; exact files/header
hashes are in `dependency-inputs.json`. No LLVM parser, glslang compiler,
Metal translator, Apple library, app implementation or compiled Metal binary is
linked into `libmine_msl.so`. Test Vulkan setup reuses Mine's own generic device
discovery/resource conventions; original shader source is never a product input.
