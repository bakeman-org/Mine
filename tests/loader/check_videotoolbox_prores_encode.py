#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Encode through public VideoToolbox and validate the resulting MOV independently."""

from fractions import Fraction
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build
from check_prores_alpha_encode import FRAMES, FPS, verify


PROFILES = {"apco": "Proxy", "apcs": "LT", "apcn": "Standard", "apch": "HQ"}
CASES = (
    ("apco", "v216"), ("apcs", "x422"), ("apcn", "v216"),
    ("apch", "v216"), ("apch", "x422"), ("apch", "bgra"),
    ("ap4h", "bgra"), ("ap4h", "y416"), ("ap4x", "y416"),
)


def verify_422(ffmpeg, ffprobe, movie, tag, mode):
    width, height = 128, 79
    pixels = width * height
    result = json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", "v:0", "-show_packets",
        "-show_streams", "-show_data_hash", "sha256", "-of", "json", movie,
    ], timeout=20))
    stream, = result["streams"]
    expected = {
        "codec_name": "prores", "codec_tag_string": tag, "profile": PROFILES[tag],
        "width": width, "height": height, "pix_fmt": "yuv422p10le",
        "color_range": "tv", "color_primaries": "bt709", "color_transfer": "bt709", "color_space": "bt709",
    }
    if any(stream.get(key) != value for key, value in expected.items()):
        raise RuntimeError(f"{movie.name}: unexpected stream metadata {stream}")
    packets = result["packets"]
    base = Fraction(stream["time_base"])
    if len(packets) != FRAMES:
        raise RuntimeError(f"{movie.name}: expected {FRAMES} compressed packets")
    for i, packet in enumerate(packets):
        if ("K" not in packet["flags"] or int(packet["pts"]) * base != Fraction(i, FPS)
                or int(packet["dts"]) * base != Fraction(i, FPS)
                or int(packet["duration"]) * base != Fraction(1, FPS)):
            raise RuntimeError(f"{movie.name}: incorrect timestamp or frame dependencies {packet}")
    raw = subprocess.check_output([
        ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", movie,
        "-map", "0:v", "-pix_fmt", "yuv422p10le", "-threads", "1", "-f", "rawvideo", "-",
    ], timeout=20)
    if len(raw) != 4 * pixels * FRAMES:
        raise RuntimeError(f"{movie.name}: independent decoder returned {len(raw)} bytes")
    if mode != "bgra":
        chroma = pixels // 2
        for frame in range(FRAMES):
            for component, begin, count in ((0, 0, pixels), (1, pixels, chroma), (2, pixels + chroma, chroma)):
                actual = struct.unpack_from(f"<{count}H", raw, (2 * frame * pixels + begin) * 2)
                if component == 0:
                    source = (120 + x + y + 3 * frame for y in range(height) for x in range(width))
                elif component == 1:
                    source = (320 + 2 * x + y + 2 * frame for y in range(height) for x in range(width // 2))
                else:
                    source = (640 - x - 2 * y - 3 * frame for y in range(height) for x in range(width // 2))
                errors = [abs(got - want) for got, want in zip(actual, source)]
                if max(errors) > 12 or sum(errors) / len(errors) > 3:
                    raise RuntimeError(f"{movie.name}: inaccurate 10-bit channel {component}, "
                                       f"max error {max(errors)}, mean {sum(errors)/len(errors):.3f}")
    return tuple(packet["data_hash"] for packet in packets)


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        print("Independent FFmpeg and FFprobe are unavailable")
        return 77
    with TemporaryDirectory(prefix="mine-vt-prores-encode-") as directory:
        scratch = Path(directory)
        for arch, compiler, slice_path in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            guest = build(compiler, linker, slice_path, arch, scratch, "videotoolbox_prores_encode.m",
                          ("VideoToolbox", "AVFoundation", "CoreFoundation", "CoreMedia", "CoreVideo"),
                          includes=(runtime.parent / "dispatch-source",))
            hashes = {}
            for tag, mode in CASES:
                movie = scratch / f"{arch}-{tag}-{mode}.mov"
                completed = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime,
                                            guest, tag, mode, movie], capture_output=True, text=True, timeout=25)
                if completed.returncode:
                    raise RuntimeError(f"{arch} {tag} {mode}: guest exited {completed.returncode}\n{completed.stderr}")
                if tag in PROFILES:
                    hashes[tag, mode] = verify_422(ffmpeg, ffprobe, movie, tag, mode)
                else:
                    alpha_mode = mode if mode == "bgra" or tag == "ap4x" else "y416-4444"
                    verify(ffmpeg, ffprobe, movie, alpha_mode, 127, 79)
                print(f"{arch} {tag} {mode}: {FRAMES} VideoToolbox frames decoded independently")
            if hashes["apch", "v216"] != hashes["apch", "x422"]:
                raise RuntimeError(f"{arch}: identical packed and biplanar 422 inputs produced different compressed bytes")
    return 0


if __name__ == "__main__":
    sys.exit(main())
