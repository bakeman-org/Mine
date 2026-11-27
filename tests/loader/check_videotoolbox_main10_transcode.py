#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify a Vulkan Video P010 picture reaches NVENC through CUDA on both guest ABIs."""

from array import array
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


WIDTH, HEIGHT, FRAMES, FPS = 320, 192, 12, 30
LUMA = WIDTH * HEIGHT
SAMPLES = LUMA * 3 // 2


def source_movies(ffmpeg, directory):
    raw = directory / "source.yuv"
    with raw.open("wb") as output:
        for index in range(FRAMES):
            base = (40 + index * 12) * 4
            y = array("H", [base] * 32 + [base + 3] * 32 + [base + 32] * (WIDTH - 64)) * HEIGHT
            uv = array("H", [361 + index * 12] * (LUMA // 4) + [682 - index * 12] * (LUMA // 4))
            for plane in (y, uv):
                if sys.byteorder == "big":
                    plane.byteswap()
                plane.tofile(output)
    for name, color_range in (("video", "tv"), ("full", "pc")):
        path = directory / f"input-{name}.mp4"
        subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-f", "rawvideo", "-pix_fmt", "yuv420p10le",
                        "-s", f"{WIDTH}x{HEIGHT}", "-r", str(FPS), "-i", raw, "-c:v", "libx265",
                        "-x265-params", "lossless=1:bframes=0:pools=1:frame-threads=1:log-level=error",
                        "-color_range", color_range, "-tag:v", "hvc1", path], check=True, timeout=30)
        yield name, path


def read_stream(ffprobe, path):
    data = subprocess.check_output([ffprobe, "-v", "error", "-select_streams", "v:0", "-show_streams",
        "-show_packets", "-show_entries", "stream=codec_name,codec_tag_string,profile,width,height,pix_fmt,"
        "color_range,color_space,color_transfer,color_primaries:packet=pts_time", "-of", "json", path],
        timeout=15)
    info = json.loads(data)
    return info["streams"][0], info["packets"]


def decode(ffmpeg, path):
    raw = subprocess.check_output([ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", path,
        "-map", "0:v:0", "-an", "-threads", "1", "-fps_mode", "passthrough", "-pix_fmt", "yuv420p10le",
        "-f", "rawvideo", "-"], timeout=20)
    if len(raw) != 2 * SAMPLES * FRAMES:
        raise RuntimeError(f"{path}: unexpected decoded byte count {len(raw)}")
    pixels = array("H", raw)
    if sys.byteorder == "big":
        pixels.byteswap()
    return pixels


def verify(ffmpeg, ffprobe, path, range_name, reference):
    stream, packets = read_stream(ffprobe, path)
    expected = dict(codec_name="hevc", codec_tag_string="hvc1", profile="Main 10", width=WIDTH, height=HEIGHT,
                    pix_fmt="yuv420p10le", color_range="pc" if range_name == "full" else "tv",
                    color_space="bt2020nc", color_transfer="smpte2084", color_primaries="bt2020")
    if any(stream.get(key) != value for key, value in expected.items()):
        raise RuntimeError(f"{path}: incorrect Main10 stream metadata {stream!r}")
    if len(packets) != FRAMES or any(abs(float(p["pts_time"]) - i / FPS) > 0.00005
                                     for i, p in enumerate(packets)):
        raise RuntimeError(f"{path}: incorrect frame count or presentation times")
    actual = decode(ffmpeg, path)
    for i in range(FRAMES):
        start = i * SAMPLES
        # A two-plane copy with the wrong row length or UV offset corrupts this
        # independent luma and chroma comparison even when HEVC is valid.
        for offset, length in ((0, LUMA), (LUMA, LUMA // 4), (LUMA * 5 // 4, LUMA // 4)):
            a = actual[start + offset:start + offset + length]
            b = reference[start + offset:start + offset + length]
            if sum(abs(x - y) for x, y in zip(a, b)) / length > 6:
                raise RuntimeError(f"{path}: frame {i} plane {offset} differs from the source")
        # These luma regions have identical upper eight bits in the fixture.
        def delta(pixels):
            return sum(sum(pixels[start + y * WIDTH + 40:start + y * WIDTH + 56]) -
                       sum(pixels[start + y * WIDTH + 8:start + y * WIDTH + 24])
                       for y in range(12, 48)) / (16 * 36)
        if not 1.5 <= delta(reference) <= 4.5 or not 1.5 <= delta(actual) <= 4.5:
            raise RuntimeError(f"{path}: frame {i} lost the low-bit luma difference")


def has_nvidia_render_node():
    for entry in Path("/sys/class/drm").glob("renderD*"):
        try:
            if ((entry / "device/vendor").read_text().strip() == "0x10de" and
                    os.access(Path("/dev/dri") / entry.name, os.R_OK | os.W_OK)):
                return True
        except OSError:
            pass
    return False


def main():
    mine, runtime, x86_clang, arm_clang, linker = (Path(value).absolute() for value in sys.argv[1:6])
    fixture = Path(sys.argv[6]).absolute() if len(sys.argv) == 7 else None
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe or not has_nvidia_render_node():
        print("Main10 transcode requires FFmpeg and a writable NVIDIA render node")
        return 77
    encoders = subprocess.check_output([ffmpeg, "-hide_banner", "-encoders"], text=True, timeout=10)
    if "hevc_nvenc" not in encoders or (fixture is None and "libx265" not in encoders):
        print("Native HEVC encoder support is unavailable")
        return 77
    capability = subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-f", "lavfi", "-i",
        f"color=size={WIDTH}x{HEIGHT}", "-vf", "format=p010le", "-c:v", "hevc_nvenc", "-profile:v", "main10",
        "-frames:v", "1", "-f", "null", "-"], capture_output=True, text=True, timeout=20)
    if capability.returncode:
        print(f"Native NVENC Main10 capability unavailable: {capability.stderr.strip()}")
        return 77

    environment = dict(os.environ, MINE_VIDEO_ENCODER="nvenc", MINE_METAL_DEVICE_VENDOR="0x10de",
                       MINE_VT_VULKAN_VIDEO="1", MINE_TRACE_CGL="1", MINE_VIDEO_EXPORT_TRACE="1")
    environment.pop("MINE_VAAPI_DEVICE", None)
    with TemporaryDirectory(prefix="mine-main10-nvidia-transcode-") as temporary:
        scratch = Path(temporary)
        guests = {arch: build(clang, linker, root, arch, scratch, "videotoolbox_main10_transcode.m",
                             ("CoreFoundation", "CoreVideo", "CoreMedia", "AVFoundation", "VideoToolbox"),
                             includes=(runtime.parent / "dispatch-source",))
                  for arch, clang, root in (("x86_64", x86_clang, runtime), ("arm64", arm_clang, runtime / "arm64"))}
        if fixture:
            source_stream, _ = read_stream(ffprobe, fixture)
            inputs = [("full" if source_stream.get("color_range") == "pc" else "video", fixture)]
        else:
            inputs = source_movies(ffmpeg, scratch)
        for range_name, video in inputs:
            reference = decode(ffmpeg, video)
            for arch, guest in guests.items():
                output = scratch / f"{arch}-{range_name}.mp4"
                command = [mine, "run", "--arch", arch, "--runtime", runtime, guest, video, output, range_name]
                result = subprocess.run(command, env=environment, text=True, capture_output=True, timeout=30)
                expected_copy = f"copy_commands={FRAMES} planes_copied={FRAMES * 2} plane_clears=0"
                if (result.returncode or " with Vulkan Video " not in result.stderr or
                        expected_copy not in result.stderr or f"{FRAMES} GPU frames, zero CPU" not in result.stdout or
                        "Validation Error" in result.stderr):
                    raise RuntimeError(f"{arch} {range_name} direct transcode failed\n{result.stdout}{result.stderr}")
                verify(ffmpeg, ffprobe, output, range_name, reference)
                print(f"{arch} {range_name}: {FRAMES} NVIDIA Vulkan → CUDA → NVENC Main10 frames, zero CPU transfers",
                      flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
