#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check the Core Image convolution and morphology filters in software and on Metal."""
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    video = os.environ.get("MINE_COREIMAGE_VIDEO_FIXTURE")
    sources = [("BGRA", [])] + ([("NV12", [video])] if video else [])
    with TemporaryDirectory(prefix="mine-coreimage-convolution-") as directory:
        for arch, compiler in (("x86_64", x86_clang), ("arm64", arm_clang)):
            guest = runtime if arch == "x86_64" else runtime / "arm64"
            dispatch = runtime.parent / ("dispatch-source" if arch == "x86_64" else
                                         "arm64-objects/dispatch-source-objc")
            image = build(compiler, linker, guest, arch, Path(directory), "coreimage_convolution.m",
                          ("AVFoundation", "CoreMedia", "CoreImage", "CoreVideo", "CoreGraphics", "CoreFoundation",
                           "IOSurface", "Metal"), (dispatch,))
            command = [mine, "run", "--arch", arch, "--runtime", runtime, image]
            software = subprocess.run(command, capture_output=True, text=True, timeout=15)
            if software.returncode or software.stdout.count("scalar oracle passed") != 2:
                raise RuntimeError(f"{arch} software: {software.returncode}\n{software.stdout}{software.stderr}")
            for mode, args in sources:
                result = subprocess.run(command + ["gpu", *args], capture_output=True, text=True, timeout=24,
                                        env=dict(os.environ, MINE_TRACE_GPU_UI="1"))
                if result.returncode == 77 and not video and not os.environ.get("MINE_REQUIRE_COREIMAGE_GPU"):
                    print(f"{arch}: software oracle passed, Metal device unavailable")
                    break
                if (result.returncode or result.stdout.count(f"{mode} Metal passed") != 2 or
                        "Mine graphics validation:" in result.stderr or "Validation Error" in result.stderr or
                        result.stderr.count("morphology rendered on GPU") != 6 or
                        result.stderr.count("convolution rendered on GPU") != (11 if mode == "BGRA" else 10)):
                    raise RuntimeError(f"{arch} Metal {mode}: {result.returncode}\n{result.stdout}{result.stderr}")
                print(f"{arch}: scalar oracle and {mode} Metal passed ten convolution and five morphology filters")


if __name__ == "__main__":
    main()
