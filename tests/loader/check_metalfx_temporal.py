#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Run independent MetalFX GPU output cases as both Mach-O architectures."""

import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    ready = []
    with TemporaryDirectory(prefix="mine-metalfx-") as scratch:
        env = dict(os.environ, XDG_CACHE_HOME=str(Path(scratch) / "cache"))
        for arch, clang in (("x86_64", x86_clang), ("arm64", arm_clang)):
            build_dir = runtime.parent
            dispatch = build_dir / ("dispatch-source" if arch == "x86_64" else
                                    "arm64-objects/dispatch-source-objc")
            image = build(clang, linker, runtime if arch == "x86_64" else runtime / "arm64",
                          arch, Path(scratch), "metalfx_temporal.m", ("Metal", "MetalFX"), (dispatch,))
            result = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, image],
                                    capture_output=True, text=True, env=env, timeout=25, check=False)
            if result.stderr:
                print(result.stderr, file=sys.stderr, end="")
            if "Validation Error" in result.stderr or result.returncode not in (0, 77):
                raise RuntimeError(f"{arch}: exit {result.returncode}\n{result.stdout}")
            ready.append(result.returncode == 0)
            print(f"{arch}: {result.stdout.strip() or 'GPU capability unavailable'}")
    if any(ready) and not all(ready):
        raise RuntimeError("MetalFX device capability differs between guest architectures")
    return 0 if all(ready) else 77


if __name__ == "__main__":
    raise SystemExit(main())
