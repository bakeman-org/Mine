#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check a public Core Image LUT through software and an IOSurface Metal target."""
from pathlib import Path
import os
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    video = os.environ.get("MINE_COREIMAGE_VIDEO_FIXTURE")
    inputs = [("BGRA", [])]
    if video:
        inputs.append(("NV12", [video]))
    with TemporaryDirectory(prefix="mine-coreimage-cube-") as directory:
        for arch, compiler in (("x86_64", x86_clang), ("arm64", arm_clang)):
            guest = runtime if arch == "x86_64" else runtime / "arm64"
            dispatch = runtime.parent / ("dispatch-source" if arch == "x86_64" else
                                         "arm64-objects/dispatch-source-objc")
            image = build(compiler, linker, guest, arch, Path(directory), "coreimage_color_cube.m",
                          ("AVFoundation", "CoreMedia", "CoreImage", "CoreVideo", "CoreGraphics",
                           "CoreFoundation", "Metal"), (dispatch,))
            command = [mine, "run", "--arch", arch, "--runtime", runtime, image]
            software = subprocess.run(command, capture_output=True, text=True, timeout=15, check=False)
            if software.returncode or "software passed" not in software.stdout:
                raise RuntimeError(f"{arch} software: {software.returncode}\n{software.stdout}{software.stderr}")
            for mode, args in inputs:
                gpu = subprocess.run(command + ["gpu", *args], env=dict(os.environ, MINE_TRACE_GPU_UI="1"),
                                     capture_output=True, text=True, timeout=18, check=False)
                if gpu.returncode == 77 and not video and not os.environ.get("MINE_REQUIRE_COREIMAGE_GPU"):
                    print(f"{arch} software passed, Metal device unavailable")
                    break
                if (gpu.returncode or "Validation Error" in gpu.stderr or "IOSurface output passed" not in gpu.stdout or
                        gpu.stderr.count("color cube rendered on GPU") != 2 or
                        gpu.stderr.count("color cube uploaded on GPU") != 1):
                    raise RuntimeError(f"{arch} Metal {mode}: {gpu.returncode}\n{gpu.stdout}{gpu.stderr}")
                print(f"{arch} software and {mode} IOSurface Metal passed")


if __name__ == "__main__":
    main()
