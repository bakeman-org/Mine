#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify packed camera samples through a connected preview on both Mach-O ABIs."""

from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    with TemporaryDirectory(prefix="mine-avcapture-preview-") as directory:
        scratch = Path(directory)
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            image = build(compiler, linker, root, arch, scratch, "avcapture_preview.m",
                          ("AVFoundation", "CoreFoundation", "CoreMedia", "CoreVideo",
                           "CoreGraphics", "QuartzCore"), includes=(runtime.parent / "dispatch-source",))
            result = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, image],
                                    capture_output=True, text=True, timeout=15)
            if result.returncode:
                raise RuntimeError(f"{arch}: exit {result.returncode}\n{result.stdout}{result.stderr}")
            print(f"{arch}: {result.stdout.strip()}")


if __name__ == "__main__":
    main()
