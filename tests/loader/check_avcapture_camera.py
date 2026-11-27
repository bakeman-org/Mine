#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify AVFoundation camera capture with an explicitly selected V4L2 loopback."""

import os
from pathlib import Path
import re
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_coremediaio_camera import device_format, send_frames
from check_nsxpc_mach_service import build


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    selected = os.environ.get("MINE_TEST_V4L2_LOOPBACK")
    if not selected:
        print("Set MINE_TEST_V4L2_LOOPBACK to an idle V4L2 loopback device to test AVCaptureSession")
        return 77
    node = Path(selected).resolve(strict=True)
    if not re.fullmatch(r"/dev/video\d+", str(node)) or not os.access(node, os.R_OK | os.W_OK):
        raise RuntimeError("Selected loopback must be a readable, writable /dev/video node")
    geometry = device_format(node)
    if not geometry:
        print("Selected loopback is busy or lacks a supported existing packed-pixel format")
        return 77
    width, height, *_, packed = geometry
    with TemporaryDirectory(prefix="mine-avcapture-camera-") as directory:
        work = Path(directory)
        images = [
            build(compiler, linker, root, arch, work, "avcapture_camera.m",
                  ("CoreFoundation", "CoreMedia", "CoreVideo", "AVFoundation"),
                  includes=(runtime.parent / "dispatch-source",))
            for arch, compiler, root in (("x86_64", x86, runtime),
                                         ("arm64", arm, runtime / "arm64"))
        ]
        with send_frames(node, geometry):
            for image in images:
                result = subprocess.run([mine, "run", "--arch", image.name, "--runtime", runtime,
                                         image, node, str(width), str(height), "yuv" if packed else "bgra"],
                                        capture_output=True, text=True, timeout=25)
                if result.returncode:
                    raise RuntimeError(f"{image.name}: exit {result.returncode}\n{result.stdout}{result.stderr}")
                print(f"{image.name}: {result.stdout.strip()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
