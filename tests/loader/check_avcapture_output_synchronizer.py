#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify ordered collections and actual data-output routing without hardware."""

from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    with TemporaryDirectory(prefix="mine-output-sync-") as directory:
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            guest = build(compiler, linker, root, arch, Path(directory), "avcapture_output_synchronizer.m",
                          ("CoreFoundation", "CoreMedia", "CoreVideo", "AVFoundation"),
                          includes=(runtime.parent / "dispatch-source",))
            result = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, guest],
                                    capture_output=True, text=True, timeout=20)
            if result.returncode:
                raise RuntimeError(f"{arch}: synchronizer guest exit {result.returncode}\n{result.stdout}{result.stderr}")
            print(f"{arch}: {result.stdout.strip()}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
