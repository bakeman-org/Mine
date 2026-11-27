#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Read committed fragmented MOV files while their writer is live and after interruption."""

from array import array
from contextlib import contextmanager
from dataclasses import dataclass
from fractions import Fraction
import os
from pathlib import Path
import re
import shutil
import signal
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
import time

from check_avcapture_av_sync import SOURCE_ID, private_pulse, terminate, wire_streams, write_tone
from check_avcapture_movie_file import audio_power, movie_info, output_pixels
from check_coremediaio_camera import device_format, send_frames
from check_nsxpc_mach_service import build


FRAMES, FPS, WIDTH, HEIGHT, RATE = 38, 20, 64, 48, 48000


@dataclass(frozen=True)
class Box:
    kind: bytes
    start: int
    payload: int
    end: int


def boxes(data, start=0, end=None):
    end = len(data) if end is None else end
    result = []
    while start < end:
        if end - start < 8:
            raise ValueError(f"Incomplete box header at {start:,}")
        size, kind = struct.unpack_from(">I4s", data, start)
        header = 8
        if size == 1:
            header = 16
            if end - start < header:
                raise ValueError(f"Incomplete 64-bit box header at {start:,}")
            size, = struct.unpack_from(">Q", data, start + 8)
        if size == 0:
            size = end - start
        if not header <= size <= end - start:
            raise ValueError(f"Invalid {kind!r} box size {size:,} at {start:,}")
        result.append(Box(kind, start, start + header, start + size))
        start += size
    return result


def nested(data, box):
    return boxes(data, box.payload, box.end)


def require(items, kind):
    matches = [item for item in items if item.kind == kind]
    if len(matches) != 1:
        raise RuntimeError(f"Expected exactly one {kind!r}, found {[item.kind for item in items]}")
    return matches[0]


def inspect(data, *, fragment, active=False):
    top = boxes(data)
    moov = require(top, b"moov")
    if require(top, b"ftyp").end > moov.start:
        raise RuntimeError("Movie type box does not precede initialization metadata")
    moov_children = nested(data, moov)
    mdat = [box for box in top if box.kind == b"mdat"]
    if not fragment:
        if any(box.kind == b"mvex" for box in moov_children) or any(box.kind == b"moof" for box in top):
            raise RuntimeError("Disabled fragmentation produced a multipart MOV")
        if len(mdat) != 1 or moov.start < mdat[0].start:
            raise RuntimeError("Disabled fragmentation no longer writes the ordinary trailer header")
        return {}
    require(moov_children, b"mvex")
    if active and any(box.kind == b"mfra" for box in top):
        raise RuntimeError("An active recording already contains a trailer")
    tracks = {}
    for track in (child for child in moov_children if child.kind == b"trak"):
        children = nested(data, track)
        tkhd = require(children, b"tkhd").payload
        track_id, = struct.unpack_from(">I", data, tkhd + (20 if data[tkhd] == 1 else 12))
        mdia = nested(data, require(children, b"mdia"))
        hdlr = require(mdia, b"hdlr").payload
        mdhd = require(mdia, b"mdhd").payload
        scale, = struct.unpack_from(">I", data, mdhd + (20 if data[mdhd] == 1 else 12))
        media = data[hdlr + 8:hdlr + 12]
        tracks[track_id] = (media, scale)
    if {media for media, _ in tracks.values()} != {b"vide", b"soun"}:
        raise RuntimeError(f"Fragment initialization is missing the video/audio tracks: {tracks}")
    timelines = {b"vide": [], b"soun": []}
    number = 0
    for i, box in enumerate(top):
        if box.kind != b"moof":
            continue
        number += 1
        if box.start < moov.end or i + 1 == len(top) or top[i + 1].kind != b"mdat" or top[i + 1].end == top[i + 1].payload:
            raise RuntimeError(f"Fragment {number} does not precede a complete media box")
        children = nested(data, box)
        mfhd = require(children, b"mfhd").payload
        sequence, = struct.unpack_from(">I", data, mfhd + 4)
        if sequence != number:
            raise RuntimeError(f"Fragment sequence {sequence} does not match {number}")
        for track in (child for child in children if child.kind == b"traf"):
            sub = nested(data, track)
            tfhd = require(sub, b"tfhd").payload
            track_id, = struct.unpack_from(">I", data, tfhd + 4)
            tfdt = require(sub, b"tfdt").payload
            ticks, = struct.unpack_from(">Q" if data[tfdt] == 1 else ">I", data, tfdt + 4)
            samples = sum(struct.unpack_from(">I", data, item.payload + 4)[0] for item in sub if item.kind == b"trun")
            media, scale = tracks[track_id]
            timestamp = Fraction(ticks, scale)
            timeline = timelines[media]
            if not samples or (timeline and timestamp <= timeline[-1]):
                raise RuntimeError(f"Fragment {number}, {media!r}: bad sample count or decode time")
            timeline.append(timestamp)
    if number < 3 or number != len(mdat) or any(len(timeline) < 3 for timeline in timelines.values()):
        raise RuntimeError(f"Only {number} complete fragments and {len(mdat)} media boxes: {timelines}")
    return timelines


def ffmpeg_raw(movie, kind, *options):
    return subprocess.check_output([
        "ffmpeg", "-v", "error", "-xerror", "-nostdin", "-threads", "1", "-i", movie, "-map", f"0:{kind}:0",
        "-threads", "1", *options, "-",
    ], timeout=15)


def verify_encoded_writer(movie, *, complete):
    info = movie_info("ffprobe", movie)
    if len(info["streams"]) != 2 or {stream["codec_name"] for stream in info["streams"]} != {"prores", "pcm_s16le"}:
        raise RuntimeError(f"{movie.name}: wrong direct writer tracks: {info['streams']}")
    video = array("H")
    video.frombytes(ffmpeg_raw(movie, "v", "-fps_mode", "passthrough", "-enc_time_base", "1:1000000",
                               "-pix_fmt", "yuv422p10le", "-f", "rawvideo"))
    audio = array("h")
    audio.frombytes(ffmpeg_raw(movie, "a", "-c:a", "pcm_s16le", "-f", "s16le"))
    if sys.byteorder != "little":
        audio.byteswap()
        video.byteswap()
    frame_words = WIDTH * HEIGHT * 2
    video_count, rem = divmod(len(video), frame_words)
    audio_count = len(audio) // 2
    if (rem or len(audio) % 2 or not 20 <= video_count <= FRAMES or
            abs(video_count / FPS - audio_count / RATE) > .10 or
            (complete and (video_count != FRAMES or audio_count != RATE * FRAMES // FPS))):
        raise RuntimeError(f"{movie.name}: unexpected decoded lengths {video_count} video frames, {audio_count} PCM frames")
    for index in range(video_count):
        start = frame_words * index + WIDTH * (HEIGHT // 2)
        for offset, value in ((WIDTH // 4, 150), (WIDTH * 3 // 4, 350)):
            if abs(video[start + offset] - (value + index * 12)) > 3:
                raise RuntimeError(f"{movie.name}: decoded ProRes fixture mismatch at frame {index}")
    for index in range(audio_count):
        if tuple(audio[2 * index:2 * index + 2]) != (index * 23 % 12001 - 6000, 9000 - index * 41 % 18001):
            raise RuntimeError(f"{movie.name}: decoded PCM mismatch at frame {index}")
    return video_count, audio_count


@contextmanager
def active_guest(command, work, pulse=None):
    env, server, player = pulse if pulse else (os.environ, None, None)
    stdout, stderr = work / "guest.stdout", work / "guest.stderr"
    with stdout.open("w") as out, stderr.open("w") as err:
        child = subprocess.Popen(command, env=env, stdin=subprocess.PIPE, stdout=out, stderr=err, start_new_session=True)
        try:
            deadline = time.monotonic() + 20
            while child.poll() is None:
                if "ACTIVE" in stdout.read_text().splitlines():
                    break
                if time.monotonic() >= deadline:
                    raise RuntimeError("Guest did not publish active writer checkpoint")
                if pulse:
                    if server.poll() is not None or player.poll() is not None:
                        raise RuntimeError("Private Pulse server exited early")
                    wire_streams(env)
                time.sleep(.025)
            else:
                raise RuntimeError(f"Guest exited before checkpoint ({child.returncode})")
            yield child, stdout
        except (RuntimeError, subprocess.SubprocessError, OSError, ValueError) as error:
            raise RuntimeError(f"{error}\n{stdout.read_text()}{stderr.read_text()}") from error
        finally:
            if child.stdin:
                child.stdin.close()
            terminate(child, group=True)


def crash(child, path, original):
    if child.poll() is not None:
        raise RuntimeError("Guest already exited before simulated interruption")
    os.killpg(child.pid, signal.SIGKILL)
    if child.wait(timeout=5) != -signal.SIGKILL or path.read_bytes() != original:
        raise RuntimeError("Interrupted guest did not leave the original committed bytes")


def verify_intervals(timelines, interval, initial):
    video = timelines[b"vide"]
    intervals = [float(end - start) for start, end in zip(video, video[1:])]
    if (len(intervals) < 3 or abs(intervals[0] - initial) > .055 or
            any(abs(value - interval) > .055 for value in intervals[1:])):
        raise RuntimeError(f"Unexpected video fragment cadence for {interval:.3f}/{initial:.3f}s: {video}")
    return intervals


def finish_writer(guest, stdout):
    guest.stdin.write(b"F\n")
    guest.stdin.flush()
    if guest.wait(timeout=8) or "FINISHED" not in stdout.read_text().splitlines():
        raise RuntimeError("Writer did not finish on request")


def writer_case(base, work, interval, initial, *, interrupted):
    work.mkdir()
    movie = work / "writer.mov"
    command = [*base, movie, str(interval), str(initial), "1"]
    with active_guest(command, work) as (guest, stdout):
        before = movie.read_bytes()
        if not interval:
            if any(box.kind in (b"moov", b"moof") for box in boxes(before)):
                raise RuntimeError("Ordinary MOV published fragment metadata before finish")
            finish_writer(guest, stdout)
            inspect(movie.read_bytes(), fragment=False)
            count = verify_encoded_writer(movie, complete=True)
            return f"disabled fragments: {count[0]} ProRes frames, {count[1]} exact PCM frames"
        timelines = inspect(before, fragment=True, active=True)
        active = verify_encoded_writer(movie, complete=False)
        intervals = verify_intervals(timelines, interval / 1000, (initial or interval) / 1000)
        if interrupted:
            crash(guest, movie, before)
            if inspect(movie.read_bytes(), fragment=True, active=True) != timelines or verify_encoded_writer(movie, complete=False) != active:
                raise RuntimeError("Interruption lost readable committed samples")
            completion = f"killed with {active[0]} readable ProRes frames and {active[1]} exact PCM frames"
        else:
            finish_writer(guest, stdout)
            after = movie.read_bytes()
            final = inspect(after, fragment=True)
            if after[:len(before)] != before or len(final[b"vide"]) <= len(timelines[b"vide"]):
                raise RuntimeError("Finish did not append and retain committed fragments")
            complete = verify_encoded_writer(movie, complete=True)
            completion = f"finished with {complete[0]} ProRes frames and {complete[1]} exact PCM frames"
    return f"active fragments {intervals}, {active[0]} readable video frames; {completion}"


def verify_live(movie, geometry):
    width, height, *_, packed = geometry
    tracks = {track["codec_name"]: track for track in movie_info("ffprobe", movie)["streams"]}
    if (set(tracks) != {"h264", "aac"} or (tracks["h264"]["width"], tracks["h264"]["height"]) != (width, height) or
            tracks["aac"]["channels"] != 2):
        raise RuntimeError(f"Unexpected real capture tracks: {tracks}")
    frames = output_pixels("ffmpeg", movie, packed)
    tones = audio_power("ffmpeg", movie)
    if frames < 20 or abs(float(tracks["h264"]["duration"]) - float(tracks["aac"]["duration"])) > .20:
        raise RuntimeError(f"Live capture fragments are not synchronized: {tracks}, {frames} video frames")
    return frames, tones


def capture_case(base, work, geometry, node, tone):
    work.mkdir()
    movie = work / "live.mov"
    with private_pulse(work / "pulse", tone) as pulse:
        with active_guest([*base, node, SOURCE_ID, work, "fragments"], work, pulse) as (guest, _):
            before = movie.read_bytes()
            timelines = inspect(before, fragment=True, active=True)
            active = verify_live(movie, geometry)
            crash(guest, movie, before)
            if inspect(movie.read_bytes(), fragment=True, active=True) != timelines or verify_live(movie, geometry) != active:
                raise RuntimeError("Interrupted capture lost readable committed video/audio")
    frames, tones = active
    return f"{len(timelines[b'vide'])} fragments, {frames} H.264 frames, AAC tone power {tones[0]:.1%}/{tones[1]:.1%} after kill"


def main():
    live = sys.argv[1:2] == ["--capture"]
    arguments = sys.argv[2:] if live else sys.argv[1:]
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in arguments)
    if any(not shutil.which(tool) for tool in ("ffmpeg", "ffprobe")):
        print("Fragment tests require native FFmpeg and ffprobe")
        return 77
    geometry = None
    if live:
        selected = os.environ.get("MINE_TEST_V4L2_LOOPBACK")
        if not selected or any(not shutil.which(tool) for tool in ("pipewire", "pacat", "pactl", "pw-link")):
            print("Fragment capture requires explicit MINE_TEST_V4L2_LOOPBACK and private Pulse tools")
            return 77
        node = Path(selected).resolve(strict=True)
        if not re.fullmatch(r"/dev/video\d+", str(node)) or not os.access(node, os.R_OK | os.W_OK):
            raise RuntimeError("Selected loopback must be a readable, writable /dev/video node")
        geometry = device_format(node)
        if not geometry:
            print("Selected loopback is busy or lacks a supported existing packed-pixel format")
            return 77
    with TemporaryDirectory(prefix="mine-mov-fragments-") as directory:
        work = Path(directory)
        guests = []
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            image = build(compiler, linker, root, arch, work,
                          "avcapture_movie_file.m" if live else "asset_writer_fragments.m",
                          ("CoreFoundation", "CoreMedia", "CoreVideo", "AVFoundation", "VideoToolbox"),
                          includes=(runtime.parent / "dispatch-source",))
            command = [mine, "run", "--arch", arch, "--runtime", runtime, image]
            if live:
                probe = subprocess.run([*command, "probe", *map(str, geometry[:2])],
                                       capture_output=True, text=True, timeout=18)
                if probe.returncode == 77:
                    print(f"{arch}: H.264 hardware encoding unavailable")
                    return 77
                if probe.returncode:
                    raise RuntimeError(f"{arch}: H.264 capability probe failed\n{probe.stdout}{probe.stderr}")
            guests.append((arch, command))
        if live:
            tone = work / "stereo.f32"
            write_tone(tone)
            with send_frames(node, geometry):
                for arch, command in guests:
                    print(f"{arch}: {capture_case(command, work / (arch + '-active'), geometry, node, tone)}", flush=True)
        else:
            for arch, command in guests:
                for interval, initial, interrupted in ((0, 150, False), (300, 0, False), (350, 150, True)):
                    result = writer_case(command, work / f"{arch}-{interval}-{initial}", interval, initial, interrupted=interrupted)
                    print(f"{arch}: {result}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
