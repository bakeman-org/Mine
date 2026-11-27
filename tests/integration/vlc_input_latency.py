#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Measure original VLC pointer input and independently verify the visible result."""

import argparse
import json
import os
from pathlib import Path
import re
import statistics
import subprocess
import time

import numpy as np
from PIL import Image

from input_presentation import (compile_input, first_input_frame, owned_process, presentations,
                                private_input, screenshot)
from screencapturekit_window import ROOT, private_wayland_session
from vlc_wayland import GPU, digest, playback_profile


SCALE = 2
OUTPUT = (1440, 1080)
SLIDER = (187, 527, 522)
PAUSE = (56, 522)
SAMPLE = (54, 96)
LEFT_DOWN, LEFT_UP, LEFT_DRAGGED = 1, 2, 6


class Reference:
    def __init__(self, clip):
        streams = subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
            "-show_entries", "stream=codec_name,width,height,duration:frame=best_effort_timestamp_time",
            "-show_frames", "-of", "json", clip], text=True, timeout=25)
        data = json.loads(streams)
        stream = data["streams"][0]
        self.duration = float(stream["duration"])
        if stream["codec_name"] != "h264" or not 12 <= self.duration <= 60:
            raise RuntimeError("Use a distinctively changing, 12–60 second H.264 clip.")
        self.width, self.height = int(stream["width"]), int(stream["height"])
        self.times = np.array([float(row["best_effort_timestamp_time"]) for row in data["frames"]])
        samples = subprocess.check_output(["ffmpeg", "-v", "error", "-i", clip, "-map", "0:v:0",
            "-vf", f"scale={SAMPLE[0]}:{SAMPLE[1]}:flags=area,format=gray", "-fps_mode", "passthrough",
            "-f", "rawvideo", "-pix_fmt", "gray", "-"], timeout=25)
        values = np.frombuffer(samples, dtype=np.uint8).reshape(-1, SAMPLE[0] * SAMPLE[1]).astype(np.float32)
        if len(values) != len(self.times) or not len(values):
            raise RuntimeError("Could not build a timestamped reference for every decoded frame.")
        self.frames = self.normalize(values)

    @staticmethod
    def normalize(values):
        values -= values.mean(axis=-1, keepdims=True)
        lengths = np.linalg.norm(values, axis=-1, keepdims=True)
        return values / np.maximum(lengths, 1)

    def identify(self, path, viewport):
        x, y, width, height = viewport
        factor = min(width / self.width, height / self.height)
        vw, vh = self.width * factor, self.height * factor
        x, y = x + (width - vw) / 2, y + (height - vh) / 2
        with Image.open(path) as image:
            if image.size != OUTPUT:
                raise RuntimeError(f"Expected native resolution {OUTPUT}, obtained {image.size}.")
            bounds = tuple(round(value * SCALE) for value in (x, y, x + vw, y + vh))
            region = image.crop(bounds).convert("L").resize(SAMPLE, Image.Resampling.BOX)
            vector = self.normalize(np.asarray(region, dtype=np.float32).ravel().copy())
        scores = self.frames @ vector
        winner = int(np.argmax(scores))
        return {"frame": winner, "source_seconds": float(self.times[winner]),
                "correlation": float(scores[winner])}


def text_of(log):
    return log.read_text(errors="replace")


def stage_frame(args, label, env, viewport, *, target=None):
    deadline = time.monotonic() + args.observe_timeout
    attempts = []
    while True:
        path = args.case / f"{label}-{len(attempts)}.png"
        shot = screenshot(args.build / "bin/mine-wayland-capture", path, env)
        if shot["output"]["scale"] != SCALE:
            raise RuntimeError(f"Expected KWin output scale {SCALE} in {path}.")
        shot.update(args.reference.identify(path, viewport))
        attempts.append(shot)
        if shot["correlation"] >= .98 and (target is None or target(shot["source_seconds"])):
            return attempts
        if time.monotonic() >= deadline:
            raise RuntimeError(f"{label} did not show the expected source frame. See {args.case}.")
        time.sleep(.06)


def icon_mask(path):
    with Image.open(path) as image:
        x, y = PAUSE
        pixels = np.asarray(image.convert("L").crop(((x - 5) * SCALE, (y - 5) * SCALE,
                                                    (x + 5) * SCALE, (y + 5) * SCALE)))
    return pixels < 125


def observe(args, env, send, guest, log):
    ready = re.compile(r"^mine: CGL Wayland EGL direct window=(\d+) rect=(\d+),(\d+) (\d+)x(\d+) scale=2$",
                       re.MULTILINE)
    deadline = time.monotonic() + args.start_timeout
    while not (window := ready.search(text_of(log))):
        if guest.poll() is not None or time.monotonic() >= deadline:
            raise RuntimeError(f"VLC did not create a 2× video surface. See {log}.")
        time.sleep(.05)
    window_id, *viewport = map(int, window.groups())

    origin, end, y = SLIDER
    seek, drag = [round(origin + (end - origin) * percentage) for percentage in (.34, .60)]
    duration = args.reference.duration
    initial = stage_frame(args, "initial", env, viewport, target=lambda second: second < duration * .2)
    phases = []

    def action(stage, command, event_type=None):
        row = send(command)
        if event_type is not None:
            phases.append((stage, row, event_type))
        return row

    def target_at(x):
        expected = duration * (x - origin) / (end - origin)
        return lambda seconds: expected - .95 <= seconds <= expected + 2.0

    action("seek", f"move {seek} {y}")
    time.sleep(.1)
    action("seek-press", "button 1", LEFT_DOWN)
    time.sleep(.13)
    action("seek-release", "button 0", LEFT_UP)
    sought = stage_frame(args, "seek", env, viewport, target=target_at(seek))
    action("drag-press", "button 1", LEFT_DOWN)
    time.sleep(.14)
    action("drag-move", f"move {drag} {y}", LEFT_DRAGGED)
    dragged = stage_frame(args, "drag-held", env, viewport, target=target_at(drag))
    action("drag-release", "button 0", LEFT_UP)
    action("pause", f"move {PAUSE[0]} {PAUSE[1]}")
    time.sleep(.1)
    before = stage_frame(args, "playing", env, viewport, target=target_at(drag))

    def toggle(stage):
        offset = log.stat().st_size
        action(stage + "-press", "button 1", LEFT_DOWN)
        time.sleep(.13)
        action(stage + "-release", "button 0", LEFT_UP)
        deadline = time.monotonic() + args.observe_timeout
        while True:
            with log.open("r", errors="replace") as stream:
                stream.seek(offset)
                state = re.search(r"main decoder debug: toggling (resume|pause)", stream.read())
            if state:
                # VLC 3.0.24 prints "resume" when the new paused flag is true.
                # Verify against the visible control and the frozen image below.
                return state[1] == "resume"
            if guest.poll() is not None or time.monotonic() >= deadline:
                raise RuntimeError(f"VLC did not acknowledge playback control. See {log}.")
            time.sleep(.01)

    if not toggle("toggle"):
        before = stage_frame(args, "resumed", env, viewport)
        if not toggle("pause"):
            raise RuntimeError(f"VLC did not pause on the second click. See {log}.")
    else:
        phases[-2:] = [("pause" + stage[len("toggle"):], request, kind)
                      for stage, request, kind in phases[-2:]]
    time.sleep(.15)
    paused = stage_frame(args, "paused", env, viewport)
    time.sleep(.35)
    still = stage_frame(args, "still-paused", env, viewport)
    playing_icon = icon_mask(args.case / before[-1]["path"])
    paused_icon = icon_mask(args.case / paused[-1]["path"])
    if not np.any(playing_icon ^ paused_icon) or paused[-1]["frame"] != still[-1]["frame"]:
        raise RuntimeError(f"VLC pause did not change the playback button and freeze video. See {args.case}.")

    raw = text_of(log)
    rows = [row for row in presentations(raw, "input-present") if row["window"] == window_id]
    video = [row for row in presentations(raw, "video-present") if row["window"] == window_id]
    if not video:
        raise RuntimeError("No video compositor presentation feedback. Rebuild Mine with presentation-time support.")
    results = {stage: dict(request, first_surface=first_input_frame(rows, request, kind))
               for stage, request, kind in phases}
    for name, stage, samples in (("seek", "seek-press", sought), ("drag", "drag-move", dragged),
                                 ("pause", "pause-release", paused)):
        request = results[stage]["request_ns"]
        screenshot_end = samples[-1]["capture_return_ns"]
        results[name] = {"screen_checks": samples,
                         "observed_correct_pixels_within_ms": (screenshot_end - request) / 1e6,
                         "video_feedback_before_capture": [row for row in video if
                             request <= row["submit_ns"] <= row["present_ns"] <= screenshot_end]}
        if name != "pause" and len(samples) > 1:
            results[name]["previous_nonmatching_capture_requested_ms"] = (
                samples[-2]["capture_request_ns"] - request) / 1e6
    if before[-1]["source_seconds"] <= sought[-1]["source_seconds"] or \
            dragged[-1]["source_seconds"] <= sought[-1]["source_seconds"]:
        raise RuntimeError(f"The two real seek operations did not advance the source. See {args.case}.")
    for stage in ("seek-press", "drag-move", "pause-release"):
        if results[stage]["first_surface"] is None:
            raise RuntimeError(f"No unique compositor presentation for {stage}. See {log}.")
    results.update(window=window_id, start=initial, still_paused=still,
                   pause_icon_changed_pixels=int(np.count_nonzero(playing_icon ^ paused_icon)))
    return results


def run(args, executable, iteration):
    args.case = args.output / f"run-{iteration}"
    args.case.mkdir()
    log = args.case / "vlc.log"
    vendor, backend = GPU[args.gpu]
    with private_wayland_session(args.case, SCALE, OUTPUT, input_capture=True) as env:
        playback_env = playback_profile(env, args.gpu)
        playback_env.update(MINE_TRACE_INPUT_PRESENT="1", MINE_TRACE_UI_PRESENTATION="1",
                            MINE_TRACE_VIDEO_PRESENTATION="1", MINE_TRACE_INPUT="1")
        command = [args.build / "bin/mine", "run", "--arch", "arm64", "--runtime", args.build / "runtime",
                   args.app, "-vv", "--no-media-library", "--no-metadata-network-access", "--no-interact",
                   "--no-audio", "--aout=dummy", "--no-osd", "--no-video-title-show", args.clip]
        with log.open("w") as stream, private_input(executable, env) as send, \
                owned_process(command, env=playback_env, stdout=stream, stderr=stream) as guest:
            result = observe(args, env, send, guest, log)
    trace = text_of(log)
    if f"VideoToolbox session decodes H.264 with {backend} on " not in trace:
        raise RuntimeError(f"Expected {backend} decoding. See {log}.")
    if not re.search(rf"^mine: EGL renderer .*\bvendor={vendor}\b", trace, re.MULTILINE):
        raise RuntimeError(f"Expected EGL renderer on GPU {vendor}. See {log}.")
    (args.case / "result.json").write_text(json.dumps(result, indent=2) + "\n")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", required=True, type=Path, help="original ARM64 VLC.app")
    parser.add_argument("--clip", required=True, type=Path, help="local H.264 reference clip")
    parser.add_argument("--fake-input-protocol", required=True, type=Path, help="KDE fake-input.xml protocol file")
    parser.add_argument("--gpu", required=True, choices=GPU)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--build", type=Path, default=ROOT / "build")
    parser.add_argument("--runs", type=int, default=3)
    parser.add_argument("--start-timeout", type=float, default=24)
    parser.add_argument("--observe-timeout", type=float, default=4)
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")
    for name in ("app", "clip", "build", "fake_input_protocol"):
        setattr(args, name, getattr(args, name).resolve(strict=True))
    args.output = args.output.resolve()
    args.output.mkdir(parents=True, exist_ok=False)
    args.reference = Reference(args.clip)
    app_binary = args.app / "Contents/MacOS/VLC"
    expected = digest(app_binary)
    executable = compile_input(args.fake_input_protocol, args.output)
    load_before = os.getloadavg()
    runs = [run(args, executable, iteration + 1) for iteration in range(args.runs)]
    if digest(app_binary) != expected:
        raise RuntimeError("The original VLC executable changed during the measurement.")
    summary = {"app_sha256": expected, "clip_sha256": digest(args.clip), "gpu": args.gpu,
               "output_pixels": OUTPUT, "output_scale": SCALE, "runs": args.runs,
               "clock": "virtual KWin presentation, CLOCK_MONOTONIC_RAW",
               "cpu_affinity": sorted(os.sched_getaffinity(0)), "host_load_before": load_before,
               "host_load_after": os.getloadavg(),
               "audio_enabled": False, "stages": {}}
    for stage, trigger in (("seek", "seek-press"), ("drag", "drag-move"), ("pause", "pause-release")):
        first = [result[trigger]["first_surface"]["seat_to_present_ms"] for result in runs]
        content = [result[stage]["observed_correct_pixels_within_ms"] for result in runs]
        summary["stages"][stage] = {"first_surface_seat_to_present_ms": first,
                                   "first_surface_median_ms": statistics.median(first),
                                   "correct_pixels_capture_upper_bound_ms": content}
    report = json.dumps(summary, indent=2)
    (args.output / "result.json").write_text(report + "\n")
    print(report)


if __name__ == "__main__":
    main()
