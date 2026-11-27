#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare packed and planar input to the actual H.264 hardware writer on both guest architectures."""

import json
from pathlib import Path
import os
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build
from check_videotoolbox_hevc_encode import render_device


WIDTH, HEIGHT, FRAMES = 318, 182, 18


def providers(ffmpeg):
    inherited = dict(os.environ, MINE_TRACE_VIDEO_ENCODE="1")
    for key in ("MINE_VIDEO_ENCODER", "MINE_METAL_DEVICE_VENDOR", "MINE_VAAPI_DEVICE", "MINE_NVENC_DEVICE"):
        inherited.pop(key, None)
    for backend, vendor in (("vaapi", "0x8086"), ("nvenc", "0x10de")):
        node = render_device(vendor)
        if node is None:
            continue
        arguments = [ffmpeg, "-v", "error", "-nostdin"]
        if backend == "vaapi":
            arguments += ["-vaapi_device", node]
        arguments += ["-f", "lavfi", "-i", f"color=size={WIDTH}x{HEIGHT}:rate=30",
                      "-vf", "format=nv12,hwupload" if backend == "vaapi" else "format=nv12",
                      "-frames:v", "1", "-c:v", f"h264_{backend}"]
        env = dict(inherited, MINE_VIDEO_ENCODER=backend, MINE_METAL_DEVICE_VENDOR=vendor)
        if backend == "vaapi":
            env["MINE_VAAPI_DEVICE"] = str(node)
        else:
            arguments += ["-gpu", "0"]
            env["MINE_NVENC_DEVICE"] = "0"
        reference = subprocess.run([*arguments, "-f", "null", "-"], capture_output=True, text=True, timeout=15)
        if reference.returncode:
            print(f"{backend} unavailable to native ffmpeg: {reference.stderr.strip()}", flush=True)
            continue
        yield backend, env


def decode(ffmpeg, ffprobe, movie, full):
    fields = "codec_name,width,height,nb_frames,color_range,color_space,color_transfer,color_primaries"
    info = json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", "v:0", "-show_entries", f"stream={fields}",
        "-of", "json", movie], timeout=10))["streams"]
    expected = dict(codec_name="h264", width=WIDTH, height=HEIGHT, nb_frames=str(FRAMES),
                    color_range="pc" if full else "tv", color_space="bt709", color_primaries="bt709",
                    color_transfer="iec61966-2-1" if full else "bt709")
    if info != [expected]:
        raise RuntimeError(f"{movie.name}: H.264 stream or color metadata mismatch: {info}")
    pixels = subprocess.check_output([
        ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", movie,
        "-map", "0:v:0", "-threads", "1", "-pix_fmt", "yuvj420p" if full else "yuv420p",
        "-f", "rawvideo", "-"], timeout=15)
    if len(pixels) != WIDTH * HEIGHT * FRAMES * 3 // 2:
        raise RuntimeError(f"{movie.name}: incorrect decoded sample count")
    return pixels


def main():
    mine, runtime, x86_clang, arm_clang, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        print("Packed H.264 regression requires native ffmpeg and ffprobe")
        return 77
    hardware = list(providers(ffmpeg))
    if not hardware:
        print("No usable Intel VAAPI or NVIDIA NVENC H.264 hardware encoder")
        return 77
    with TemporaryDirectory(prefix="mine-packed-avc-") as temporary:
        scratch = Path(temporary)
        for arch, clang, root in (("x86_64", x86_clang, runtime), ("arm64", arm_clang, runtime / "arm64")):
            probe = build(clang, linker, root, arch, scratch, "asset_writer_packed_h264.m",
                          ("CoreFoundation", "CoreVideo", "VideoToolbox", "CoreMedia", "AVFoundation"),
                          includes=(runtime.parent / "dispatch-source",))
            for backend, env in hardware:
                for color_range in ("limited", "full"):
                    frames = []
                    for source in ("packed", "planar"):
                        movie = scratch / f"{arch}-{backend}-{color_range}-{source}.mov"
                        run = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime,
                            probe, source, color_range, movie], env=env, capture_output=True, text=True, timeout=20)
                        signature = f"VT encode {backend.upper()} status=0 frames={FRAMES} packets={FRAMES}"
                        if run.returncode or signature not in run.stderr:
                            raise RuntimeError(f"{movie.name}: actual hardware encode failed\n{run.stdout}{run.stderr}")
                        frames.append(decode(ffmpeg, ffprobe, movie, color_range == "full"))
                    if frames[0] != frames[1]:
                        raise RuntimeError(f"{arch} {backend} {color_range}: packed input changed decoded frames")
                    print(f"{arch} {backend} {color_range}: all {FRAMES} packed and planar frames match, with CICP")


if __name__ == "__main__":
    sys.exit(main())
