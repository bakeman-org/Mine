#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify ARM64 VLC GUI hardware playback in a private 2× Wayland session."""
import argparse
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import plistlib
import re
import subprocess

from screencapturekit_window import ROOT, private_wayland_session


GPU = {
    "intel": ("0x8086", "VAAPI"),
    "nvidia": ("0x10de", "Vulkan Video"),
}


def reference_frames(clip):
    probe = subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-count_frames",
        "-show_entries", "stream=codec_name,nb_read_frames", "-of", "json", clip,
    ], text=True, timeout=30)
    streams = json.loads(probe)["streams"]
    if not streams or streams[0]["codec_name"] != "h264":
        raise RuntimeError("The playback fixture requires an H.264 video stream.")
    frames = int(streams[0]["nb_read_frames"])
    if frames < 1:
        raise RuntimeError("FFprobe did not decode any frames.")
    return frames


def digest(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def playback_profile(env, gpu):
    # Prepare first-launch state in the private profile. Fresh-user consent is a separate UI test.
    preferences = Path(env["XDG_DATA_HOME"]) / "mine/preferences"
    preferences.mkdir(parents=True)
    with (preferences / "org.videolan.vlc.plist").open("wb") as profile:
        plistlib.dump({"VLCFirstRun": datetime.now(timezone.utc).replace(tzinfo=None)}, profile)
    vendor, _ = GPU[gpu]
    selected = dict(env, MINE_TRACE_CGL="1", MINE_GPU_UI="1", MINE_CGL_VULKAN_VIDEO="1",
                    MINE_METAL_DEVICE_VENDOR=vendor)
    selected.pop("MINE_VAAPI_DEVICE", None)
    if gpu == "nvidia":
        selected["__NV_PRIME_RENDER_OFFLOAD"] = "1"
    else:
        selected.pop("__NV_PRIME_RENDER_OFFLOAD", None)
    return selected


def check_playback(text, vendor, backend, frames):
    if "Finished loading macosx interface" not in text:
        raise RuntimeError("VLC did not finish loading its macOS interface.")
    if f"VideoToolbox session decodes H.264 with {backend} on " not in text:
        raise RuntimeError(f"VideoToolbox did not select {backend}.")
    if not re.search(rf"^mine: EGL renderer .*\bvendor={vendor}\b", text, re.MULTILINE):
        raise RuntimeError(f"The guest renderer did not select GPU {vendor}.")
    if backend == "VAAPI":
        node = re.search(r"decodes H.264 with VAAPI on /dev/dri/(renderD\d+)", text)
        if not node or (Path("/sys/class/drm") / node[1] / "device/vendor").read_text().strip() != vendor:
            raise RuntimeError(f"VAAPI did not select a render node owned by GPU {vendor}.")
    if not re.search(r"^mine: CGL Wayland EGL direct .*\bscale=2$", text, re.MULTILINE):
        raise RuntimeError("VLC did not attach a 2× Wayland CGL drawable.")
    presents = re.findall(r"^mine: CGL present direct=(\d) swaps=\d+ readbacks=(\d+) drawable=(\d+x\d+)",
                          text, re.MULTILINE)
    if not presents or any(direct != "1" or readbacks != "0" for direct, readbacks, _ in presents):
        raise RuntimeError("Expected direct CGL presentation with zero CPU readbacks.")
    terminal = re.findall(r"^mine: CGL video point=destroy (.+)$", text, re.MULTILINE)
    states = [{key: int(value) for key, value in re.findall(r"(\w+)=(\d+)", line)} for line in terminal]
    videos = [state for state in states if state["gpu_draws"] > 0]
    if len(videos) != 1 or videos[0]["decoded"] != frames or videos[0]["gpu_draws"] < min(2, frames):
        raise RuntimeError("The GPU video drawable did not cover the complete decoded stream.")
    state = videos[0]
    for key in ("cpu_maps", "cpu_downloads", "cpu_uploads", "fallback_draws",
                "live_frames", "pending_reads", "unsafe_reads", "live_bindings"):
        if state[key] != 0:
            raise RuntimeError(f"Unexpected terminal video counter {key}={state[key]}.")
    return {"backend": backend, "vendor": vendor, "drawable": presents[-1][2],
            "readbacks": 0, "late_picture_warnings": text.count("picture is too late to be displayed"),
            "video_counters": state}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path, help="original ARM64 VLC.app")
    parser.add_argument("--clip", required=True, type=Path, help="short local H.264 fixture")
    parser.add_argument("--gpu", required=True, choices=GPU)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--build", type=Path, default=ROOT / "build")
    parser.add_argument("--timeout", type=int, default=60)
    args = parser.parse_args()
    app, clip = args.app.resolve(strict=True), args.clip.resolve(strict=True)
    build = args.build.resolve(strict=True)
    frames = reference_frames(clip)
    executable = app / "Contents/MacOS/VLC"
    executable_hash = digest(executable)
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    log = output / "vlc.log"
    vendor, backend = GPU[args.gpu]
    with private_wayland_session(output, 2, (1440, 1080)) as env:
        playback_env = playback_profile(env, args.gpu)
        with log.open("w") as stream:
            playback = subprocess.run([build / "bin/mine", "run", "--arch", "arm64", "--runtime",
                build / "runtime", app, "-vv", "--no-media-library", "--no-metadata-network-access",
                "--no-interact", "--no-audio", "--aout=dummy", "--no-osd", "--no-video-title-show",
                "--play-and-exit", clip], env=playback_env, stdout=stream, stderr=stream, timeout=args.timeout)
    if playback.returncode:
        raise RuntimeError(f"VLC exited {playback.returncode}. See {log}.")
    if digest(executable) != executable_hash:
        raise RuntimeError("The original VLC executable changed during the test.")
    result = {"architecture": "arm64", "output_scale": 2, "audio_enabled": False,
              "exit": playback.returncode, "executable_sha256": executable_hash, "reference_frames": frames}
    result.update(check_playback(log.read_text(errors="replace"), vendor, backend, frames))
    report = json.dumps(result, indent=2)
    (output / "result.json").write_text(report + "\n")
    print(report)


if __name__ == "__main__":
    main()
