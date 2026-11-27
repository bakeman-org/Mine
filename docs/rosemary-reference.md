# Rosemary reference boundary — 2026-11-05

The user requested an independent implementation of behaviours already present
in Rosemary, directly in Mine's original architecture. We read implementation
source in a separate reference checkout, trace representative registrations to
their handlers, and compare Cocoa contracts before writing Mine code and probes.
Rosemary is not a Mine build, runtime or distribution dependency. No source,
patch, generated implementation, test body or binary from it is incorporated.

Reviewed revision: `3e747288d1ef52a0ed301d482bc32fac1d5df83c`.

See the [feature map and limitations](rosemary-feature-map.md), [per-file
reference inventory](rosemary-inventory.json) and [Mine's framework
implementation and verification](cocoa-frameworks.md). The static inventory
covers 160 Rust source units; it is not a claim of behavioural or binary parity.

Its [README](https://github.com/microlift/rosemary/blob/3e747288d1ef52a0ed301d482bc32fac1d5df83c/README.md)
describes shared Mach-O loading and framework services for direct execution and
Microlift translation. It lists Objective-C, Foundation, AppKit, CoreAudio and
IOKit work, while explicitly describing application coverage as incomplete.
Those are the project's claims; Mine has not independently run its applications.

Its [usage documentation](https://github.com/microlift/rosemary/blob/3e747288d1ef52a0ed301d482bc32fac1d5df83c/docs/usage.md)
discusses guest filesystem prefixes, process-resource coordination, strict
import diagnostics, direct-syscall interception, and OpenGL context ownership.
It also documents a Vulkan presentation option for Metal; that option alone
does not establish shader-format coverage or a successful Metal workload.

Useful review questions for Mine are whether imports resolve to the intended
ABI, resource paths remain consistent, process resources have explicit owners,
and CGL/Objective-C context state agrees across threads. Mine will answer these
with independently authored probes and public Apple/LLVM specifications.

This reference does not change the planned x86_64-first target, source-built
runtime policy, or Metal → Vulkan → Wayland graphics path. Existing graphics
references are tracked separately in `graphics-references.md`. The
`mac-on-wayland` directory and its extracted proprietary libraries remain
reference-only under the user's earlier instruction.
