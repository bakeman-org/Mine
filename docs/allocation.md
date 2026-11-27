# Guest heap and malloc zones

Mine owns the Darwin ABI wrappers and allocation registry. Linux libc provides
the actual storage; no Apple allocator binary or source is linked. Public ABI
declarations and behavior were checked against Apple's open-source
[malloc header](https://github.com/apple-oss-distributions/libmalloc/blob/main/include/malloc/malloc.h)
and [allocator entry points](https://github.com/apple-oss-distributions/libmalloc/blob/main/src/malloc.c).
No native macOS comparison has been run.

`src/bridge/allocation.cpp` records each live guest allocation, its usable capacity
and owning zone. `malloc`, `calloc`, aligned allocation and realloc share that
registry. Buffers returned by `asprintf`, allocating `getcwd` and `realpath` are
resized and adopted before they reach guest code; the adopting call may move
the buffer. The bridge calls Linux `malloc_usable_size` only on those newly
returned native buffers. Mine records a separate guest capacity rounded up to
16 bytes (minimum 16), and reserves every advertised byte. A 32-byte objc4
class metadata allocation therefore reports 32, preserving the runtime's
upstream metadata validation instead of exposing glibc's 40-byte size bucket. Queries for unknown pointers, including stack, static and interior
addresses, return zero without reading allocator metadata at that address.

Reallocation retains the original block and registry entry on failure.
Darwin `realloc(p, 0)` returns a minimum allocation. Allocation overflow fails
with Darwin ENOMEM; invalid `posix_memalign` alignment leaves the output and
guest errno unchanged. Live allocations from every Mine zone can be passed to
ordinary `free` and `realloc`. Passing a block to a different zone's free aborts.

`src/system/allocation.c` supplies the guest zone tables and registry. The SDK
describes the public x86_64 structure through version 13 (152 bytes), while
Mine-created zones advertise version **6**. Implemented operations are allocation,
zeroed/page-aligned allocation, aligned allocation, realloc, free with known size,
ownership/size queries, batch fallback, names, registration and destruction.
Names use their own zone's storage and survive unregistration. Destruction
unregisters the zone and releases its remaining blocks. Initial size is a hint;
arenas grow on demand. Nonzero creation/debug flags return ENOTSUP.

Registered custom zones receive their own callbacks, including ordinary
free/realloc dispatch and statistics. Callbacks run outside the registry lock.
Unregistration waits for an active callback, and traversal does not retain an
unprotected next-entry pointer. A callback must not unregister its own executing
zone. Clients must finish direct operations and stop using a zone's pointers
before destroying it.

Statistics count live usable bytes, blocks and the zone's peak live bytes.
Global statistics aggregate registered zones. Mine holds no separate per-zone
free-block cache, so its `size_allocated` counts live capacities; it does not
report Linux libc's shared arenas or RSS. `malloc_good_size` uses the same 16-byte rounding as Mine allocations; oversized
requests never wrap. This is not Apple's complete tiny/small/large size-class
sequence. Allocation timing and full allocator parity remain unverified.

Only `good_size` and `statistics` introspection callbacks are implemented.
Remote enumeration, debugger lock/check/log callbacks, purgeable allocation,
pressure-relief/discharge facilities and malloc interposition are not supplied.
This is the subset needed to advance objc4, not a complete libmalloc replacement.

`tests/loader/guest/allocation.c` exercises real Mach-O calls, including custom
zone callbacks, failed reallocation, allocated path/format buffers, live-byte
accounting, four-thread allocation and destruction waiting for a size callback.
An additional process checks rejection of freeing through the wrong zone.
