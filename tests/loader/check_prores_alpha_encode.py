#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check native MOV decoding, 12-bit color precision, and every coded alpha bit."""

from fractions import Fraction
import json
from pathlib import Path
import shutil
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build
from prores_alpha import decode_alpha


FRAMES, FPS = 4, 24


def expected_alpha(frame, packed, width, height):
    if packed:
        return [(257 * (x if frame == 3 else x // 8) +
                 997 * (y if frame == 3 else y // 8) + 4999 * frame) & 65535
                for y in range(height) for x in range(width)]
    return [((7 * x + 11 * y + 29 * frame) & 255) * 257
            for y in range(height) for x in range(width)]


def packed_color(plane, frame, x, y):
    base = (1400, 1600, 2800)[plane]
    if frame == 0:
        return base + ((x // 8 + 3 * (y // 8) + plane) & 3)
    if frame == 1:
        residue = 3 if (y if plane == 1 else x) % 8 >= 4 else 0
        return base + (3 - residue if plane == 2 else residue)
    if frame == 2:
        return (3760, 3840, 3840)[plane] if (x // 8 + y // 8 + plane) & 1 else 256
    return (356, 480, 520)[plane] + ((31 + 12 * plane) * x + (47 - 7 * plane) * y + 13) % (
        3100, 2960, 2860)[plane]


def verify_packed_color(movie, raw, frame, width, height):
    pixels = width * height
    for component, name in enumerate(("Y", "Cb", "Cr")):
        offset = (4 * frame + component) * 2 * pixels
        native = struct.unpack_from(f"<{pixels}H", raw, offset)
        expected = [packed_color(component, frame, x, y) for y in range(height) for x in range(width)]
        errors = [abs(got - want) for got, want in zip(native, expected)]
        if frame == 0 and any(errors):
            raise RuntimeError(f"{movie.name}: {name} lost one or more of the four low-bit DC levels "
                               f"(max error {max(errors)})")
        if frame == 1:
            # The high ten bits are identical across each block. Restoring
            # contrast inside it requires encoding low bits in AC, too.
            if component == 1:
                step = native[6 * width + 3] - native[width + 3]
            else:
                step = native[6] - native[1]
            if max(errors) > 1 or (step if component < 2 else -step) < 2:
                raise RuntimeError(f"{movie.name}: {name} did not restore the low-bit AC step "
                                   f"(step {step}, max error {max(errors)})")
        if frame == 2 and max(errors) > 1:
            raise RuntimeError(f"{movie.name}: {name} video-range levels shifted (max error {max(errors)})")
        if frame == 3 and (sum(errors) / pixels > 20 or max(errors) > 260):
            raise RuntimeError(f"{movie.name}: abnormal {name} gradient reconstruction error "
                               f"(mean {sum(errors) / pixels:.2f}, max {max(errors)})")


def verify(ffmpeg, ffprobe, movie, mode, width, height):
    pixels = width * height
    packed = mode.startswith("y416")
    xq = mode == "y416"
    data = json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", "v:0", "-show_packets",
        "-show_streams", "-of", "json", movie,
    ], timeout=15))
    stream, = data["streams"]
    expected = {
        "codec_name": "prores", "codec_tag_string": "ap4x" if xq else "ap4h",
        "profile": "XQ" if xq else "4444", "width": width, "height": height,
        "color_primaries": "bt709", "color_space": "bt709", "color_transfer": "bt709",
        "color_range": "tv",
    }
    if any(stream.get(key) != value for key, value in expected.items()):
        raise RuntimeError(f"{movie.name}: unexpected stream metadata {stream}")
    packets = data["packets"]
    if len(packets) != FRAMES:
        raise RuntimeError(f"{movie.name}: expected {FRAMES} packets, got {len(packets)}")
    raw = subprocess.check_output([
        ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", movie,
        "-map", "0:v", "-pix_fmt", "yuva444p12le", "-threads", "1", "-f", "rawvideo", "-",
    ], timeout=15)
    if len(raw) != 8 * pixels * FRAMES:
        raise RuntimeError(f"{movie.name}: independent decoder returned {len(raw)} bytes")
    base = Fraction(stream["time_base"])
    movie_data = movie.read_bytes()
    for frame, packet in enumerate(packets):
        pts = Fraction(frame, FPS)
        if (int(packet["pts"]) * base != pts or int(packet["dts"]) * base != pts or
                int(packet["duration"]) * base != Fraction(1, FPS) or "K" not in packet["flags"]):
            raise RuntimeError(f"{movie.name}: unexpected packet timing {packet}")
        start = int(packet["pos"])
        expected = expected_alpha(frame, packed, width, height)
        alpha = decode_alpha(movie_data[start:start + int(packet["size"])])
        if alpha != expected:
            raise RuntimeError(f"{movie.name}: frame {frame} lost coded 16-bit alpha")
        offset = (4 * frame + 3) * 2 * pixels
        native = struct.unpack_from(f"<{pixels}H", raw, offset)
        if any(value != want >> 4 for value, want in zip(native, expected)):
            raise RuntimeError(f"{movie.name}: frame {frame} native alpha differs")
        if packed:
            verify_packed_color(movie, raw, frame, width, height)


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        print("Independent FFmpeg and FFprobe are unavailable")
        return 77
    with TemporaryDirectory(prefix="mine-prores-alpha-") as directory:
        scratch = Path(directory)
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            image = build(compiler, linker, root, arch, scratch, "prores_alpha_encode.m",
                          ("AVFoundation", "CoreMedia", "CoreVideo", "CoreFoundation"),
                          includes=(runtime.parent / "dispatch-source",))
            for mode, width, height in (("bgra", 127, 79), ("y416", 127, 79),
                                        ("y416-4444", 127, 79), ("guarded", 15, 3)):
                movie = scratch / f"{arch}-{mode}.mov"
                result = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime,
                                         image, mode, movie], capture_output=True, text=True, timeout=20)
                if result.returncode:
                    raise RuntimeError(f"{arch} {mode} exited {result.returncode}\n{result.stderr}")
                verify(ffmpeg, ffprobe, movie, mode, width, height)
                print(f"{arch} {mode}: {FRAMES} native-decodable frames, {FRAMES * width * height} exact alpha samples")
                if mode.startswith("y416"):
                    print(f"{arch} {mode}: all three native 12-bit color planes preserve DC levels and AC steps")
    return 0


if __name__ == "__main__":
    sys.exit(main())
