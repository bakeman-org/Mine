#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Read a growing movie's complete fragments, including a torn trailing fragment."""

from fractions import Fraction
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def boxes(data):
    offset = 0
    while offset + 8 <= len(data):
        size = int.from_bytes(data[offset:offset + 4], "big")
        kind = data[offset + 4:offset + 8]
        if size < 8 or offset + size > len(data):
            raise RuntimeError(f"Unexpected fixture atom {kind!r} at {offset}")
        yield kind, offset, offset + size
        offset += size
    if offset != len(data):
        raise RuntimeError("Fixture has trailing data")


def reference(ffprobe, path, track):
    output = json.loads(subprocess.check_output([
        ffprobe, "-v", "error", "-select_streams", track[0] + ":0",
        "-show_streams", "-show_packets", "-show_format", "-of", "json", path,
    ], timeout=15))
    stream, = output["streams"]
    entire_file = path.read_bytes()
    scale = Fraction(stream["time_base"])
    packets = []
    payloads = []
    for packet in output["packets"]:
        pts = int(packet["pts"]) * scale
        if pts < 0:
            continue
        size, offset = int(packet["size"]), int(packet["pos"])
        packets.append((size, pts, int(packet["dts"]) * scale))
        payloads.append(entire_file[offset:offset + size])
    if not packets:
        raise RuntimeError(f"Reference has no {track} samples")
    return (
        [Fraction(output["format"]["duration"]), int(stream["start_pts"]) * scale,
         int(stream["duration_ts"]) * scale], packets, b"".join(payloads),
    )


def read(mine, runtime, image, movie, track, payload, oracle):
    result = subprocess.run([mine, "run", "--arch", image.name, "--runtime", runtime,
                             image, movie, track, payload], capture_output=True, text=True, timeout=20)
    if result.returncode:
        raise RuntimeError(f"{image.name} {movie.name} {track}: {result.stdout}\n{result.stderr}")
    heading, *packet_lines = result.stdout.splitlines()
    tag, *times = heading.split()
    actual = list(map(int, times))
    movie_times = [Fraction(actual[i], actual[i + 1]) for i in range(0, 6, 2)]
    assert tag == "movie" and all(abs(a - b) <= Fraction(1, 1000000)
                                  for a, b in zip(movie_times, oracle[0])), (movie_times, oracle[0])
    packets = []
    for packet in packet_lines:
        tag, size, p, ps, d, ds = packet.split()
        assert tag == "packet"
        packets.append((int(size), Fraction(int(p), int(ps)), Fraction(int(d), int(ds))))
    if packets != oracle[1] or payload.read_bytes() != oracle[2]:
        raise RuntimeError(f"{image.name} {movie.name} {track} differs from complete-prefix packets")
    return len(packets)


def main():
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in sys.argv[1:])
    ffmpeg, ffprobe = shutil.which("ffmpeg"), shutil.which("ffprobe")
    if not ffmpeg or not ffprobe:
        return 77
    encoders = subprocess.check_output([ffmpeg, "-v", "error", "-encoders"], text=True, timeout=15)
    if " libx264 " not in encoders or " aac " not in encoders:
        return 77
    with TemporaryDirectory(prefix="mine-fragment-recovery-") as directory:
        work = Path(directory)
        source = work / "complete.mov"
        subprocess.run([ffmpeg, "-v", "error", "-nostdin", "-f", "lavfi", "-i",
                        "testsrc2=size=128x64:rate=20", "-f", "lavfi", "-i",
                        "sine=frequency=523:sample_rate=48000", "-t", "2.2", "-c:v", "libx264",
                        "-g", "10", "-bf", "0", "-threads", "1", "-c:a", "aac", "-movflags",
                        "+delay_moov+frag_keyframe", source], check=True, timeout=15)
        data = source.read_bytes()
        atoms = list(boxes(data))
        medias = [(start, end) for kind, start, end in atoms if kind == b"mdat"]
        fragments = [(start, end) for kind, start, end in atoms if kind == b"moof"]
        assert len(medias) == len(fragments) >= 3
        cases = []
        for count in (1, 2):
            prefix = work / f"prefix-{count}.mov"
            prefix.write_bytes(data[:medias[count - 1][1]])
            cases.append((prefix, prefix))
            for suffix, stop in (("moof", fragments[count][0] + 9),
                                 ("mdat", medias[count][0] + 100)):
                torn = work / f"torn-{count}-{suffix}.mov"
                torn.write_bytes(data[:stop])
                cases.append((torn, prefix))
        cases.append((source, source))
        for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64")):
            image = build(compiler, linker, root, arch, work, "asset_reader_fragment_recovery.m",
                          ("AVFoundation", "CoreMedia", "CoreFoundation"),
                          includes=(runtime.parent / "dispatch-source",))
            for movie, prefix in cases:
                counts = [read(mine, runtime, image, movie, track, work / "payload",
                               reference(ffprobe, prefix, track)) for track in ("video", "audio")]
                print(f"{arch} {movie.name}: {counts[0]} AVC and {counts[1]} AAC packets match clean prefix")
    return 0


if __name__ == "__main__":
    sys.exit(main())
