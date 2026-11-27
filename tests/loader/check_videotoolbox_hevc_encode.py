#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise hardware HEVC on both guest ABIs and independently decode the outputs."""

from array import array
from fractions import Fraction
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


WIDTH, HEIGHT, FRAMES, FPS = 320, 192, 12, 30
MASTERING_BYTES = bytes.fromhex("33c286c41d4c0bb884d03e803d1340420098968000000032")
LIGHT_BYTES = bytes.fromhex("01900064")


def render_device(vendor):
    for entry in sorted(Path("/sys/class/drm").glob("renderD*")):
        try:
            if (entry / "device/vendor").read_text().strip() != vendor:
                continue
        except OSError:
            continue
        node = Path("/dev/dri") / entry.name
        if os.access(node, os.R_OK | os.W_OK):
            return node
    return None


def cases(ffmpeg):
    encoders = subprocess.check_output([ffmpeg, "-hide_banner", "-encoders"], text=True, timeout=10)
    inherited = dict(os.environ)
    for key in ("MINE_VIDEO_ENCODER", "MINE_VAAPI_DEVICE", "MINE_NVENC_DEVICE", "MINE_METAL_DEVICE_VENDOR"):
        inherited.pop(key, None)
    for backend, vendor in (("vaapi", "0x8086"), ("nvenc", "0x10de")):
        node = render_device(vendor)
        if node is None:
            print(f"{backend} unavailable: no writable render node for {vendor}", flush=True)
            continue
        profiles = []
        for profile, pixel_format in (("main", "nv12"), ("main10", "p010le")):
            arguments = [ffmpeg, "-v", "error", "-nostdin"]
            if backend == "vaapi":
                arguments += ["-vaapi_device", str(node)]
            arguments += ["-f", "lavfi", "-i", f"color=size={WIDTH}x{HEIGHT}:rate={FPS}",
                          "-vf", "format=" + pixel_format + (",hwupload" if backend == "vaapi" else ""),
                          "-frames:v", "1", "-c:v", "hevc_" + backend, "-profile:v", profile]
            if backend == "nvenc":
                arguments += ["-gpu", "0"]
            if "hevc_" + backend in encoders:
                reference = subprocess.run([*arguments, "-f", "null", "-"], capture_output=True,
                                           text=True, timeout=20)
                if reference.returncode:
                    print(f"{backend} {profile} unavailable to native FFmpeg: {reference.stderr.strip()}", flush=True)
                    continue
            profiles.append(profile)
        if not profiles:
            continue
        env = dict(inherited, MINE_VIDEO_ENCODER=backend, MINE_METAL_DEVICE_VENDOR=vendor)
        if backend == "vaapi":
            env["MINE_VAAPI_DEVICE"] = str(node)
        else:
            env["MINE_NVENC_DEVICE"] = "0"
        yield backend, env, profiles


def verify_hdr10_sei(ffmpeg, ffprobe, path):
    stream = subprocess.check_output([ffmpeg, "-v", "error", "-nostdin", "-i", path,
        "-map", "0:v:0", "-c", "copy", "-bsf:v", "hevc_mp4toannexb", "-f", "hevc", "-"], timeout=15)
    result = subprocess.run([ffprobe, "-v", "error", "-threads", "1", "-f", "hevc",
        "-show_frames", "-of", "json", "-i", "pipe:0"], input=stream, capture_output=True, check=True, timeout=15)
    keys = [frame for frame in json.loads(result.stdout)["frames"] if frame.get("key_frame")]
    expected = {"red_x": 34000, "red_y": 16000, "green_x": 13250, "green_y": 34500,
                "blue_x": 7500, "blue_y": 3000, "white_point_x": 15635, "white_point_y": 16450,
                "max_luminance": 10000000, "min_luminance": 50}
    if not keys:
        raise RuntimeError(f"{path.name}: missing HEVC random access frames")
    for frame in keys:
        side = {item["side_data_type"]: item for item in frame.get("side_data_list", [])}
        mastering = side.get("Mastering display metadata", {})
        light = side.get("Content light level metadata", {})
        if any(key not in mastering or Fraction(mastering[key]) != Fraction(value, 10000 if "luminance" in key else 50000)
               for key, value in expected.items()) or (light.get("max_content"), light.get("max_average")) != (400, 100):
            raise RuntimeError(f"{path.name}: HEVC elementary stream HDR10 metadata differs: {side!r}")


def verify_movie(ffmpeg, ffprobe, path, passthrough, profile):
    main10 = profile == "main10"
    pixel_format = "yuv420p10le" if main10 else "yuv420p"
    result = subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", "v:0", "-show_streams", "-show_packets",
        "-show_entries", "stream=codec_name,codec_tag_string,profile,width,height,pix_fmt,color_range,color_space,"
        "color_transfer,color_primaries:packet=pts_time,flags",
        "-of", "json", path], text=True, timeout=15)
    movie = json.loads(result)
    actual = movie.get("streams", [])
    expected = [{"codec_name": "hevc", "profile": "Main 10" if main10 else "Main", "codec_tag_string": "hvc1",
                 "width": WIDTH, "height": HEIGHT, "pix_fmt": pixel_format}]
    if main10:
        expected[0].update(color_range="tv" if passthrough else "pc", color_space="bt2020nc",
                           color_transfer="smpte2084", color_primaries="bt2020")
    # ffprobe adds disposition and tags to stream records on some versions.
    actual = [{key: track.get(key) for key in expected[0]} for track in actual]
    if actual != expected:
        raise RuntimeError(f"{path.name}: unexpected video stream {actual!r}")
    if main10:
        quicktime = path.suffix == ".mov"
        marker = b"colrnclc" if quicktime else b"colrnclx"
        colors = b"\x00\x09\x00\x10\x00\x09"
        if not quicktime:
            colors += b"\x00" if passthrough else b"\x80"
        container = path.read_bytes()
        if marker + colors not in container:
            raise RuntimeError(f"{path.name}: color information was missing from the video sample entry")
        if b"\x00\x00\x00\x20mdcv" + MASTERING_BYTES not in container or b"\x00\x00\x00\x0cclli" + LIGHT_BYTES not in container:
            raise RuntimeError(f"{path.name}: HDR10 container metadata differs")
        verify_hdr10_sei(ffmpeg, ffprobe, path)
    packets = movie.get("packets", [])
    if len(packets) != FRAMES:
        raise RuntimeError(f"{path.name}: sent {FRAMES} frames, muxed {len(packets)} packets")
    for index, packet in enumerate(packets):
        pts = float(packet["pts_time"])
        if abs(pts - index / FPS) > 0.00005:
            raise RuntimeError(f"{path.name}: packet {index} has wrong PTS {pts}")
    if "K" not in packets[0]["flags"] or (passthrough and "K" not in packets[6]["flags"]):
        raise RuntimeError(f"{path.name}: expected sync samples are absent")

    decoded = subprocess.check_output([
        ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-err_detect", "explode",
        "-i", path, "-map", "0:v:0", "-an", "-threads", "1", "-fps_mode", "passthrough",
        "-pix_fmt", pixel_format, "-f", "rawvideo", "-"], timeout=20)
    luma_size = WIDTH * HEIGHT
    frame_size = luma_size * 3 // 2
    if len(decoded) != frame_size * FRAMES * (2 if main10 else 1):
        raise RuntimeError(f"{path.name}: wrong byte count after full software decode: {len(decoded)}")
    samples = array("H", decoded) if main10 else decoded
    if main10 and sys.byteorder != "little":
        samples.byteswap()
    for index in range(FRAMES):
        start = index * frame_size
        luma_mean = sum(samples[start:start + luma_size]) / luma_size
        scale = 4 if main10 else 1
        if abs(luma_mean - (47 + index * 12) * scale) > 5 * scale:
            raise RuntimeError(f"{path.name}: decoded frame {index} has incorrect luma {luma_mean:.2f}")
        if main10:
            # Both source regions have the same leading eight bits. Their
            # decoded means only separate if low-bit signal survived encoding.
            def region_mean(x):
                return sum(sum(samples[start + y * WIDTH + x:start + y * WIDTH + x + 16])
                           for y in range(12, 48)) / (16 * 36)
            difference = region_mean(40) - region_mean(8)
            if not 1.5 <= difference <= 4.5:
                raise RuntimeError(f"{path.name}: decoded Main10 low-bit signal shrank or shifted: {difference:.2f}")


def main():
    mine, runtime, x86_clang, arm_clang, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        print("HEVC test requires native ffmpeg and ffprobe")
        return 77
    providers = list(cases(ffmpeg))
    if not providers:
        print("No usable Intel VAAPI or NVIDIA NVENC HEVC hardware encoder")
        return 77

    with TemporaryDirectory(prefix="mine-hevc-encode-") as temporary:
        scratch = Path(temporary)
        dispatch_headers = runtime.parent / "dispatch-source"
        for arch, clang, root in (("x86_64", x86_clang, runtime), ("arm64", arm_clang, runtime / "arm64")):
            image = build(clang, linker, root, arch, scratch, "videotoolbox_hevc_encode.m",
                          ("CoreFoundation", "CoreVideo", "VideoToolbox", "CoreMedia", "AVFoundation", "IOSurface"),
                          includes=(dispatch_headers,))
            command = [mine, "run", "--arch", arch, "--runtime", runtime, image]
            disabled = subprocess.run([*command, "disabled"],
                                      env=dict(os.environ, MINE_VIDEO_ENCODER="none"),
                                      text=True, capture_output=True, timeout=15)
            if disabled.returncode:
                raise RuntimeError(f"{arch} disabled-encoder check failed: {disabled.stdout}{disabled.stderr}")
            for backend, env, profiles in providers:
                for profile in profiles:
                    prefix = scratch / f"{arch}-{backend}-{profile}"
                    mov, mp4 = prefix.with_suffix(".mov"), prefix.with_suffix(".mp4")
                    public_video = prefix.with_name(prefix.name + "-public-video.mp4")
                    public_full = prefix.with_name(prefix.name + "-public-full.mp4")
                    arguments = [*command, mov, mp4, "org.mine.hevc." + backend, profile]
                    if profile == "main10":
                        arguments.extend((public_video, public_full))
                    result = subprocess.run(arguments,
                                            env=env, text=True, capture_output=True, timeout=25)
                    if result.returncode:
                        raise RuntimeError(f"{arch} {backend} {profile} failed with status {result.returncode}\n"
                                           f"{result.stdout}{result.stderr}")
                    if backend == "vaapi" and profile == "main10" and env.get("MINE_TEST_MAIN10_VA_TRANSCODE"):
                        confirmation = f"VAAPI Main10 transcode passed with {FRAMES} direct P010 frames and zero uploads"
                        if confirmation not in result.stdout:
                            raise RuntimeError(f"{arch}: direct P010 transcode did not run")
                        print(arch, confirmation, flush=True)
                    verify_movie(ffmpeg, ffprobe, mov, True, profile)
                    verify_movie(ffmpeg, ffprobe, mp4, False, profile)
                    if profile == "main10":
                        verify_movie(ffmpeg, ffprobe, public_video, True, profile)
                        verify_movie(ffmpeg, ffprobe, public_full, False, profile)
                        print(f"{arch} {backend}: public CoreMedia extensions retained HDR10 in both ranges",
                              flush=True)
                    print(f"{arch} {backend}: {FRAMES} {profile} hvc1 frames decoded in each MOV and MP4", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
