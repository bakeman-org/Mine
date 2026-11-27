#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify that AppKit activation controls distributed notification delivery."""
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-appkit-distributed-") as directory:
        scratch = Path(directory)
        for arch, compiler, guest in (("x86_64", x86_clang, runtime), ("arm64", arm_clang, runtime / "arm64")):
            probe = build(compiler, linker, guest, arch, scratch, "appkit_distributed_activity.m", ("AppKit",))
            command = [mine, "run", "--arch", arch, "--runtime", runtime, probe]
            for arguments in ([], ["center-first"]):
                subprocess.run(command + arguments, check=True, timeout=10,
                               env=dict(os.environ, XDG_RUNTIME_DIR=directory))
    print("AppKit activation suspended, coalesced and resumed distributed notifications on both architectures.")


if __name__ == "__main__":
    main()
