#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify CoreMediaIO against an explicitly selected, idle V4L2 loopback."""

from contextlib import contextmanager
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Event, Thread

from check_nsxpc_mach_service import build


def device_format(node):
    ctl = shutil.which("v4l2-ctl")
    fuser = shutil.which("fuser")
    if not ctl or not fuser:
        return None
    identity = subprocess.check_output([ctl, "-d", node, "-D"], text=True, timeout=5)
    if not re.search(r"Driver name\s*:\s*v4l2 loopback\b", identity):
        raise RuntimeError("Configured CMIO regression device is not a V4L2 loopback")
    if subprocess.run([fuser, "-s", node], timeout=5).returncode == 0:
        return None
    format_info = subprocess.check_output([ctl, "-d", node, "--get-fmt-video-out"], text=True, timeout=5)
    dimensions = re.search(r"Width/Height\s*:\s*(\d+)/(\d+)", format_info)
    fourcc = re.search(r"Pixel Format\s*:\s*'(.{4})'", format_info)
    stride = re.search(r"Bytes per Line\s*:\s*(\d+)", format_info)
    size = re.search(r"Size Image\s*:\s*(\d+)", format_info)
    if not all((dimensions, fourcc, stride, size)) or fourcc[1] not in ("BGR4", "XR24", "AR24", "YUYV", "UYVY"):
        return None
    width, height = map(int, dimensions.groups())
    stride, size = int(stride[1]), int(size[1])
    packed = fourcc[1] in ("YUYV", "UYVY")
    if (not width or not height or width % 4 or stride < width * (2 if packed else 4) or
            not stride * height <= size <= 9 * 1024 * 1024):
        return None
    return width, height, fourcc[1], stride, size, packed


@contextmanager
def send_frames(node, geometry):
    width, height, fourcc, stride, size, packed = geometry
    stop, ready = Event(), Event()
    failure = []

    def produce():
        fd = None
        try:
            # Use the output's existing format and rate; no S_FMT, S_PARM or
            # control changes. A real kernel queue carries all fixture frames.
            fd = os.open(node, os.O_WRONLY | os.O_NONBLOCK)
            phase = 0
            while not stop.is_set():
                if fourcc == "YUYV":
                    left, right = (40 + phase, 90, 40 + phase, 110), (150 + phase, 130, 150 + phase, 150)
                elif fourcc == "UYVY":
                    left, right = (90, 40 + phase, 110, 40 + phase), (130, 150 + phase, 150, 150 + phase)
                else:
                    # X is ignored by BGR4/XR24 and must emerge as opaque BGRA.
                    x = 255 if fourcc == "AR24" else phase
                    left, right = (30 + phase, 70, 110, x), (140 + phase, 180, 220, x)
                row = bytes(left) * (width // (4 if packed else 2)) + bytes(right) * (width // (4 if packed else 2))
                frame = row.ljust(stride, b"\0") * height + bytes(size - stride * height)
                try:
                    if os.write(fd, frame) != size:
                        raise RuntimeError("V4L2 accepted a partial fixture frame")
                except BlockingIOError:
                    stop.wait(.01)
                    continue
                ready.set()
                phase = (phase + 1) % 60
                stop.wait(.027)
        except Exception as error:
            failure.append(error)
            ready.set()
        finally:
            if fd is not None:
                os.close(fd)

    sender = Thread(target=produce, daemon=True)
    sender.start()
    try:
        if not ready.wait(3):
            raise RuntimeError("V4L2 loopback did not consume its first fixture buffer")
        if failure:
            raise failure[0]
        yield
        if failure:
            raise failure[0]
    finally:
        stop.set()
        sender.join(timeout=5)


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    selected = os.environ.get("MINE_TEST_V4L2_LOOPBACK")
    if not selected:
        print("Set MINE_TEST_V4L2_LOOPBACK to an idle V4L2 loopback device to run the camera test")
        return 77
    node = Path(selected).resolve(strict=True)
    if not re.fullmatch(r"/dev/video\d+", str(node)) or not os.access(node, os.R_OK | os.W_OK):
        raise RuntimeError("Selected loopback device must be a readable and writable /dev/video node")
    geometry = device_format(node)
    if not geometry:
        print("Explicit V4L2 loopback is busy or lacks a supported existing packed-pixel format")
        return 77
    width, height, *_, packed = geometry
    with TemporaryDirectory(prefix="mine-cmio-camera-") as directory:
        work = Path(directory)
        guests = [build(compiler, linker, root, arch, work, "coremediaio_camera.m",
                        ("CoreFoundation", "CoreMedia", "CoreVideo", "CoreMediaIO"),
                        includes=(runtime.parent / "dispatch-source",))
                  for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64"))]
        with send_frames(node, geometry):
            for image in guests:
                guest = subprocess.run([mine, "run", "--arch", image.name, "--runtime", runtime, image, node,
                                        str(width), str(height), "yuv" if packed else "bgra"],
                                       capture_output=True, text=True, timeout=20)
                if guest.returncode:
                    raise RuntimeError(f"{image.name}: exit {guest.returncode}\n{guest.stdout}{guest.stderr}")
                print(f"{image.name}: {guest.stdout.strip()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
