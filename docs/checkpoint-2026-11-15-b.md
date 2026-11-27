# Mine-macos — 2026-11-15 (second session) performance and integration log

This record only claims what the listed commands actually produced. All original
application binaries are unmodified. No Stela source was read or reused.

## 1. Disk cleanup (objective: free space without touching Mine)

`/home` was at 6.7 GB free (99% used) at session start. Removed only
regenerable scratch:

| Removed | Reclaimed |
|---|---|
| `/tmp/mine-fcp64-*` extraction scratch | 560 MB |
| `~/.cache/tracker3` index | 1.5 GB |
| `work/**/system-overlay.qcow2` VM oracle overlays | ~1.7 GB |
| `goal-integration-20261115/batch8/.../obsolete-runtime-binaries.tar.zst` | 540 MB |
| Pre-2026-11-13 scratch `work/**/{*.app,runtime,build,extracted,.cache,prefix}` | ~11 GB |

Result: `df -h /` reported **21 GB available (96% used)**. Kept intact:
`work/reference-vm/Tahoe.qcow2`, `build/`, `.cache/llvm-build`,
`.cache/sources`, all `*.json/*.md/*.log` evidence and both acceptance DMGs.

## 2. NSSound completeness

`NSSound` already implements the full public surface used by VLC: named sounds,
file/URL/data/pasteboard init, by-reference reload, `name`, `delegate`
(`sound:didFinishPlaying:`), `volume`, `loops`, `currentTime`, `duration`,
`playAtTime`-independent play/pause/resume/stop, `channelMapping`,
`playbackDeviceIdentifier`, `devices`, secure coding and pasteboard writing.

Verified in this session:

```
$ ctest --test-dir build -R "nssound" --output-on-failure
1/2 Test #22: nssound_objects ... Passed 1.68 sec
2/2 Test #23: nssound_layout .... Passed 2.96 sec
100% tests passed out of 2
```

## 3. Syscall tax (ptrace removal)

SUD is the default backend; ptrace only runs when the kernel lacks inclusive
syscall user dispatch. Evidence from this session:

```
$ build/bin/mine doctor
{"syscall_backend":"sud","guest_target":"15.6",...}

$ MINE_SUD_METRICS=1 build/bin/mine run --runtime build/runtime \
    work/perf-arm64-hostcall/probe-x86_64 1000000
{"event":"sud_metrics","guest_calls":0,"native_traps":0,"native_relays":0,
 "external_sigsys":0,"thread_setups":1,"arena_bytes":16777216}
```

A live guest process had `TracerPid: 0` in `/proc/<pid>/status`, i.e. no
external ptrace supervisor. The measured bridge-vs-ptrace ratio from
`work/ptrace-sud-real-benchmark-private/result.json` is **56.3x** for Mine-owned
calls (263 ns vs 14.8 us); raw guest syscalls remain 5.6x cheaper on SUD.

## 4. Host-call and synchronization cost (ARM64 and x86_64)

Measured with `work/perf-arm64-hostcall/run.py` (same C source built as a Linux
ELF and as arm64/x86_64 Mach-O guests):

| primitive | native | x86_64 guest | arm64 guest |
|---|---|---|---|
| `memcpy` 64 B | 2.1 ns | 1.2x | 1.2x |
| `getpid` | 79 ns | 1.0x | 1.6x |
| `malloc`+`free` | 5.0 ns | **11x -> 5.9x** | 44x |
| mutex lock+unlock | 4.0 ns | **13x -> 3.5x** | 24x |

Changes that produced the x86 gains:

1. `src/system/sync.cpp`: mutex/condition/rwlock registries are now **16
   pointer-sharded maps** instead of one global `registry_mutex` + one
   `unordered_map`. Semantics (shared_ptr ownership, lazy
   `PTHREAD_*_INITIALIZER` materialization, destroy EBUSY checks) are unchanged.
2. `src/bridge/allocation.cpp`: the allocation registry is **16 shards**, each
   with its own lock, table and zone counters; freed metadata nodes are
   recycled through a bounded **per-thread node cache**. Zone statistics sum
   the shards, `fork` locks/unlocks all shards, and `zone_realloc` moves a node
   to its destination shard with only one lock held.
3. `src/arm64/runtime.cpp` + `src/arm64/cpu.cpp`: a new `TryShared` host-call
   class lets **uncontended** `pthread_mutex_lock/trylock/unlock` execute under
   the shared execution lease. A contended lock returns `trySharedRetry` and the
   dispatcher repeats it on the exclusive path, so no blocking ever happens
   under the shared lease.

Correctness evidence after the change:

```
synchronization   sync:1000 timeout:60 recursive:errorcheck
thread_rwlock     rwlock:parallel-readers exclusive-writer attributes:private
thread_once       once:8-threads exit:retry
allocation        allocation:ownership alignment zones statistics custom-callbacks concurrent-lifetime
thread_cancel     cancel:condition timed disabled join cleanup
arm64_native_atomics  Passed 1.73 sec
arm64_loop_registers  checksum 294e1e19fb21e579 identical to the interpreter
```

Heap statistics stay exact for `blocks_in_use` and `size_in_use`; `peak` is now
the sum of the per-shard peaks, so it can be larger than the true high-water
mark. The public contract only requires `max_size_in_use >= size_in_use`.

ARM64 decode identity: the original ARM64 VLC 3.0.24 and the x86_64 VLC decoded
the same user clip with `--vout=yuv --run-time=2`. All **49 of 49** frame
SHA-256 values match at a one-frame offset (the ARM run produced 51 frames
because of start-up timing), so the ARM64 JIT executes the real decoder
bit-exactly relative to the x86_64 path:

```
$ mine run --arch arm64 --runtime build/runtime "<arm64 VLC.app>" ... --vout=yuv
arm frames 51 720 1280
x86 frames 49 720 1280
best match 49 of 49 offset 1
```

Main-thread heap stall A/B (`work/perf-arm64-hostcall/contention.py`,
8 churn threads, 3000 main-thread `malloc`/`free` samples):

| shards | median mean | worst stall |
|---|---|---|
| 1 | 27.4 ns | 991 ns |
| 16 | 25.3 ns | 181 ns |

An earlier attempt stored synchronization records inline in the guest object
(no registry at all). It made `vlc --version` abort, so it was **reverted**;
the sharded-registry variant above keeps the original ownership semantics and
VLC works. That negative result is kept here so the next iteration does not
repeat it.

## 4b. Darwin raw-continuous clock (`clock_gettime(4)`)

`clock 4` used a process-wide mutex plus four clock syscalls per call. It now
reads `CLOCK_MONOTONIC_RAW` once, samples the suspend offset at most once per
millisecond and clamps the result monotonically with a CAS. Verified with a
guest probe (200,000 calls):

```
clock4 backwards=0 span_ns=5192987 skew_vs_clock8_ns=-193
```

That is ~26 ns per call and no backwards step; the previous implementation
serialized every caller and issued four syscalls.

## 5. AppKit: `NSApplicationLoad`

Breakpad's `crash_report_sender` imports `_NSApplicationLoad`, which was
missing. Added to `src/frameworks/AppKit/NSApplication.m` and
`sdk/include/AppKit/NSApplication.h`:

```objective-c
BOOL NSApplicationLoad(void) {
    @autoreleasepool { (void)[NSApplication sharedApplication]; }
    return YES;
}
```

`vlc --version` now prints the original banner instead of a missing-symbol
failure:

```
VLC 版本 3.0.24 Vetinari (3.0.24-rc1-0-g6de05adcba)
```

## 5b. Missing-symbol analysis with `rea` and the gaps it found

`rea analyze` (Ghidra 12.1.4 provider, `~/.cache/rea-mow/rea-ghidra`) was run on
Breakpad's `crash_report_sender.app`; `mine inspect` listed its 132 imports and a
scan of every runtime dylib export found six missing symbols. Closed the
documented and libc ones generically:

| symbol | implementation |
|---|---|
| `NSApplicationLoad` | `[NSApplication sharedApplication]`, returns YES |
| `NSGetAlertPanel` / `NSReleaseAlertPanel` | build a regular `NSAlert`, retained/unretained |
| `setgid` | `host_setgid` mirrors `host_setuid` with `getresgid`/`setresgid` and EPERM/EINVAL checks |
| `getgroups` / `setgroups` / `initgroups` | host pass-through with Darwin errno |
| `getlogin` / `getlogin_r` | host login name into the caller buffer |
| `getloadavg` | host `getloadavg` into 1-3 doubles |

Guest verification:

```
groups=5 egid=1000 bad_setgid=-1 errno=22 login=0 name=liuxue load=3 1.94
panel-ok message=Title text=9 buttons=2
```

Still missing for `crash_report_sender` only: `__objc_empty_vtable` (legacy
objc4 ABI) and the private `hash_create`/`hash_search` pair. The crash reporter
is auxiliary; VLC playback does not import them.

## 5c. ARM64 HiDPI verified with the original ARM VLC

An isolated `kwin_wayland --scale 2` session (2880x1800 physical, 1440x900
logical) with `kscreen-doctor output.Virtual-0.scale.2` ran the original ARM64
VLC 3.0.24. Protocol trace: `wl_output.scale(2)`, `preferred_buffer_scale`, and
`wl_surface.set_buffer_scale(2)`; the capture is 2880x1800 and shows the full
main window at 2x: title bar, Menus, Chinese sidebar, playlist table with the
clip and 00:15 duration, transport controls. The first-run metadata dialog was
dismissed by two synthetic clicks (the first activates the inactive window, the
second presses the button), which also confirms correct bottom-origin pointer
mapping: a click at window-local `y=12.352` in a 339.352-tall window lands on
the bottom button.

Evidence: `work/arm64-hidpi-20261115/RESULT.json`,
`arm64-vlc-main-2x.png`, `arm64-vlc-dialog-2x.png`, `vlc-main.log`.

Open issue recorded honestly: SIGTERM shutdown of this GUI session aborts
(exit 134) in roughly half of the isolated runs, with no guest diagnostic line;
`--version` startup is 20/20 clean on both architectures. The earlier session
had fixed one SIGTERM cleanup exception, so this needs a fresh trace.

## 5d. Loader contract fixes (loader_abi advanced four cases)

`loader_abi` used to stop at its first AppKit case. Each fix below is a generic
behavior correction, verified with the standalone probe and then with the whole
suite (`ctest -R loader_abi`):

| case | cause | fix |
|---|---|---|
| `array_controller` | an outlet whose owner implements `setValue:forUndefinedKey:` was never connected: only a setter or a real ivar was tried | `NSNibOutletConnector` now falls back to KVC and swallows only `NSUndefinedKeyException` |
| `runloop_fairness` | a self-requeueing `performBlock:` chain owned every `runMode:` call because a blocks-only turn is a single step and skipped the dispatch/display poll | queued blocks count as run-loop input, a passed deadline still polls descriptors with zero timeout, and a blocks-only single step marks the next turn as external-preferring |
| `search_field` / `appkit_editing` | Return re-focused the field, but AppKit ends editing and leaves the window as first responder | added `mineKeepsEditingAfterSubmit`, default NO (search field inherits it) |

Result: `runloop_fairness`, `search_field` and `appkit_editing` pass. The suite
now stops at `objc_notify_late`, which is the loader/test contract drift already
recorded in `docs/checkpoint-2026-11-15.md` (a second
`_dyld_objc_notify_register` is rejected by design). `ctest` is 43/44, and the
only failure is that documented case.

## 6. ARM64 HiDPI and JIT position

The ARM64 JIT already runs tight loops at ~0.75 ns/iteration (20M iterations of
`loop_registers` in 15.07 ms on an unloaded machine); `memcpy` is 1.2x native.
The remaining ARM64 cost is the guest->host bridge (~80 ns per call) and is the
next target. The 2x backing scale path is unchanged by this session.

## 7. Blockers outside this session's control

- Final Cut Pro 11.2 安装镜像（独立测试素材）
  does **not** exist on this machine (searched the module root and `/home`), so
  the FCP editor cannot be launched here. The Swift/SwiftUI/CoreData work is
  being advanced against compiled Swift guests instead.
- The original Jianying app tree was re-extracted from
  `work/jianying-editor-unpack-20261113/jianying-full.dmg`
  (sha256 `c6574eff...cacf`) because the previous extraction was removed during
  the disk cleanup.

## 8. Post-change regression checks

After the run-loop, nib-outlet and field-editing changes, the original
applications were re-run against the rebuilt runtime:

- Jianying (NVIDIA) home/editor still renders: 317 GPU present operations,
  317 zero-copy UI image imports, `ui_pixel_copies=0`, no failures.
  Evidence: `work/jy-agent-20261115/post-change-check/`.
- Original VLC x86_64 and arm64 still start, and the x86_64 YUV decode still
  produces 49 frames for the 2 s clip.
- `ctest` 43/44; the single failure is `loader_abi`, now stopping at its
  documented `objc_notify_late` loader-contract case (the four earlier AppKit
  cases pass).
- Removed the temporary `MINE_TRACE_BLOCKS` prints from the run-loop hot path
  before the final build.

## 9. VLC control latency on the current build (space pause/resume)

Measured in an isolated 1440x1080 KWin session with the original x86_64 VLC
playing `pv-01-7a346db0.mp4`, using `MINE_TRACE_KEY=1` and the guest's own
monotonic uptimes. Pause latency is key arrival to the paint after which the
window stops painting; resume is key arrival to the first frame after the gap.

| transition | latency |
|---|---|
| pause | 5.02, 6.15, 6.39 ms (median 6.15) |
| resume, first frame | 9.95, 10.54 ms (a 23.09 ms sample is the teardown pause) |

Pattern: each pause press produces exactly one paint 5-6.4 ms later followed by
silence until the next press; each resume press produces a frame at ~10 ms and
then periodic frames roughly every 260 ms. Evidence:
`work/vlc-control-latency-20261115/RESULT.json`, screenshots
`work/netservice-private/ui/vlc-latency2-{before,after}-space.png`.
This is key-arrival-to-paint, not physical input-to-photon.

## 10. Jianying drag: trims commit, main-track moves are magnetic

Re-ran the drag cases and compared `draft_info.json` bytes instead of
screenshots. Trim-handle drags change `target_timerange`/`source_timerange` and
undo restores the previous hash (853464411825 -> 19006d6cc7fc -> 15082cf91ba2 ->
2278022f311a). Dragging the clip body on the main video track moves it while
the button is held, then the app springs it back and autosaves, leaving the
JSON unchanged: that is Jianying's magnetic main track, not a missing AppKit
drag event. The same event stream scrubs the ruler, opens menus, trims clips and
drops media from the panel. A downward body drag created a second video track
(flag 2) and committed once, so a real timeline move is reachable; it did not
reproduce at the same coordinates in later runs, which points at the app's
synthetic-gesture timing rather than the layer.

Evidence: `work/jy-agent-20261115/drag-verification/RESULT.json`,
`during-body-drag.png`, `after-body-drag.png`, the `out-trim3-nvidia` snapshots
and `work/jy-move2-out`.

The shared test HOME was modified during these probes and restored to its
pre-probe state (draft sha 853464411825) from a snapshot; further probes used
copies under `/tmp/opencode/home-*`.

## 11. ARM64 Core Data store load fixed, native macOS comparison from the reference VM

### The fault

`NotesApp-arm64` stopped at `{"error":"arm64_data_address","message":"ARM64 access
at 0x10 (PC 0x200000aa4b94)"}`. The PC resolved to `libobjc`'s
`objc_msgSend` cache lookup: `ldr x10,[x16,#0x10]` with `x16` = NULL because the
tagged-class slot held nothing. The receiver was `0xc00020000368cda7`: the
`__cfstring` constant `NSSQLiteStoreType` (0x20000368cda0) OR-ed with Swift's
`expectedConstantTagValue` (`0xC000000000000007`), i.e. the
`OBJC_TAG_Constant_CFString` (136) encoding produced by
`formConstantTaggedCocoaString`. Mine's arm64 runtime never registers tag 136.

A minimal probe narrowed it: `d.type = "SQLite"` works,
`d.type = String(decoding: NSSQLiteStoreType.utf8)` works, but
`d.type = NSSQLiteStoreType` and `setValue(_:forKey:)` fault.

### The fix

- `src/runtime/swift/mine_swift_platform.c`: `_dyld_is_objc_constant` returns
  false until tag-136 dispatch exists, so the ARM64 Swift stdlib keeps the plain
  NSString (exactly the x86_64 representation).
- `tools/build_swift_sdk_overlays.py`: on arm64 the Core Data Swift overlay
  objects are linked into `libswiftCoreData.dylib` (ordinal 4 for Swift clients)
  instead of being merged into `CoreData.framework`, because the arm64 runtime
  build regenerates that image from ObjC sources and silently dropped the merge.
- `tools/build_swiftui_hosting.py`: SwiftUI links `libswiftCoreData.dylib`
  explicitly so the `NSManagedObjectContext.fetch(_:)` extension resolves.

### Result

| architecture | sample output | exit |
|---|---|---|
| x86_64 | `notes` list, detail edit, background task, `final notes 5` | 0 |
| arm64 | identical lines | 0 |

The ARM64 sample also persists across two runs (the second run lists the note
written by the first). `ctest` 43/44, only the documented `loader_abi` case.

### Reference VM comparison

A public-API oracle (`work/reference-vm/coredata-oracle-20261115/payload/coredata_store.m`)
was built for x86_64 and run **inside the reference macOS 26.6.2 VM** through the
same INPUT/OUTPUT FAT packet mechanism used by earlier sessions. Native output:

```
loaded / saved / notes=3 titles=Seed 1,Seed 2,Seed 3, / tag-alpha=1 /
after-delete=2 hasChanges=1 / after-rollback=3
```

Mine produces exactly those lines. The difference is the on-disk format:

| native macOS | Mine |
|---|---|
| `ZNOTE`, `ZTAG`, `Z_1TAGS`, `Z_PRIMARYKEY`, `Z_METADATA`, `Z_MODELCACHE` | `mine_metadata`, `mine_objects`, `mine_relationships` |
| `Z_PRIMARYKEY` = `(1,Note,0,3),(2,Tag,0,3)` | no equivalent |

Mine refuses a native store with
`Existing database is not a Mine CoreData SQLite store; Apple/private or foreign
schemas require explicit migration` and leaves the file byte-identical, so there
is no corruption path, but stores are not interchangeable yet. Evidence:
`work/reference-vm/coredata-oracle-20261115/COMPARISON.json` and
`export/RESULTS/` (native store, schema, Z_PRIMARYKEY, macOS version).

## 12. Native Core Data SQLite (Z*) store support

Mine's SQLite backend now reads, writes and creates the store shape macOS
itself uses, instead of only its own `mine_*` schema.

| native macOS | Mine (after this change) |
|---|---|
| `ZNOTE(Z_PK, Z_ENT, Z_OPT, ZBODY, ZTITLE)` | same columns and types |
| `Z_1TAGS(Z_1NOTES, Z_2TAGS, PRIMARY KEY(...))` + index | same |
| `Z_PRIMARYKEY(Z_ENT, Z_NAME, Z_SUPER, Z_MAX)` | same, PKs allocated by incrementing `Z_MAX` |
| `Z_METADATA(Z_VERSION, Z_UUID, Z_PLIST)` | same; `Z_PLIST` binary plist preserved verbatim on update |
| `Z_MODELCACHE(Z_CONTENT)` | same |

Column naming (`Z` + uppercased attribute/relationship name), the join-table
naming (`Z_<lowEntityNumber><lowSideRelationship>`, columns
`Z_<ownNumber><inverseName>` / `Z_<destNumber><ownName>`), the attribute type
mapping (700 VARCHAR, 900 TIMESTAMP, 1000/1800 BLOB, 500/600 FLOAT, rest
INTEGER) and primary-key allocation all match the native store captured from
the reference VM.

### Verified against a store written by macOS

`work/reference-vm/coredata-oracle-20261115/export/RESULTS/oracle.sqlite` (macOS
26.6.2, 25G83) opened read-only under Mine:

```
metadata type=SQLite uuid=0A81BCEB-4A58-42BE-90B5-05350CF83BE4 keys=10
attached read-only=1
notes=3 titles=Seed 1:body 1,Seed 2:body 2,Seed 3:body 3,
tag-alpha=1
rel Seed 1 tags=1 / rel Seed 2 tags=1 / rel Seed 3 tags=1
```

The file hash is identical before and after (`0a644ed63efcca27`), so the
read-only path does not touch it.

Mine then attached a copy read-write, inserted `Written by Mine` with a `mine`
tag and saved:

```
attached=1 error=-
save=1 error=-
notes=4 titles=Seed 1,Seed 2,Seed 3,Written by Mine,
ZNOTE rows: 1|1|1|Seed 1|body 1 ... 4|1|1|Written by Mine|native store
Z_PRIMARYKEY: 1|Note|0|4   2|Tag|0|4
join rows: 4
```

`Z_UUID` and `Z_PLIST` are unchanged, so the native model-version hashes survive
a Mine write.

### New stores and persistence

Both architectures create a full `Z*` store and persist across runs:
`final notes 5` on the first run, `final notes 7` on the second, on x86_64 and
arm64 alike. The x86_64 build also opens the arm64-written store and lists its
notes and relationships.

### Regression found and fixed

`tokenForNewObjectInEntity:` returned
`[[[NSUUID UUID]UUIDString] autorelease]`: `UUIDString` is already autoreleased,
so the extra autorelease freed the object-ID token at the background context's
pool drain and `mergeChangesFromContextDidSaveNotification:` later messaged a
freed string. Returning the string without the extra autorelease fixes legacy
stores (the same stores also exposed the bug on x86_64).

Evidence: `work/coredata-native-20261116/RESULT.json` with the native store,
Mine's written-back native store, and both Mine-created stores.

### Known limits

- Legacy `mine_*` stores are readable and writable on both x86_64 and arm64
  (verified later; see section 17).

The model-version hash caveat was resolved later: native macOS accepts Mine's
`Z*` stores without `NSStoreModelVersionHashes` and adds the correct hashes on
its first save. See section 16.

## 13. OBJC_TAG_Constant_CFString (136) dispatch on ARM64

The ARM64 Swift stdlib retags a `__cfstring` record as `0b1100...0111`
(`OBJC_TAG_Constant_CFString` = 136, class slot `ext[128]`) when
`_dyld_is_objc_constant()` reports true. Mine's objc4 build left that slot
empty, so `objc_msgSend` loaded a NULL class and faulted at
`ldr x10,[x16,#0x10]` (the `arm64_data_address at 0x10` reports). The earlier
workaround forced `_dyld_is_objc_constant` to false, keeping Swift on the
untagged representation but leaving the tag unimplemented.

### Implementation

`third_party/patches/objc4-constant-string-tag.patch` extends `GetTaggedClass`
in `runtime/Messengers.subproj/objc-msg-arm64.s`:

- recognize the constant encoding (top 16 bits `0xC000`, low 3 bits `111`);
- unbox the payload (`sub #7`, clear the tag bits above the 48-bit address) to
  the `__cfstring` record;
- load the record's real isa and dispatch on its class, for both `objc_msgSend`
  and `objc_msgLookup`.

`src/runtime/swift/mine_swift_platform.c` restores the `__cfstring` section scan
so `_dyld_is_objc_constant` reports true again. The patch is a locked entry in
`third_party/sources.lock.json` with original/patched SHA-256, applied by
`prepare_objc`.

### Evidence

Direct probe (`work/arm64-tag136-20261116/tagprobe.m`) under arm64:

```
record=0x200000004020 constant=1 aligned=1
tagged=0xc000200000004027
length=21
utf8=tagged constant probe
class=NSConstantString
equal=1 hash=15491852238962300019
retain-stable=1
copy-equal=1
```

Regression checks after the change:

- the four `Variants` modes that previously faulted all print
  `mode N ok type=SQLite` under `--arch arm64`;
- the ARM64 SwiftUI + Core Data sample exits 0 with `final notes 5`, and a
  second run on the same store reports `initial notes 5` / `final notes 7`;
- x86_64 sample exit 0; x86_64 and arm64 VLC both start;
- both VLC decodes of the 2 s clip produce the same 67,737,924 bytes
  (`sha256 1999274b2c92bf95a00c...`);
- `ninja` exit 0, `ctest` 43/44 (only the documented `loader_abi` contract).

Evidence: `work/arm64-tag136-20261116/RESULT.json`.

## 14. ARM64 translator benchmark and native edge cache

### Baseline

Deterministic guest binaries (`work/arm64-edge-dispatch-20261116/bench*.c`) run
through the ARM64 translator versus the same programs compiled for x86_64 and
executed by Mine's native x86_64 path:

| workload | x86_64 wall | arm64 wall (before) |
|---|---|---|
| tight dependency loop (`mul`) | 0.10 s | 0.10 s |
| if/else loop (`branch`) | 0.13 s | 0.13 s |
| one call per iteration (`call`) | 0.10 s | **0.69 s** |
| 1 MiB table update (`mem`) | 0.12 s | 0.12 s |

The call benchmark was the outlier: 60,096,191 native dispatcher entries for
20,000,000 calls, i.e. every guest block (caller, callee, continuation)
returned through C++ and was looked up again.

### Optimization: native edge cache

`src/arm64/jit.cpp`, `src/arm64/cpu.cpp`, `src/arm64/cpu.hpp`:

- a 4096-entry direct-mapped table of (guest PC, native code pointer);
- the block epilogue compares the branch target with the entry and jumps
  straight to the next native block, restoring `rsi` from the reserved ranges
  register first (`rsi` is a flags temporary);
- `State.blockStart` identifies the owning block of a guarded load/store miss
  after a chain, and `State.chainBudget` (default 256,
  `MINE_ARM64_CHAIN_BUDGET`) bounds a chain so signals and mapping writers get
  a turn;
- `edges.blocked` disables chaining while an LDXR reservation exists;
- edges are cleared on translation invalidation and code-cache reset;
- `MINE_ARM64_NO_EDGES=1` restores the old dispatcher-only behavior for A/B.

### Measured result (same binary, min/median of 6-7 runs)

| workload | edges off | edges on | speedup |
|---|---|---|---|
| `call` | 0.694 s median | 0.256 s median | **2.71x** |
| `mul` | 0.123 s min | 0.092 s min | 1.32x |
| `branch` | 0.129 s min | 0.119 s min | 1.02x |
| `mem` | 0.124 s min | 0.131 s min | 1.01x |
| mixed suite | 1.743 s median | 1.519 s median | 1.15x |

Native dispatcher entries on the call benchmark fell from **60.1 M to 1.26 M**
(48x fewer). VLC 3.0.24 decoding the 2 s clip now takes ~4.8-5.3 s on arm64
versus ~2.7-3.1 s on x86_64 with identical output: a 49-frame I420 capture is
byte-identical (`sha256 1999274b2c92bf95...`, 67,737,924 bytes).

Correctness: atomic fetch-add plus a raised signal produces the same
`40000007 40000519 1` on both architectures; the ARM64 SwiftUI + Core Data
sample still exits 0 with `final notes 5` and a `Z*` store; `ctest` remains
43/44.

### Instrumentation added

`MINE_TRACE_STALL=1` starts a watchdog that reports, after 6 s without block
progress, each guest thread's program counter, blocking host call, caller LR
and frame-pointer chain. It found the separate ARM64 VLC software-decode
startup deadlock: the main thread is idle in `CFRunLoop`/`dispatch_epoll_wait`
while four workers wait in `pthread_cond` (5/6 runs). That issue is independent
of the edge cache.

Evidence: `work/arm64-edge-dispatch-20261116/RESULT.json`.

## 15. ARM64 VLC software-decode deadlock fixed (lost mutex exclusion)

### Root cause

`runSharedHostCall` runs `_mine_host_arm64_mutex` under the shared execution
lease. On contention the handler writes the `trySharedRetry` sentinel
(`0x7fffffff`) into `State.x[0]` and returns false, so the dispatcher retries
the call under the exclusive lease. But `x0` is also the first argument of the
typed host call: the retried `pthread_mutex_lock` executed
`host_mutex(0x7fffffff, ...)`, which returns 22 (EINVAL) without locking. VLC
ignored the error, its critical sections stopped excluding, and the startup
handshake lost a wakeup: the main thread idled in `CFRunLoop` /
`dispatch_epoll_wait` and worker threads slept in `pthread_cond`.

Reproduced deterministically with a mutex-ownership probe: the worker acquired
the mutex while main still held it (`lr=22`) on ARM64, while x86_64 blocked
correctly.

### Fix

`src/arm64/cpu.cpp`: save `State.x[0]` before a TryShared call and restore it
when the retry sentinel is observed, so the exclusive retry runs with the
original operation/mutex/type arguments. No guest-visible behavior changes for
successful shared calls.

### Software decoder instruction coverage

With locking fixed, `--codec=avcodec` reached ffmpeg's NEON pixel code and
stopped on instructions the translator did not implement. Added generically in
`src/arm64/cpu.cpp`:

- `sli` / `sri` (shift and insert, immediate)
- `uqshrn`, `uqrshrn`, `sqshrn`, `sqrshrn`, `sqshrun`, `sqrshrun`
  (saturating narrow shifts with signed/unsigned source and result)
- `mul` / `mla` / `mls` by indexed element
- vector `bit` / `bif` / `bsl`

The JIT keeps its fast zero-filling shift path and falls back to the
interpreter for the insert/saturating/indexed forms.

### Verification

| check | before | after |
|---|---|---|
| mutex ownership probe | worker entered while main held the lock (`lr=22`) | worker blocks until `main unlocking`, `lr=0` |
| 4-thread / 20,000-round condvar+timedwait stress | arm64 hung | arm64 3/3 `gen=20000 acked=80000`, exit 0 |
| arm64 `--codec=avcodec` decode | 5/6 startup timeouts | **10/10 exit 0** |
| first 3 decoded frames across the 10 runs | n/a | bit-identical (`c3bff8a0e087`, `ca94a014bbcb`, `c9d17b68e6ec`) |
| arm vs x86_64 software decode | n/a | frame 0 byte-identical; frames 0-20 mean absolute difference 0-4.07 (ffmpeg SIMD rounding) |

The yuv vout writes a variable number of displayed frames (about 400-460)
because the software decoder outruns the real-time clock, so file sizes differ
between runs; the decoded pixels for a given media frame are deterministic.

Evidence: `work/arm64-avcodec-deadlock-20261116/RESULT.json`,
`decode10.json`, `mutex2.c`, `sync3.c`. `ctest` remains 43/44 and the ARM64
SwiftUI/Core Data sample still exits 0.

## 16. Native Core Data accepts Mine's Z* stores (hash behaviour extracted)

### Hash behaviour from the reference VM (macOS 26.6.2)

- `NSEntityDescription.versionHash` is exactly the value in
  `NSStoreModelVersionHashes`; the store metadata and the model object agree
  byte for byte.
- A property's `versionHash` is a stable 32-byte digest that depends only on the
  property description, not on the entity name or declaration order. The same
  `title`/`count`/`stamp` attributes produced identical hashes in entities named
  Note, Alpha and Beta.
- An entity hash depends on the entity name, its sorted property hashes, its
  superentity, its `versionHashModifier`, and property-level modifiers.
  Reordering the properties does not change the hash; renaming the entity or
  setting a modifier does.
- `NSStoreModelVersionHashesDigest` is base64 of 64 bytes and
  `NSStoreModelVersionChecksumKey` base64 of 32 bytes; both are regenerated by
  native macOS when it saves.

Probe: `work/reference-vm/coredata-hash-20261116/payload/hash_probe.m` (runs on
the reference VM), output in `evidence/hash-properties.stdout`.

### Decisive interoperability test

A Mine-created `Z*` store with **no** `NSStoreModelVersionHashes` was copied
into the VM and opened by native Core Data with the matching model:

```
metadata type=SQLite uuid=CE9A5933-C3DA-4EEB-9745-05830D534DFD error=-
hashes=0
attach=ok mode=ro error=-
notes=3 titles=Seed 1,Seed 2,Seed 3,
attach=ok mode=rw error=-
save=1
```

After the native save and a WAL checkpoint, `ZNOTE` held four rows (`Seed 1` to
`Seed 3` plus `Native added`) and `Z_PRIMARYKEY.Z_MAX` for Note was 4. macOS
also added `NSStoreModelVersionHashes` (Note `6254449d…`, Tag `b740a6fb…`,
matching the oracle model) and the digest/checksum to `Z_METADATA` while keeping
Mine's store UUID. Mine then read the updated store with all four notes and the
relationships intact.

Conclusion: the private hash algorithm does not need to be reproduced. Native
macOS accepts Mine-created stores, adds the hashes itself on first save, and
Mine preserves native hashes when it updates a native store. Evidence:
`work/reference-vm/coredata-hash-20261116/RESULT.json`,
`evidence/mine-after-native-write.sqlite`.

## 17. ARM64 legacy mine_* stores verified

The earlier arm64 fault on the legacy schema is gone. With the current build:

| test | result |
|---|---|
| arm64 opens an x86-created `mine_*` store | exit 0, `final notes 7`, detail edit + background task succeeded |
| x86 continues after the arm64 write | exit 0, `final notes 9` |
| arm64 creates a `mine_*` store (`MINE_LEGACY_STORE=1`) | exit 0, `final notes 5`, tables `mine_metadata/mine_objects/mine_relationships` |
| arm64 reopens its own store | exit 0, `final notes 7` (persistence) |

The original `arm64_data_address` report was the object-ID token
double-autorelease (now avoided via `tokenForNewObjectInEntity:`) combined with
the shared-lease mutex retry clobbering `x0`. Both are fixed generically.
Evidence: `work/arm64-legacy-store-20261116/RESULT.json`.

## 18. Jianying timeline body drag resolved (gesture, not AppKit)

A fresh investigation with `MINE_TRACE_DRAG=1`/`MINE_TRACE_INPUT=1` shows the app
uses ordinary `mouseDown/mouseDragged/mouseUp`; no `NSDraggingSession` starts
(0 drag-start lines). Body drags commit reliably when the press lands **inside
the clip body**:

| GPU | gesture | before sha | after sha | tracks after |
|---|---|---|---|---|
| NVIDIA | select, then `slowdrag 500 860 -> 500 960` | `853464411825b541` | `eba67880528510e8` | video0 `[0,166666]`, video2 `[166666,2833334]`, text `[1000000,3000000]` |
| Intel | same sequence | `853464411825b541` | `5c730b8e5c52c3e1` | same overlay track layout |

The independent NVIDIA run delivered 33 `mouseDragged` events over 2.32 s and
committed. A horizontal drag on the magnetic main track still returns to its
slot by design; horizontal moves on the resulting overlay track commit
(`166666 -> 1033333`), and a drag onto the text lane commits too.

The earlier "flaky" observation came from pressing at x=600, which is empty
track (the canonical clip spans x≈168..584 at the default zoom), and one drag
during a busy startup that collapsed into a single dispatched motion. Waiting
~5 s after selecting avoids that. No AppKit routing change was needed; only a
trace-only drag counter was added behind `MINE_TRACE_INPUT`.
Evidence: `work/jy-agent-20261116-drag/RESULT.json`, `README.md`, `runs/`,
`screenshots/`; a confirming NVIDIA run is in `/tmp/opencode/jy-verify-nvidia`.

## 19. ARM64 JIT coverage for indexed multiply and shift-insert

The indexed-element `mul/mla/mls` and `sli/sri` instructions added for the
ffmpeg path previously fell back to the interpreter on every occurrence. They
are now emitted natively: `pmullw`/SSE4.1 `pmulld` with `pshuflw`/`pshufd`
lane broadcast and `padd/psub` for the accumulate forms, and masked lane shifts
for `sli`/`sri` (byte-lane forms still fall back).

A NEON intrinsic test (`mul/mla/mls` by element at several indices, `vsli/vsri`
at 1/8/15 and 1/16/31 bits) produces byte-identical results with the JIT and
`MINE_ARM64_JIT=0`.

Decode throughput A/B (raw I420 MB/s, which removes the pacing-dependent frame
count) shows 1.02x for indexed multiply and 1.00x for shift-insert: correctness
and fallback removal are achieved, but this workload is dominated by the
remaining interpreted saturating narrow shifts, output I/O and other NEON work.
Evidence: `work/arm64-jit-neon-20261116/RESULT.json`, `test.c`,
`jit2.out`/`interp2.out`.

## 20. Metal drawable lifetime, texture-pool scoping and fence accounting

The Metal transaction probe now passes with zero failures (three consecutive
runs: 50 transaction checks, 8 submits, 0 fence waits, 0 CPU readbacks, and a
retirement stage with `live=[0,0,0,0,0,0]`; `metal_command_lifecycle` reports 45-51 conditional checks (device-dependent) with zero failures).

Three real defects were fixed:

1. The asynchronous retirement block used the `_layer` ivar, which implicitly
   captured `self`. Every presented drawable therefore survived the transaction
   commit, so weak drawable references stayed non-nil. Retirement now captures
   the layer, texture and producer explicitly and never captures the drawable.
2. The IOSurface-backed texture was retained until GPU completion even when the
   layer had no compositor consumer, extending the IOSurface lifetime past the
   commit. Texture pooling now requires a hosted (`mineIsComposited`) layer
   chain; an offscreen layer releases its texture/surface at commit.
3. Retirement called `mine_metal_command_finish`, whose `vkWaitForFences`
   counted a background drawable wait as a foreground `fence_waits`. Retirement
   now polls the command state published by the backend reaper and keeps the
   completion off the caller's fence accounting.

The pool still recycles composited textures: a Jianying run on NVIDIA performed
910 zero-copy UI imports with 0 CPU copies and reused 330 textures (18 new);
on Intel it performed 345 zero-copy imports and reused 144 textures (16 new).
Both runs still committed the timeline move onto a second video track.
Evidence: `work/metal-transaction-20261116/RESULT.json`.

## 21. ARM64 VLC hardware decode via Vulkan Video

ARM64 VLC 3.0.24 now reaches the same VideoToolbox-to-Vulkan-Video path as the
x86_64 build. With `MINE_TRACE_CGL=1` on the NVIDIA RTX 2050 the log reports:

```
mine: VideoToolbox session decodes H.264 with Vulkan Video on NVIDIA GeForce RTX 2050
      (render node 226:129, coincident decode image output)
```

A two-second decode produced 67,737,924 bytes of I420 on both architectures,
with the same SHA-256 prefix (`1999274b2c92bf95`): the ARM64 and x86_64
hardware-decode outputs are byte-identical.

Six-second raw-output throughput was 28.7-28.9 MB/s on x86_64 and 23.0 MB/s on
ARM64 (1.25x wall). Writing the 200 MB output to `/dev/null` reduces the gap to
about 1.12x, so the remaining difference is mostly output I/O and startup, not
the Vulkan Video decode itself. Evidence:
`work/arm64-vulkan-video-20261116/RESULT.json`.
