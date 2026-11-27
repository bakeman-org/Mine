#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify live and retired window lookup in both AppKit runtimes."""
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-window-lookups-") as directory:
        scratch = Path(directory)
        for arch, compiler, guest in (("x86_64", x86_clang, runtime), ("arm64", arm_clang, runtime / "arm64")):
            probe = build(compiler, linker, guest, arch, scratch, "appkit_window_lookup.m", ("AppKit",))
            result = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, probe],
                                    capture_output=True, text=True, timeout=15)
            if result.returncode or "window lookup:" not in result.stdout:
                raise RuntimeError(f"{arch}: {result.returncode}\n{result.stdout}{result.stderr}")
            print(arch, result.stdout.strip())


if __name__ == "__main__":
    main()
