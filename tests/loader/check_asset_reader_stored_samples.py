#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare stored MOV/MP4 sample bytes and decode order to independent FFprobe."""

from fractions import Fraction
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def expected_packets(ffprobe, movie, track):
    info = json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", "v:0" if track == "video" else "a:0",
        "-show_packets", "-show_streams", "-of", "json", movie,
    ], timeout=15))
    stream, = info["streams"]
    time_base = Fraction(stream["time_base"])
    source = movie.read_bytes()
    expected = []
    for packet in info["packets"]:
        pts, dts, duration = (int(packet[key]) * time_base for key in ("pts", "dts", "duration"))
        start, size = int(packet["pos"]), int(packet["size"])
        if pts >= 0:
            expected.append(((size, pts, dts, duration, int("K" in packet["flags"])),
                             source[start:start + size]))
    if not expected:
        raise RuntimeError(f"{track} fixture has no deliverable packets")
    if track == "video" and not any(a[0][1] > b[0][1] for a, b in zip(expected, expected[1:])):
        raise RuntimeError("video fixture lacks differing presentation and decode order")
    return expected


def check_guest(mine, runtime, scratch, image, arch, movie, track, mode, expected):
    payload = scratch / f"{arch}-{track}-{mode}.bin"
    result = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime,
                             image, movie, track, mode, payload], capture_output=True, text=True, timeout=20)
    if result.returncode:
        raise RuntimeError(f"{arch} {track} {mode} exited {result.returncode}\n{result.stderr}")
    actual = []
    for line in result.stdout.splitlines():
        size, pts, pts_scale, dts, dts_scale, duration, duration_scale, key = map(int, line.split())
        actual.append((size, Fraction(pts, pts_scale), Fraction(dts, dts_scale),
                       Fraction(duration, duration_scale), key))
    wanted = [metadata for metadata, _ in expected]
    if actual != wanted:
        raise RuntimeError(f"{arch} {track} {mode} timing or dependencies differ\nactual {actual}\nexpected {wanted}")
    if payload.read_bytes() != b"".join(data for _, data in expected):
        raise RuntimeError(f"{arch} {track} {mode} compressed sample bytes differ")
    print(f"{arch} {track} {mode}: {len(wanted)} byte-identical packets in decode order")


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        print("Independent FFmpeg and FFprobe are unavailable")
        return 77
    encoders = subprocess.check_output([ffmpeg, "-v", "error", "-encoders"], text=True, timeout=15)
    if " libx264 " not in encoders or " aac " not in encoders:
        print("Independent H.264 and AAC encoders are unavailable")
        return 77
    with TemporaryDirectory(prefix="mine-stored-samples-") as directory:
        scratch = Path(directory)
        movie = scratch / "reordered-av.mp4"
        subprocess.run([
            ffmpeg, "-v", "error", "-nostdin", "-f", "lavfi", "-i",
            "testsrc2=size=128x96:rate=15:duration=0.8", "-f", "lavfi", "-i",
            "sine=frequency=357:sample_rate=48000:duration=0.8",
            "-vf", "setparams=range=limited:color_primaries=smpte432:color_trc=bt2020-10:colorspace=bt470bg",
            "-c:v", "libx264", "-threads", "1",
            "-bf", "3", "-x264-params", "b-adapt=0", "-g", "12", "-pix_fmt", "yuv420p",
            "-color_primaries", "smpte432", "-color_trc", "bt2020-10", "-colorspace", "bt470bg",
            "-color_range", "tv",
            "-c:a", "aac", "-movflags", "+faststart+write_colr", movie,
        ], check=True, timeout=20)
        video = expected_packets(ffprobe, movie, "video")
        audio = expected_packets(ffprobe, movie, "audio")
        ranges = [packet for packet in video
                  if 0 <= packet[0][1] < Fraction(3, 15) or Fraction(4, 15) <= packet[0][1] < Fraction(8, 15)]
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            image = build(compiler, linker, root, arch, scratch, "asset_reader_stored_samples.m",
                          ("AVFoundation", "CoreMedia", "CoreFoundation"),
                          includes=(runtime.parent / "dispatch-source",))
            for track, mode, expected in (("video", "all", video), ("audio", "all", audio),
                                          ("video", "ranges", ranges)):
                check_guest(mine, runtime, scratch, image, arch, movie, track, mode, expected)
    return 0


if __name__ == "__main__":
    sys.exit(main())
