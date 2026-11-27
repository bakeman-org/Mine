# Dependencies and provenance

Mine's AIR metadata adapter, SSA lowering, binary SPIR-V emitter, C ABI,
Vulkan backend, fixtures, CPU oracles and benchmarks are independently authored
MIT code; see ../LICENSE. No NullMoth, Iris Xe Tahoe or metal2vulkan code,
shaders, fixtures or runtime library is included or linked. Proprietary macOS
and application libraries are not build inputs or runtime fallbacks.

This standalone experiment links the installed generic open-source dependencies:

| Component | Version tested | Use | License |
| --- | --- | --- | --- |
| LLVM | 23.1.4 | Unmodified LLVM IR/bitcode parser, analysis, function cloning and predecessor splitting | Apache-2.0 WITH LLVM-exception |
| SPIRV-Tools | v2026.4, ef96ed763 | Generated module validation | Apache-2.0 |
| SPIR-V enumerant header | SHA256 28ff574a37046897983b144e307b45c63bd22755deefe072711db572e00ad7e2 | Opcode names from installed glslang include, no glslang compiler link | MIT |
| Vulkan-Headers | v1.4.363 | Standard Vulkan declarations, externally supplied | Apache-2.0 OR MIT |
| Vulkan loader / driver | Installed host implementation | Real GPU discovery, compilation, execution | Separate host packages; not bundled |

Complete license texts for the parser, validator, enum header and Vulkan headers
are retained here. The enum-header notice is retained verbatim with its generated
definitions; the implementation uses only enum definitions. Tests use Khronos
validation, including synchronization validation. That layer is a separate host
dependency. No licensed reference project implementation is used as a dependency.

Upstream sources: [LLVM](https://github.com/llvm/llvm-project/tree/llvmorg-23.1.4),
[SPIRV-Tools](https://github.com/KhronosGroup/SPIRV-Tools/tree/ef96ed763),
[Vulkan-Headers](https://github.com/KhronosGroup/Vulkan-Headers/tree/v1.4.363).
The enum hash above records the exact installed generated header used, not a
claim that upstream main is immutable.

The independent `mine_msl` lexer/parser/typed-AST/emitter and all MSL test inputs
are own MIT code under ../LICENSE. `mine_msl` links only the installed generic
SPIRV-Tools validator and thread support; it does not link LLVM, glslang compiler
or another Metal translator. Its Vulkan graphics fixtures use the same already
listed Vulkan-Headers and loader dependencies. Existing license files are byte
identical to the private first-slice records. No original application source,
AIR payload, compiled shader or extracted Apple library is shipped as a fixture.
