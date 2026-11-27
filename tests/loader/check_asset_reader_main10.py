#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare Main10 AVAssetReader file output to a native software decoder."""

from array import array
from fractions import Fraction
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build
from check_videotoolbox_hevc_encode import render_device


WIDTH, HEIGHT, FRAMES, FPS = 320, 192, 12, 30
FRAME_BYTES = WIDTH * HEIGHT * 3
MASTERING = struct.pack(">8H2I", 8500, 39850, 6550, 2300, 35400, 14600, 15635, 16450, 10000000, 50)
LIGHT = struct.pack(">2H", 1050, 350)
MASTERING_OPTIONS = ":master-display=G(8500,39850)B(6550,2300)R(35400,14600)WP(15635,16450)L(10000000,50):max-cll=1050,350"


def add_hdr_sample_entry(source, destination, atoms):
    def box(data, kind, start, end):
        while end - start >= 8:
            size, name = struct.unpack_from(">I4s", data, start)
            if size < 8 or size > end - start:
                break
            if name == kind:
                return start, start + size
            start += size
        raise RuntimeError(f"Fixture box {kind!r} not found")

    def atom(name, body):
        return struct.pack(">I4s", 8 + len(body), name) + body

    data = bytearray(source.read_bytes())
    start, end = 0, len(data)
    chain = []
    for section in (b"moov", b"trak", b"mdia", b"minf", b"stbl", b"stsd", b"hvc1"):
        begin, end = box(data, section, start, end)
        chain.append(begin)
        start = begin + (16 if section == b"stsd" else 8)
    if box(data, b"mdat", 0, len(data))[1] > chain[0]:
        raise RuntimeError("Fixture edits would shift media offsets")
    if atoms:
        body = atom(b"mdcv", MASTERING) + atom(b"clli", LIGHT)
    else:
        begin, end = box(data, b"hvcC", start + 78, end)
        chain.append(begin)
        # Prefix SEI payload types 137 and 144 from the HEVC specification.
        rbsp = bytes((137, 24)) + MASTERING + bytes((144, 4)) + LIGHT + b"\x80"
        nal = bytearray(b"\x4e\x01")
        zeroes = 0
        for byte in rbsp:
            if zeroes >= 2 and byte <= 3:
                nal.append(3)
                zeroes = 0
            nal.append(byte)
            zeroes = zeroes + 1 if byte == 0 else 0
        body = struct.pack(">BHH", 0x80 | 39, 1, len(nal)) + nal
        data[begin + 8 + 22] += 1
    for begin in chain:
        size, = struct.unpack_from(">I", data, begin)
        struct.pack_into(">I", data, begin, size + len(body))
    data[end:end] = body
    destination.write_bytes(data)


def verify_native_hdr(ffprobe, clip, expected):
    first = json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", "v:0", "-read_intervals", "%+#1",
        "-show_frames", "-of", "json", clip], timeout=10))["frames"][0]
    side = {item["side_data_type"]: item for item in first.get("side_data_list", [])}
    display = side.get("Mastering display metadata")
    light = side.get("Content light level metadata")
    if not expected:
        if display or light:
            raise RuntimeError(f"{clip.name}: baseline has unexpected HDR10 metadata")
        return
    coordinates = ("green_x", "green_y", "blue_x", "blue_y", "red_x", "red_y", "white_point_x", "white_point_y")
    if (not display or not light or
        [Fraction(display[key]) * 50000 for key in coordinates] != [8500, 39850, 6550, 2300, 35400, 14600, 15635, 16450] or
        Fraction(display["max_luminance"]) != 1000 or Fraction(display["min_luminance"]) != Fraction(1, 200) or
        (light["max_content"], light["max_average"]) != (1050, 350)):
        raise RuntimeError(f"{clip.name}: independent HDR10 metadata did not match: {side}")


def make_fixtures(ffmpeg, ffprobe, scratch):
    source = scratch / "source.yuv"
    with source.open("wb") as output:
        for frame in range(FRAMES):
            # Vary all ten bits on each plane. Keep samples within video range
            # so both clips can retain the same encoded values and vary signaling.
            for width, height, start, period in ((WIDTH, HEIGHT, 64, 877),
                                                  (WIDTH // 2, HEIGHT // 2, 64, 896),
                                                  (WIDTH // 2, HEIGHT // 2, 128, 736)):
                plane = array("H", (start + (3 * x + 5 * y + 29 * frame) % period
                                    for y in range(height) for x in range(width)))
                if sys.byteorder != "little":
                    plane.byteswap()
                plane.tofile(output)
    metadata = {"profile": "Main 10", "pix_fmt": "yuv420p10le", "color_primaries": "bt2020",
                "color_space": "bt2020nc", "color_transfer": "smpte2084"}
    for full, variant in ((False, "plain"), (True, "plain"), (False, "sample-SEI"),
                          (True, "atoms"), (True, "configuration-SEI")):
        name, color_range = ("full", "pc") if full else ("video", "tv")
        clip = scratch / f"main10-{name}-{variant}.mp4"
        if variant in ("atoms", "configuration-SEI"):
            add_hdr_sample_entry(scratch / "main10-full-plain.mp4", clip, atoms=variant == "atoms")
        else:
            x265 = ("pools=none:frame-threads=1:log-level=error:bframes=0:colorprim=bt2020:"
                    "transfer=smpte2084:colormatrix=bt2020nc:range=" + ("full" if full else "limited"))
            if variant == "sample-SEI":
                x265 += MASTERING_OPTIONS
            subprocess.run([
                ffmpeg, "-v", "error", "-nostdin", "-f", "rawvideo", "-pixel_format", "yuv420p10le",
                "-video_size", f"{WIDTH}x{HEIGHT}", "-framerate", str(FPS), "-i", source,
                "-c:v", "libx265", "-profile:v", "main10", "-x265-params", x265,
                "-color_range", color_range, "-color_primaries", "bt2020", "-colorspace", "bt2020nc",
                "-color_trc", "smpte2084", "-tag:v", "hvc1", clip], check=True, timeout=35)
        headers = json.loads(subprocess.check_output([
            ffprobe, "-v", "error", "-select_streams", "v:0", "-show_entries",
            "stream=profile,pix_fmt,color_primaries,color_space,color_transfer,color_range",
            "-of", "json", clip], timeout=10))
        decoded_metadata = {key: headers["streams"][0].get(key) for key in (*metadata, "color_range")}
        if decoded_metadata != dict(metadata, color_range=color_range):
            raise RuntimeError(f"Unexpected fixture metadata for {clip.name}: {headers}")
        verify_native_hdr(ffprobe, clip, variant != "plain")
        expected = subprocess.check_output([
            ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", clip,
            "-map", "0:v:0", "-pix_fmt", "p010le", "-threads", "1", "-f", "rawvideo", "-"],
            timeout=15)
        if len(expected) != FRAMES * FRAME_BYTES:
            raise RuntimeError(f"{clip.name}: native P010 reference decoded {len(expected)} bytes")
        yield name, variant, clip, expected


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        print("AVAssetReader Main10 requires native ffmpeg and ffprobe")
        return 77
    if "libx265" not in subprocess.check_output([ffmpeg, "-hide_banner", "-encoders"], text=True, timeout=10):
        print("AVAssetReader Main10 requires native libx265 to create independent fixtures")
        return 77
    providers = [("Intel VAAPI", "0x8086", "default"), ("NVIDIA Vulkan", "0x10de", "metal")]
    devices = []
    for provider, vendor, mode in providers:
        node = render_device(vendor)
        if node:
            devices.append((provider, vendor, mode, node))
        else:
            print(f"{provider} unavailable: no writable render node")
    if not devices:
        return 77

    with TemporaryDirectory(prefix="mine-avassetreader-main10-") as directory:
        scratch = Path(directory)
        movies = list(make_fixtures(ffmpeg, ffprobe, scratch))
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            probe = build(compiler, linker, root, arch, scratch, "asset_reader_main10.m",
                          ("CoreFoundation", "CoreVideo", "CoreMedia", "AVFoundation"),
                          includes=(runtime.parent / "dispatch-source",))
            for provider, vendor, mode, node in devices:
                env = dict(os.environ, MINE_METAL_DEVICE_VENDOR=vendor)
                if mode == "metal":
                    env.pop("MINE_VAAPI_DEVICE", None)  # A forced VA node disables Vulkan Video.
                    env["MINE_VT_VULKAN_VIDEO"] = "1"
                else:
                    env["MINE_VAAPI_DEVICE"] = str(node)
                for name, variant, clip, expected in movies:
                    candidate = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, probe,
                                                clip, name, mode, "plain" if variant=="plain" else "hdr"],
                                               capture_output=True, env=env, timeout=20)
                    context = f"{arch} {provider} {name} {variant}"
                    if candidate.returncode:
                        raise RuntimeError(f"{context}: exit {candidate.returncode}\n{candidate.stderr.decode(errors='replace')}")
                    if candidate.stdout != expected:
                        for frame in range(FRAMES):
                            start, end = frame * FRAME_BYTES, (frame + 1) * FRAME_BYTES
                            if candidate.stdout[start:end] != expected[start:end]:
                                raise RuntimeError(f"{context}: pixel mismatch at frame {frame}, "
                                                   f"actual total {len(candidate.stdout)} bytes")
                        raise RuntimeError(f"{context}: unexpected extra pixel data")
                    digest = hashlib.sha256(candidate.stdout).hexdigest()[:16]
                    print(f"{context}: {FRAMES} bit-exact P010 frames, BT.2020/PQ and PTS verified ({digest})", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
