#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- verify the ARM64 JIT exclusive path.

"""Verify the ARM64 JIT's fused exclusive read-modify-write path
(single LOCK CMPXCHG pair, zero break_exclusive): every functional result
must hold under single-threaded, contended, byte/half/64-bit and toggle
workloads. The cold-fallback split livelock that used to freeze two workers
with a permanently cold write range is fixed by the interpreter's
reservation-mismatch write-range priming, so the fusion is the default and
MINE_ARM64_NO_FUSED_EXCLUSIVE=1 restores the classic reservation-recording
path, which must also keep passing.

Usage: check_arm64_exclusive_fused.py MINE RUNTIME
The guest probe is compiled at test time with the distribution arm64 clang.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

SOURCE = Path(__file__).resolve().parent / "guest" / "arm64" / "exclusive_fused.c"


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    mine, runtime = (Path(p).resolve() for p in sys.argv[1:3])
    clang = shutil.which("clang")
    if clang is None:
        return 77
    arm64 = runtime / "arm64"
    if not (arm64 / "usr/lib/libSystem.B.dylib").is_file():
        return 77
    # MINE_RUNTIME stays at the x86_64 runtime root: the launcher resolves the
    # arm64/ subdirectory itself for an arm64 guest executable.
    linker = runtime.parents[1] / ".cache/llvm-build/bin/ld64.lld"
    if not linker.is_file():
        return 77
    with tempfile.TemporaryDirectory(prefix="mine-arm64-exclusive-") as directory:
        work = Path(directory)
        resource = subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()
        obj = work / "probe.o"
        subprocess.run([clang, "-target", "arm64-apple-macos11", "-nostdinc",
                        "-I", str(runtime.parents[1] / "sdk/include"),
                        "-isystem", resource + "/include", "-O1",
                        "-c", str(SOURCE), "-o", str(obj)], check=True)
        probe = work / "probe"
        subprocess.run([str(linker), "-arch", "arm64", "-platform_version", "macos", "11.0", "11.0",
                        "-fixup_chains", "-Z", "-syslibroot", str(arm64), str(obj),
                        str(arm64 / "usr/lib/libSystem.B.dylib"), "-o", str(probe)], check=True)
        # Run the whole contended matrix three times on the fused default -- the
        # old cold-start race froze two workers in ~2/8 of runs -- then once on
        # the classic reservation-recording path via the diagnostic kill-switch.
        runs = [(str(mine), "fused"), (str(mine), "fused"), (str(mine), "fused")]
        for command, mode in runs + [(str(mine), "reservation")]:
            environment = dict(os.environ, MINE_RUNTIME=str(runtime))
            if mode == "reservation":
                environment["MINE_ARM64_NO_FUSED_EXCLUSIVE"] = "1"
            run = subprocess.run([command, "run", str(probe)],
                                 capture_output=True, text=True, timeout=120,
                                 env=environment)
            if run.returncode or "EXCLUSIVE_FUSED_OK" not in run.stdout:
                sys.stderr.write(run.stderr)
                raise RuntimeError("exclusive RMW probe failed on the %s path: rc=%d"
                                   % (mode, run.returncode))
        print(json.dumps({"exclusive_rmw_functional": True,
                          "fused_attempts": 3, "reservation_path": True,
                          "output": run.stdout.strip()}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
