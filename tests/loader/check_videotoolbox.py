#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify Mine VT hardware frames against an independent software decoder.

Usage: check_videotoolbox.py MINE RUNTIME PROBE VIDEO
FFmpeg/ffprobe are external test oracles, not Mine runtime dependencies.
"""
import hashlib
import json
import os
from pathlib import Path
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from fractions import Fraction


def unhex(value):
    return b"".join(bytes.fromhex(line.split(":", 1)[1].split("  ", 1)[0])
                    for line in value.splitlines() if ":" in line)


def fixture(video, path, allow_b_frames=False):
    info = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_streams",
        "-show_packets", "-show_data", "-show_entries",
        "stream=width,height,extradata,time_base,has_b_frames:packet=pts,dts,data,flags",
        "-of", "json", video], text=True, timeout=30))
    stream, packets = info["streams"][0], info["packets"]
    if stream["has_b_frames"] and not allow_b_frames:
        raise RuntimeError("this probe's synchronous delivery checks require a no-B-frame fixture")
    width, height = stream["width"], stream["height"]
    extra = unhex(stream["extradata"])
    scale = Fraction(stream["time_base"]) * 1000000
    pts_values = []
    with path.open("wb") as output:
        output.write(b"MNV1" + struct.pack("<IIII", width, height, len(packets), len(extra)) + extra)
        for packet in packets:
            data = unhex(packet["data"])
            pts, dts = int(packet["pts"] * scale), int(packet["dts"] * scale)
            pts_values.append(pts)
            output.write(struct.pack("<IIqq", len(data), int("K" in packet["flags"]), pts, dts))
            output.write(data)
    reference = subprocess.check_output([
        "ffmpeg", "-v", "error", "-nostdin", "-threads", "1", "-i", video,
        "-map", "0:v:0", "-an", "-pix_fmt", "yuv420p", "-f", "framemd5", "-"],
        text=True, timeout=30)
    hashes = [line.split(",")[-1].strip() for line in reference.splitlines() if not line.startswith("#")]
    if len(hashes) != len(packets):
        raise RuntimeError("fixture packets and decoded frame counts differ")
    return width, height, pts_values, hashes


def exact(pipe, size, deadline, eof=False):
    output = bytearray()
    while len(output) < size:
        remaining = deadline - time.monotonic()
        if remaining <= 0 or not select.select([pipe], [], [], remaining)[0]:
            raise RuntimeError("VT probe output timed out")
        chunk = os.read(pipe.fileno(), min(size - len(output), 1048576))
        if not chunk:
            if eof and not output:
                return None
            raise RuntimeError("truncated VT frame output")
        output.extend(chunk)
    return output


def main():
    if len(sys.argv) != 5:
        raise SystemExit(__doc__)
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        return 77
    mine, runtime, probe, video = (str(Path(p).resolve()) for p in sys.argv[1:])
    if not os.access(os.environ.get("MINE_VAAPI_DEVICE", "/dev/dri/renderD128"), os.R_OK | os.W_OK):
        return 77
    with tempfile.TemporaryDirectory(prefix="mine-vt-test-") as directory:
        path = Path(directory) / "packets.bin"
        width, height, pts, reference = fixture(video, path)
        process = None
        with tempfile.TemporaryFile() as error:
            try:
                start = time.monotonic()
                process = subprocess.Popen([mine, "run", probe, str(path)],
                    env=dict(os.environ, MINE_RUNTIME=runtime), stdout=subprocess.PIPE, stderr=error)
                seen = []
                deadline = start + 90
                while True:
                    header = exact(process.stdout, 28, deadline, eof=True)
                    if header is None:
                        break
                    phase, index, w, h, size, timestamp = struct.unpack("<IIIIIq", header)
                    if (w, h) != (width, height) or size != width * height * 3 // 2 or index >= len(pts):
                        raise RuntimeError("invalid VT output dimensions or token index")
                    raw = exact(process.stdout, size, deadline)
                    y_size = width * height
                    digest = hashlib.md5(raw[:y_size])
                    digest.update(raw[y_size::2])
                    digest.update(raw[y_size + 1::2])
                    if timestamp != pts[index] or digest.hexdigest() != reference[index]:
                        raise RuntimeError("hardware pixel/PTS mismatch: phase=%d index=%d" % (phase, index))
                    seen.append((phase, index))
                process.wait(timeout=5)
                expected = [(0, i) for i in range(len(pts))] + [(1, i) for i in range(32)] + [(2, i) for i in range(64)]
                if process.returncode or seen != expected:
                    raise RuntimeError("VT probe failed or frames were lost/reordered: %d/%d" % (len(seen), len(expected)))
                print(json.dumps({"hardware_frames_bitexact": len(pts), "seek_replay_bitexact": 32,
                    "invalidate_rebuild_bitexact": 64, "all_output_tokens_pts_matched": True,
                    "elapsed_seconds": round(time.monotonic() - start, 3)}))
            finally:
                if process and process.poll() is None:
                    process.kill()
                    process.wait(timeout=5)
                error.seek(0)
                sys.stderr.write(error.read().decode(errors="replace"))
    return 0


if __name__ == "__main__":
    sys.exit(main())
