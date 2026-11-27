# File-layout evidence

This is a record of read-only byte observations, not a claim of an Apple format
specification. No external Metal translator source or fixture was consulted.
The private verification input list and hashes are in
`work/metal-own-metallib-private/real-input-audit.json` relative to the project.
It is not a build/test dependency. All inputs
remain at their original extracted app paths; no app shader is a fixture here.

Across the 50 inventory paths (26 unique file SHA-256 values), the following
bounded layout sufficed to extract all 166 declared functions:

| File offset | Observed field |
|---:|---|
| 0 | `MTLB` |
| 4 | 12 bytes of version/platform data; u16 at 6 is 2 |
| 16 | u64 little-endian total file length |
| 24/32 | u64 function-table offset / sum of record lengths |
| 40/48 | u64 public metadata section offset / length |
| 56/64 | u64 private metadata section offset / length |
| 72/80 | u64 AIR section offset / length |

The u16 at 8 is 2, 3 or 6 in these inputs. Other header fields are preserved as
bytes by the container but not assigned guessed OS/feature semantics. The
reader admits the observed major version 2 layout, not arbitrary future ones.

The function table starts with u32 count. Each record starts with u32 size
including this size field, then four-byte tags. Tags normally have u16 length
and value, except `ENDT`, which is just the four-byte terminator. The header's
record length excludes the initial count. Some files have an extra top-level
`ENDT` in the gap before the public metadata section; section offsets and
lengths, not a byte-pattern scan, determine all boundaries.

Observed per-function tags:

- `NAME`: NUL-terminated public entry name.
- `TYPE`: one byte; vertex filename records carry 0, fragment records 1, and
  the kernel collections 2. The parser exposes unknown values; the compute
  compiler refuses every non-2 value.
- `OFFT`: three u64 relative offsets into public, private and AIR sections.
- `MDSZ`: u64 AIR span length, including wrapper and padding.
- `HASH`: 32 bytes. Independently computed SHA-256 of the AIR span matches all
  166 records in this inventory. The product reader exposes it but does not
  authenticate or cryptographically verify it.
- `VERS`: eight bytes of per-function version metadata; exposed neither as
  guessed compiler compatibility nor a reason to silently translate new IR.

The reader skips other well-formed length-delimited tags. It does not implement
public/private metadata contents, argument reflection, vertex attributes,
function constants, signatures, compressed sections or linked libraries.

All extracted AIR spans in these actual files use a version-0 LLVM bitcode
wrapper: little-endian `0x0b17c0de`, version, raw-payload relative offset and
length, then CPU-type word. The raw payload begins with `BC c0 de`.
`llvm-as` also generates this wrapper for our independently authored AIR64
target. The wrapper fields are generic LLVM bitcode format facts, documented
in [LLVM Bitcode Format](https://llvm.org/docs/BitCodeFormat.html), and parsed
by the previously frozen LLVM-backed `mine_air` library. Our container reader
checks span containment, version, word alignment and raw magic before passing
the immutable span to it.

The actual input audit reaches the frozen AIR metadata adapter and fails there:
119 texture arguments, two non-device/address-space-1 buffers, one unsupported
scalar buffer type. The 44 vertex/fragment inputs have no `air.kernel` metadata.
These messages are emitted only after that library's LLVM parse and verifier
have succeeded (an inference from its frozen control flow). No actual input
reaches `Lower::analyze`; no app shader GPU execution is claimed.
