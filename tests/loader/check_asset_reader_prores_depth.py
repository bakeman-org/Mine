#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare packed ProRes AssetReader output to independently decoded planes."""

from array import array
from fractions import Fraction
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_asset_reader_prores import little_endian, read_words
from check_nsxpc_mach_service import build
from prores_alpha import decode_alpha


FRAMES, FPS = 4, 24
FIXTURES = (
    ("alpha16", 127, 79, 12, 16, "ap4h", False),
    ("alpha16xq", 127, 79, 12, 16, "ap4x", False),
    ("alpha8", 127, 79, 12, 8, "ap4h", False),
    ("opaque444", 127, 79, 12, 0, "ap4h", False),
    ("prores422hq", 128, 80, 10, 0, "apch", False),
    ("prores422hq-tff", 128, 80, 10, 0, "apch", True),
)
PROFILES = {
    "apco": (0, "Proxy"), "apcs": (1, "LT"), "apcn": (2, "Standard"),
    "apch": (3, "HQ"), "ap4h": (4, "4444"), "ap4x": (5, "XQ"),
}


def alpha_source(index, width, height, depth):
    if depth == 8:
        return [(19 * x + 11 * y + 67 * index) & 255
                for y in range(height) for x in range(width)]
    return [(23 * x + 17 * y + 79 * index) & 1023
            for y in range(height) for x in range(width)]


def encode_fixture(ffmpeg, work, name, width, height, bits, alpha, tag, top_field_first):
    source = work / f"{name}.yuv"
    movie = work / f"{name}.mov"
    full_chroma = bits == 12
    chroma_width = width if full_chroma else width // 2
    with source.open("wb") as output:
        for frame in range(FRAMES):
            for span, offset, period, x_step, y_step, t_step in (
                    (width, 84, 830, 7, 11, 37),
                    (chroma_width, 146, 721, 13, 17, 63),
                    (chroma_width, 172, 647, 21, 9, 49)):
                values = array("H", (offset + (x_step * x + y_step * y + t_step * frame) % period
                                      for y in range(height) for x in range(span)))
                output.write(little_endian(values))
            if alpha:
                values = alpha_source(frame, width, height, alpha)
                # Alpha8 uses the top eight bits of the encoder's 10-bit
                # input. Vary the discarded two bits as well.
                if alpha == 8:
                    values = [(value << 2) | (index & 3) for index, value in enumerate(values)]
                output.write(little_endian(array("H", values)))
    pixel_format = "yuva444p10le" if alpha else "yuv444p10le" if full_chroma else "yuv422p10le"
    filters = "setparams=range=limited:color_primaries=bt709:color_trc=bt709:colorspace=bt709"
    field_flags = []
    if top_field_first:
        filters = f"setfield=tff,{filters}"
        field_flags = ["-flags", "+ildct"]
    subprocess.run([
        ffmpeg, "-v", "error", "-nostdin", "-f", "rawvideo", "-pixel_format", pixel_format,
        "-video_size", f"{width}x{height}", "-framerate", str(FPS), "-i", source,
        "-vf", filters, "-c:v", "prores_ks", "-profile:v", str(PROFILES[tag][0]), *field_flags,
        "-alpha_bits", str(alpha), "-threads", "1", "-movflags", "+write_colr",
        "-video_track_timescale", "24000", "-tag:v", tag, movie,
    ], check=True, timeout=25)
    source.unlink()
    return movie


def native_frames(ffmpeg, ffprobe, movie, width, height, bits, alpha, tag, top_field_first):
    full_chroma = bits == 12
    pixel_format = "yuva444p12le" if alpha else "yuv444p12le" if full_chroma else "yuv422p10le"
    depth = 32 if alpha else 24
    expected = {
        "codec_name": "prores", "codec_tag_string": tag,
        "profile": PROFILES[tag][1], "pix_fmt": pixel_format,
        "width": width, "height": height, "color_range": "tv",
        "color_primaries": "bt709", "color_transfer": "bt709", "color_space": "bt709",
    }
    info = json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", "v:0", "-show_streams", "-show_packets",
        "-show_entries", "stream=codec_name,codec_tag_string,profile,pix_fmt,width,height,time_base,"
        "color_range,color_primaries,color_transfer,color_space:packet=pts,dts,duration,pos,size,flags",
        "-of", "json", movie,
    ], timeout=15))
    stream, = info["streams"]
    if any(stream.get(key) != value for key, value in expected.items()):
        raise RuntimeError(f"{movie.name}: unexpected native stream metadata {stream}")
    packets = info["packets"]
    if len(packets) != FRAMES:
        raise RuntimeError(f"{movie.name}: got {len(packets)} packets")
    time_base = Fraction(stream["time_base"])
    movie_bytes = movie.read_bytes()
    description = movie_bytes.find(b"stsd\0\0\0\0\0\0\0\1")
    entry = description + 12
    if (description < 0 or movie_bytes[entry + 4:entry + 8] != expected["codec_tag_string"].encode() or
            int.from_bytes(movie_bytes[entry + 82:entry + 84], "big") != depth):
        raise RuntimeError(f"{movie.name}: expected {depth}-bit MOV sample-entry depth")

    pixels = width * height
    chroma = pixels if full_chroma else pixels // 2
    words_per_frame = pixels + 2 * chroma + (pixels if alpha else 0)
    decoded = read_words(subprocess.check_output([
        ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", movie,
        "-map", "0:v:0", "-pix_fmt", pixel_format, "-threads", "1", "-f", "rawvideo", "-",
    ], timeout=15))
    if len(decoded) != FRAMES * words_per_frame:
        raise RuntimeError(f"{movie.name}: native decoder returned {len(decoded)} sample words")
    for index, packet in enumerate(packets):
        timestamp = Fraction(index, FPS)
        if ("K" not in packet["flags"] or int(packet["pts"]) * time_base != timestamp or
                int(packet["dts"]) * time_base != timestamp or
                int(packet["duration"]) * time_base != Fraction(1, FPS)):
            raise RuntimeError(f"{movie.name} packet {index}: unexpected timing {packet}")
        start = int(packet["pos"])
        data = movie_bytes[start:start + int(packet["size"])]
        if len(data) < 28 or data[4:8] != b"icpf" or (data[25] & 15) != alpha // 8:
            raise RuntimeError(f"{movie.name} packet {index}: unexpected coded alpha depth")
        if (data[20] & 0x0c) != (0x04 if top_field_first else 0):
            raise RuntimeError(f"{movie.name} packet {index}: unexpected coded field order")
        if top_field_first:
            # Both fields must be separate coded pictures within the same packet.
            first = 8 + int.from_bytes(data[8:10], "big")
            first_size = int.from_bytes(data[first + 1:first + 5], "big")
            second = first + first_size
            second_size = int.from_bytes(data[second + 1:second + 5], "big")
            if min(first_size, second_size) < 8 or second + second_size != len(data):
                raise RuntimeError(f"{movie.name} packet {index}: expected two field pictures")
        if alpha == 16:
            opacity = decode_alpha(data)
            if len(opacity) != pixels or len(set(opacity)) < 500 or not any(value & 15 for value in opacity):
                raise RuntimeError(f"{movie.name} packet {index}: alpha fixture lacks high-depth variation")
        elif alpha == 8:
            opacity = [value * 257 for value in alpha_source(index, width, height, alpha)]
        else:
            opacity = [65535] * pixels

        start = index * words_per_frame
        y = decoded[start:start + pixels]
        cb = decoded[start + pixels:start + pixels + chroma]
        cr = decoded[start + pixels + chroma:start + pixels + 2 * chroma]
        if any(sum(bool(value & 3) for value in values) < len(values) // 8 for values in (y, cb, cr)):
            raise RuntimeError(f"{movie.name} frame {index}: native color does not exercise low color bits")
        if alpha:
            native_alpha = decoded[start + pixels + 2 * chroma:start + words_per_frame]
            if any(value != expected >> 4 for value, expected in zip(native_alpha, opacity)):
                raise RuntimeError(f"{movie.name} frame {index}: independent alpha references disagree")
        yield y, cb, cr, opacity


def packed_frame(planes, width, height, bits, mode):
    y, cb, cr, alpha = planes
    shift = 16 - bits
    full_chroma = bits == 12
    if mode == "y416":
        # y416 is little-endian A, Y, Cb, Cr. Duplicate the source's
        # co-sited Cb/Cr for the two output pixels of each 4:2:2 pair.
        if not full_chroma:
            cb = [value for value in cb for _ in range(2)]
            cr = [value for value in cr for _ in range(2)]
        result = array("H")
        for a, luma, u, v in zip(alpha, y, cb, cr):
            result.extend((a, luma << shift, u << shift, v << shift))
        return little_endian(result)

    # v216 macropixels are Cb, Y0, Cr, Y1. Average a 4:4:4 pair in its
    # original bit depth, rounding up at the half-step before left-aligning.
    result = array("H")
    for row in range(height):
        start = row * width
        for column in range(0, width, 2):
            first = start + column
            second = first + (column + 1 < width)
            if full_chroma:
                u = (cb[first] + cb[second] + 1) // 2
                v = (cr[first] + cr[second] + 1) // 2
            else:
                u, v = cb[first // 2], cr[first // 2]
            result.extend((u << shift, y[first] << shift, v << shift, y[second] << shift))
    return little_endian(result)


def build_fixtures(ffmpeg, ffprobe, work):
    for name, width, height, bits, alpha, tag, top_field_first in FIXTURES:
        movie = encode_fixture(ffmpeg, work, name, width, height, bits, alpha, tag, top_field_first)
        planes = list(native_frames(ffmpeg, ffprobe, movie, width, height, bits, alpha, tag, top_field_first))
        expected = {mode: [packed_frame(frame, width, height, bits, mode) for frame in planes]
                    for mode in ("y416", "v216")}
        yield movie, width, height, 32 if alpha else 24, expected


def check_bytes(actual, frames, label):
    expected = b"".join(frames)
    if len(actual) != len(expected):
        raise RuntimeError(f"{label}: guest returned {len(actual)} of {len(expected)} bytes")
    if actual != expected:
        offset = next(index for index, (got, want) in enumerate(zip(actual, expected)) if got != want)
        word = offset & ~1
        frame, within = divmod(word // 2, len(frames[0]) // 2)
        got, want = (int.from_bytes(value[word:word + 2], "little") for value in (actual, expected))
        raise RuntimeError(f"{label}: output frame {frame} word {within} is 0x{got:04x}, expected 0x{want:04x}")


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if (not ffmpeg or not ffprobe or "prores_ks" not in subprocess.check_output(
            [ffmpeg, "-hide_banner", "-encoders"], text=True, timeout=10)):
        print("High-depth ProRes regression requires native ffprobe and ffmpeg with prores_ks")
        return 77
    with TemporaryDirectory(prefix="mine-prores-depth-") as directory:
        work = Path(directory)
        fixtures = list(build_fixtures(ffmpeg, ffprobe, work))
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            image = build(compiler, linker, root, arch, work, "asset_reader_prores_depth.m",
                          ("AVFoundation", "CoreMedia", "CoreVideo", "CoreFoundation"),
                          includes=(runtime.parent / "dispatch-source",))
            for movie, width, height, depth, expected in fixtures:
                for mode, frames in expected.items():
                    for time_range, selected in (("full", frames), ("range", frames[1:3])):
                        label = f"{arch} {movie.stem} {mode} {time_range}"
                        result = subprocess.run([
                            mine, "run", "--arch", arch, "--runtime", runtime, image, movie,
                            mode, str(width), str(height), str(FRAMES), str(depth), time_range,
                        ], capture_output=True, timeout=20)
                        if result.returncode:
                            raise RuntimeError(f"{label}: guest exit {result.returncode}\n"
                                               f"{result.stderr.decode(errors='replace')}")
                        check_bytes(result.stdout, selected, label)
                    print(f"{arch} {movie.stem} {mode}: full and middle two frames match exact packed samples")
    return 0


if __name__ == "__main__":
    sys.exit(main())
