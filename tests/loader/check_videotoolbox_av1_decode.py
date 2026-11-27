#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check the actual VT and AVAssetReader hardware AV1 paths against libdav1d."""

from array import array
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build
from check_videotoolbox_hevc_encode import render_device

WIDTH, HEIGHT, FPS, FRAMES = 320, 192, 24, 42
LUMA = WIDTH * HEIGHT


def fixtures(ffmpeg, directory, include_grain):
    scenarios = [(depth, range_name, False) for depth in (8, 10) for range_name in ("video", "full")]
    if include_grain:
        scenarios.append((10, "video", True))
    repeats = 0
    for depth, range_name, grain in scenarios:
        label = f"{depth}-{range_name}" + ("-grain" if grain else "")
        path = directory / f"{label}.mp4"
        planar = "yuv420p10le" if depth == 10 else "yuv420p"
        options = "color-primaries=bt709:transfer-characteristics=bt709"
        if grain:
            options += ":film-grain-test=1"
        subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-f", "lavfi", "-i",
            f"testsrc2=size={WIDTH}x{HEIGHT}:rate={FPS}", "-frames:v", str(FRAMES),
            "-c:v", "libaom-av1", "-threads", "2", "-cpu-used", "6", "-lag-in-frames", "16",
            "-auto-alt-ref", "1", "-crf", "26", "-g", "21", "-pix_fmt", planar,
            "-aom-params", options, "-color_range", "pc" if range_name == "full" else "tv",
            "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", path],
            check=True, timeout=35)
        trace = subprocess.run([ffmpeg, "-v", "info", "-nostdin", "-i", path,
            "-c:v", "copy", "-bsf:v", "trace_headers", "-f", "null", "-"],
            capture_output=True, check=True, timeout=15).stderr
        count = len(re.findall(rb"show_existing_frame[^\n]*= 1(?:\s|$)", trace))
        repeats += count
        if grain and not re.search(rb"apply_grain[^\n]*= 1(?:\s|$)", trace):
            raise RuntimeError("libaom fixture did not encode AV1 film-grain parameters")
        raw = subprocess.check_output([ffmpeg, "-v", "error", "-nostdin", "-c:v", "libdav1d",
            "-threads", "1", "-i", path, "-map", "0:v:0", "-an", "-threads", "1",
            "-fps_mode", "passthrough", "-pix_fmt", planar, "-f", "rawvideo", "-"], timeout=15)
        print(f"fixture {label}: {count} show-existing frames", flush=True)
        yield depth, range_name, grain, path, packed_reference(raw, depth)
    if not repeats:
        raise RuntimeError("libaom fixtures did not exercise AV1 show_existing_frame")


def packed_reference(raw, depth):
    if depth == 10:
        samples = array("H", raw)
        if sys.byteorder != "little":
            samples.byteswap()
        result = array("H", [0]) * len(samples)
    else:
        samples = raw
        result = bytearray(len(raw))
    frame_length = LUMA * 3 // 2
    if len(samples) != FRAMES * frame_length:
        raise RuntimeError("libdav1d output has an unexpected frame size")
    for begin in range(0, len(samples), frame_length):
        end_y = begin + LUMA
        end_u = end_y + LUMA // 4
        end_v = begin + frame_length
        if depth == 10:
            result[begin:end_y] = array("H", (sample << 6 for sample in samples[begin:end_y]))
            result[end_y:end_v:2] = array("H", (sample << 6 for sample in samples[end_y:end_u]))
            result[end_y+1:end_v:2] = array("H", (sample << 6 for sample in samples[end_u:end_v]))
        else:
            result[begin:end_y] = samples[begin:end_y]
            result[end_y:end_v:2] = samples[end_y:end_u]
            result[end_y+1:end_v:2] = samples[end_u:end_v]
    if depth == 10 and sys.byteorder != "little":
        result.byteswap()
    return bytes(result)


def devices():
    intel = render_device("0x8086")
    if intel and shutil.which("vainfo"):
        va = subprocess.run(["vainfo", "--all", "--display", "drm", "--device", intel],
                            capture_output=True, timeout=10).stdout
        attributes = re.search(rb"^VAProfileAV1Profile0/VAEntrypointVLD\n((?:[ \t][^\n]*\n)*)", va, re.MULTILINE)
        if attributes:
            formats = set(re.findall(rb"\bVA_RT_FORMAT_YUV420\w*\b", attributes.group(1)))
            depths = {depth for depth, key in ((8, b"VA_RT_FORMAT_YUV420"), (10, b"VA_RT_FORMAT_YUV420_10"))
                      if key in formats}
            if depths:
                yield "VAAPI", "default", depths, dict(MINE_VAAPI_DEVICE=str(intel), MINE_METAL_DEVICE_VENDOR="0x8086")
    nvidia = render_device("0x10de")
    icd = Path("/usr/share/vulkan/icd.d/nvidia_icd.json")
    if nvidia and icd.is_file() and shutil.which("vulkaninfo"):
        vk = subprocess.run(["vulkaninfo", "--show-video-props"], capture_output=True, timeout=15,
                            env=dict(os.environ, VK_DRIVER_FILES=str(icd))).stdout
        depths = {depth for depth in (8, 10)
                  if f"AV1 Decode (4:2:0 {depth}-bit) Main with film grain support".encode() in vk}
        if depths:
            yield "Vulkan Video", "metal", depths, dict(MINE_VT_VULKAN_VIDEO="1", MINE_METAL_DEVICE_VENDOR="0x10de")


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:6])
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        print("AV1 verification requires native FFmpeg")
        return 77
    for option, name in (("-encoders", "libaom-av1"), ("-decoders", "libdav1d")):
        if name not in subprocess.check_output([ffmpeg, "-hide_banner", option], text=True, timeout=10):
            print(f"AV1 verification requires native {name}")
            return 77
    providers = list(devices())
    if not providers:
        print("No supported Intel VAAPI or NVIDIA Vulkan AV1 hardware provider")
        return 77
    with TemporaryDirectory(prefix="mine-av1-decode-") as directory:
        scratch = Path(directory)
        include_grain = any(provider == "Vulkan Video" and 10 in depths for provider, _, depths, _ in providers)
        movies = list(fixtures(ffmpeg, scratch, include_grain))
        for arch, compiler, guest_runtime in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            probe = build(compiler, linker, guest_runtime, arch, scratch, "videotoolbox_av1_decode.m",
                          ("CoreFoundation", "CoreVideo", "CoreMedia", "AVFoundation", "VideoToolbox"),
                          includes=(runtime.parent / "dispatch-source",))
            for provider, mode, depths, settings in providers:
                environment = dict(os.environ, MINE_TRACE_CGL="1")
                environment.pop("MINE_VAAPI_DEVICE", None)
                environment.update(settings)
                for depth, range_name, grain, path, reference in movies:
                    if depth not in depths or (grain and provider != "Vulkan Video"):
                        continue
                    for api in ("direct", "reader"):
                        context = f"{arch} {provider} {path.stem} {api}"
                        guest = subprocess.run([mine, "run", "--arch", arch, "--runtime", runtime, probe,
                            path, api, str(depth), range_name, mode], capture_output=True, env=environment, timeout=25)
                        trace = guest.stderr.decode(errors="replace")
                        if guest.returncode or f"decodes AV1 with {provider}" not in trace:
                            raise RuntimeError(f"{context}: exit {guest.returncode}\n{trace}")
                        if "Validation Error" in trace:
                            raise RuntimeError(f"{context}: Vulkan validation failed\n{trace}")
                        if guest.stdout != reference:
                            bytes_per_sample = 2 if depth == 10 else 1
                            frame_length = LUMA * 3 // 2 * bytes_per_sample
                            indices = range(0, len(reference), frame_length)
                            offset = next((i for i in indices if guest.stdout[i:i+frame_length] != reference[i:i+frame_length]),
                                          len(reference))
                            raise RuntimeError(f"{context}: expected {len(reference)} bytes, got {len(guest.stdout)}. "
                                               f"First differing frame: {offset // frame_length}\n{trace}")
                        print(f"{context}: {FRAMES} bit-exact frames {hashlib.sha256(reference).hexdigest()[:16]}",
                              flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
