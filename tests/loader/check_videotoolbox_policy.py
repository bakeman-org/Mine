#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify synchronous/default and temporal VT callback policy with moving B3.

Usage: check_videotoolbox_policy.py MINE RUNTIME PROBE
External FFmpeg/libx264 authors a private fixture and independent pixel oracle.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile

from check_videotoolbox import fixture


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        return 77
    if not os.access(os.environ.get("MINE_VAAPI_DEVICE", "/dev/dri/renderD128"), os.R_OK | os.W_OK):
        return 77
    encoders = subprocess.check_output(["ffmpeg", "-v", "error", "-encoders"], text=True, timeout=5)
    if not any(len(line.split()) > 1 and line.split()[1] == "libx264" for line in encoders.splitlines()):
        return 77
    mine, runtime, probe = (str(Path(x).resolve()) for x in sys.argv[1:])
    modes = ("default0", "async1", "temporal8", "temporal-async9", "mixed", "recursive-feed", "release-in-callback", "invalidate-delayed", "seek-preroll")
    results = []
    with tempfile.TemporaryDirectory(prefix="mine-vt-policy-") as directory:
        folder = Path(directory)
        video, packets = folder / "moving-b3.mp4", folder / "packets.bin"
        subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-f", "lavfi", "-i",
            "testsrc2=s=96x64:r=24:d=3", "-c:v", "libx264", "-preset", "medium", "-pix_fmt", "yuv420p",
            "-g", "60", "-bf", "3", "-x264-params", "scenecut=0:b-adapt=0", "-an", str(video)], check=True, timeout=15)
        frames = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
            "-show_frames", "-show_entries", "frame=pict_type", "-of", "json", str(video)], text=True, timeout=5))["frames"]
        current = longest = 0
        for frame in frames:
            current = current + 1 if frame["pict_type"] == "B" else 0
            longest = max(longest, current)
        if longest != 3:
            raise RuntimeError("fixture must exercise three consecutive B pictures")
        width, height, pts, reference = fixture(str(video), packets, allow_b_frames=True)
        if len(pts) != 72:
            raise RuntimeError("fixture must contain72packets/frames")
        expected = dict(zip(sorted(range(len(pts)), key=pts.__getitem__), reference))
        for mode, name in enumerate(modes):
            command = [mine, "run", probe, str(packets), str(mode)]
            process = subprocess.run(command, env=dict(os.environ, MINE_RUNTIME=runtime), capture_output=True, timeout=20)
            sys.stderr.write(process.stderr.decode(errors="replace"))
            if process.returncode:
                raise RuntimeError("VT policy failed: %s exit%d" % (name, process.returncode))
            raw, seen = process.stdout, set()
            while raw:
                if len(raw) < 28:
                    raise RuntimeError("truncated policy frame header")
                phase, index, w, h, size, timestamp = struct.unpack("<IIIIIq", raw[:28])
                if phase or index >= len(pts) or index in seen or (w, h) != (width, height) or size != width * height * 3 // 2:
                    raise RuntimeError("invalid/duplicate policy frame")
                data, raw = raw[28:28 + size], raw[28 + size:]
                if len(data) != size:
                    raise RuntimeError("truncated policy pixels")
                y = width * height
                digest = hashlib.md5(data[:y] + data[y::2] + data[y + 1::2]).hexdigest()
                if timestamp != pts[index] or digest != expected[index]:
                    raise RuntimeError("VT policy token/PTS/pixel mismatch: %s index%d" % (name, index))
                seen.add(index)
            if mode < 6 and seen != set(range(72)) or mode == 6 and seen != {0} or mode == 7 and not (0 < len(seen) < 17):
                raise RuntimeError("VT policy callback count failed: " + name)
            if mode == 8 and seen != set(range(17, 72)):
                raise RuntimeError("preroll output range differs")
            results.append({"mode": name, "frames_bitexact": len(seen), "exit": process.returncode})
    print(json.dumps({"moving_B3": True, "modes": results,
        "default_callbacks_before_return_temporal_wait_nonIDR_mixed_reentrant_and_lifetime": True}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
