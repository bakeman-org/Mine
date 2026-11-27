#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare public VideoToolbox ProRes decode with native FFmpeg and coded alpha."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_asset_reader_prores_depth import FIXTURES, check_bytes, encode_fixture, native_frames, packed_frame
from check_nsxpc_mach_service import build


ADDITIONAL_PROFILES = (
    ("prores422proxy", 128, 80, 10, 0, "apco", False),
    ("prores422lt", 128, 80, 10, 0, "apcs", False),
    ("prores422", 128, 80, 10, 0, "apcn", False),
)


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if (not ffmpeg or not ffprobe or "prores_ks" not in subprocess.check_output(
            [ffmpeg, "-hide_banner", "-encoders"], text=True, timeout=10)):
        print("VideoToolbox ProRes regression requires native ffprobe and ffmpeg with prores_ks")
        return 77
    with TemporaryDirectory(prefix="mine-vt-prores-decode-") as directory:
        work = Path(directory)
        environment = dict(os.environ, MINE_VAAPI_DEVICE=str(work / "no-render-device"))
        guests = [(arch, build(compiler, linker, root, arch, work, "videotoolbox_prores_decode.m",
                              ("AVFoundation", "CoreMedia", "CoreVideo", "CoreFoundation", "VideoToolbox"),
                              includes=(runtime.parent / "dispatch-source",)))
                  for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64"))]
        for fixture in FIXTURES + ADDITIONAL_PROFILES:
            _, width, height, bits, alpha, tag, interlaced = fixture
            movie = encode_fixture(ffmpeg, work, *fixture)
            planes = list(native_frames(ffmpeg, ffprobe, movie, width, height, bits, alpha, tag, interlaced))
            preferred, alternate = ("y416", "v216") if bits == 12 else ("v216", "y416")
            for mode, selection in ((preferred, "default"), (alternate, "requested")):
                expected = [packed_frame(frame, width, height, bits, mode) for frame in planes]
                for arch, guest in guests:
                    label = f"{arch} {movie.stem} {mode} ({selection})"
                    result = subprocess.run([
                        mine, "run", "--arch", arch, "--runtime", runtime, guest,
                        movie, mode, selection, str(width), str(height),
                        "fields" if interlaced else "progressive",
                    ], capture_output=True, env=environment, timeout=20)
                    if result.returncode:
                        raise RuntimeError(f"{label}: guest exit {result.returncode}\n"
                                           f"{result.stderr.decode(errors='replace')}")
                    check_bytes(result.stdout, expected, label)
                    print(f"{label}: matched every packed color and alpha sample")
    return 0


if __name__ == "__main__":
    sys.exit(main())
