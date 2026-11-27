#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Record real loopback A/V and validate the MOV with native FFmpeg tools."""

from array import array
import json
import math
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_avcapture_av_sync import RATE, SOURCE_ID, private_pulse, run_guest, write_tone
from check_coremediaio_camera import device_format, send_frames
from check_nsxpc_mach_service import build


def movie_info(ffprobe, path):
    return json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-show_streams", "-show_packets", "-show_format",
        "-show_entries", "format=format_name,duration:stream=index,codec_type,codec_name,codec_tag_string,"
        "width,height,sample_rate,channels,start_time,duration:packet=stream_index,pts_time,duration_time,flags",
        "-of", "json", path,
    ], timeout=15))


def output_pixels(ffmpeg, movie, packed):
    width, height = 32, 16
    decoded = subprocess.check_output([
        ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", movie,
        "-map", "0:v:0", "-an", "-vf", f"scale={width}:{height}", "-fps_mode", "passthrough",
        "-threads", "1", "-pix_fmt", "rgb24", "-f", "rawvideo", "-",
    ], timeout=15)
    row_bytes = width * 3
    frame_bytes = row_bytes * height
    if len(decoded) % frame_bytes or len(decoded) < 7 * frame_bytes:
        raise RuntimeError(f"{movie.name}: incomplete native video decode ({len(decoded)} bytes)")
    markers = []
    for start in range(0, len(decoded), frame_bytes):
        def mean(x, channel):
            return sum(decoded[start + row_bytes * y + x * 3 + channel]
                       for y in range(4, 12)) / 8

        left, right = ([mean(x, channel) for channel in range(3)] for x in (6, 24))
        if packed:
            # Compression can change range and matrix rounding. Each channel
            # still has a strong positive change between the two flat regions.
            if min(b - a for a, b in zip(left, right)) < 65:
                raise RuntimeError(f"{movie.name}: packed fixture colors changed: {left}, {right}")
            markers.append(left[1])
        else:
            if (any(abs(got - expected) > 12 for got, expected in zip(left[:2], (110, 70))) or
                    any(abs(got - expected) > 12 for got, expected in zip(right[:2], (220, 180))) or
                    not 15 <= left[2] <= 105 or abs(right[2] - left[2] - 110) > 15):
                raise RuntimeError(f"{movie.name}: RGB fixture colors changed: {left}, {right}")
            markers.append(left[2])
    if max(markers) - min(markers) < 6 or len({round(marker) for marker in markers}) < 3:
        raise RuntimeError(f"{movie.name}: video frames lack the fixture's changing phase: {markers}")
    return len(markers)


def audio_power(ffmpeg, movie):
    decoded = subprocess.check_output([
        ffmpeg, "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", movie,
        "-map", "0:a:0", "-vn", "-c:a", "pcm_f32le", "-f", "f32le", "-",
    ], timeout=15)
    if len(decoded) % 8 or len(decoded) < int(.25 * RATE) * 8:
        raise RuntimeError(f"{movie.name}: incomplete native audio decode ({len(decoded)} bytes)")
    pcm = array("f")
    pcm.frombytes(decoded)
    if sys.byteorder != "little":
        pcm.byteswap()
    bins = [2 * math.cos(2 * math.pi * hz / RATE) for hz in (523, 997)]
    result = []
    for channel in range(2):
        samples = pcm[channel::2]
        energy = sum(value * value for value in samples)
        rms = math.sqrt(energy / len(samples))
        if not .14 < rms < .38:
            raise RuntimeError(f"{movie.name}: channel {channel} has invalid RMS {rms}")
        power = []
        for coefficient in bins:
            level = 0
            # Pulse can change phase at fragment boundaries and the paused
            # interval removes different waveform samples on each run.
            for offset in range(0, len(samples) - 511, 512):
                previous = older = 0
                for value in samples[offset:offset + 512]:
                    current = value + coefficient * previous - older
                    older, previous = previous, current
                level += 2 * (previous ** 2 + older ** 2 - coefficient * previous * older) / 512
            power.append(level / energy)
        if power[channel] < .7 or power[1 - channel] > .16:
            raise RuntimeError(f"{movie.name}: channel {channel} tone fractions are {power}")
        result.append(power[channel])
    return result


def verify(ffmpeg, ffprobe, path, expected, geometry, report):
    width, height, *_, packed = geometry
    info = movie_info(ffprobe, path)
    tracks = info.get("streams", [])
    required = {"dual": {"audio", "video"}, "video": {"video"}, "audio": {"audio"}}[expected]
    if len(tracks) != len(required) or {track["codec_type"] for track in tracks} != required:
        raise RuntimeError(f"{path.name}: wrong native tracks {tracks}")
    container = info["format"]
    if "mov" not in container["format_name"].split(","):
        raise RuntimeError(f"{path.name}: not a readable MOV: {container}")
    duration = float(container["duration"])
    recorded, running, pause = report
    if (not .24 <= duration <= (1.30 if len(required) == 2 else .9) or
            abs(duration - recorded) > .18 or abs(duration - running) > .24):
        raise RuntimeError(f"{path.name}: duration {duration}, guest reported {report}")
    if len(required) == 2 and not (pause >= .70 and duration < running + pause - .5):
        raise RuntimeError(f"{path.name}: file duration retained the pause")
    intervals = {}
    outcomes = []
    for track in tracks:
        kind = track["codec_type"]
        if kind == "video":
            if ((track["codec_name"], track["codec_tag_string"]) != ("h264", "avc1") or
                    (track["width"], track["height"]) != (width, height)):
                raise RuntimeError(f"{path.name}: invalid H.264 track {track}")
            outcomes.append(f"{output_pixels(ffmpeg, path, packed)} varying H.264 frames")
        else:
            if ((track["codec_name"], track["codec_tag_string"]) != ("aac", "mp4a") or
                    int(track["sample_rate"]) != RATE or track["channels"] != 2):
                raise RuntimeError(f"{path.name}: invalid stereo AAC track {track}")
            left, right = audio_power(ffmpeg, path)
            outcomes.append(f"523/997 Hz AAC power {left:.1%}/{right:.1%}")
        packets = sorted(((float(packet["pts_time"]), packet) for packet in info.get("packets", [])
                          if packet["stream_index"] == track["index"]), key=lambda item: item[0])
        positions = [pts for pts, packet in packets if pts >= -.001]
        if (len(positions) < 7 or not all(0 < end - start < (.12 if kind == "audio" else .24)
                                          for start, end in zip(positions, positions[1:]))):
            raise RuntimeError(f"{path.name}: {kind} timestamp gap, duplicate or missing packets: {positions}")
        if kind == "video" and "K" not in packets[0][1]["flags"]:
            raise RuntimeError(f"{path.name}: initial H.264 frame is not seekable")
        start = float(track["start_time"])
        if not -.001 <= start <= .15 or abs(positions[0] - start) > .06:
            raise RuntimeError(f"{path.name}: {kind} begins at {start}, first useful packet {positions[0]}")
        intervals[kind] = (start, start + float(track["duration"]))
    if len(required) == 2:
        start_delta = abs(intervals["video"][0] - intervals["audio"][0])
        overlap = min(end for _, end in intervals.values()) - max(start for start, _ in intervals.values())
        if start_delta > .12 or overlap < .55 or max(end for _, end in intervals.values()) - overlap > .25:
            raise RuntimeError(f"{path.name}: track intervals are out of sync: {intervals}")
        outcomes.append(f"{start_delta:.3f}s start delta, {overlap:.3f}s synchronized timeline")
    return ", ".join(outcomes) + f", file duration {duration:.3f}s"


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    selected = os.environ.get("MINE_TEST_V4L2_LOOPBACK")
    if not selected or any(not shutil.which(tool) for tool in ("pipewire", "pacat", "pactl", "pw-link", "ffmpeg", "ffprobe")):
        print("Movie capture test requires explicit MINE_TEST_V4L2_LOOPBACK, private Pulse tools and native FFmpeg")
        return 77
    node = Path(selected).resolve(strict=True)
    if not re.fullmatch(r"/dev/video\d+", str(node)) or not os.access(node, os.R_OK | os.W_OK):
        raise RuntimeError("Selected loopback must be a readable, writable /dev/video node")
    geometry = device_format(node)
    if not geometry:
        print("Selected loopback is busy or lacks a supported existing packed-pixel format")
        return 77
    width, height, *_ = geometry
    with TemporaryDirectory(prefix="mine-avmovie-") as directory:
        work = Path(directory)
        guests = []
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            image = build(compiler, linker, root, arch, work, "avcapture_movie_file.m",
                          ("CoreFoundation", "CoreMedia", "CoreVideo", "AVFoundation", "VideoToolbox"),
                          includes=(runtime.parent / "dispatch-source",))
            command = [mine, "run", "--arch", arch, "--runtime", runtime, image]
            probe = subprocess.run([*command, "probe", str(width), str(height)],
                                   capture_output=True, text=True, timeout=18)
            if probe.returncode == 77:
                print(f"{arch}: H.264 hardware encoding unavailable")
                return 77
            if probe.returncode:
                raise RuntimeError(f"{arch}: H.264 capability probe failed\n{probe.stdout}{probe.stderr}")
            guests.append((arch, command))
        tone = work / "stereo.f32"
        write_tone(tone)
        with send_frames(node, geometry):
            for arch, command in guests:
                path = work / f"{arch}-recording" / "media"
                path.mkdir(parents=True)
                with private_pulse(path.parent / "pulse", tone) as (env, server, player):
                    result = run_guest([*command, node, SOURCE_ID, path], path.parent, env, server, player,
                                       disconnect_marker=None, timeout=38)
                reports = re.findall(r"^(dual|audio|video)\.mov duration=([.\d]+) active_wall=([.\d]+) "
                                     r"paused_wall=([.\d]+) bytes=(\d+)$", result, re.MULTILINE)
                if {kind for kind, *_ in reports} != {"dual", "audio", "video"} or len(reports) != 3:
                    raise RuntimeError(f"{arch}: missing three recording reports\n{result}")
                for kind, duration, running, pause, size in reports:
                    movie = path / f"{kind}.mov"
                    if movie.stat().st_size != int(size):
                        raise RuntimeError(f"{arch} {kind}: file size does not match recordedFileSize")
                    checks = verify("ffmpeg", "ffprobe", movie, kind, geometry,
                                    (float(duration), float(running), float(pause)))
                    print(f"{arch} {kind}: {checks}, paused {float(pause):.3f}s", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
