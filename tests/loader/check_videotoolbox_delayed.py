#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""B-frame Wait, continued non-IDR decode and clean invalidation regression.

External FFmpeg/libx264 only authors a private fixture and software pixel oracle;
none is bundled into Mine. Both modes use the existing MNV1 packet driver format.
Usage: check_videotoolbox_delayed.py MINE RUNTIME PROBE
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
import time

from check_videotoolbox import exact, fixture


def run_mode(mine, runtime, probe, path, mode, width, height, pts, reference):
    command = [mine, "run", probe, str(path)]
    if mode == "each-frame":
        command.append(mode)
    process = None
    with tempfile.TemporaryFile() as error:
        try:
            process = subprocess.Popen(command, env=dict(os.environ, MINE_RUNTIME=runtime),
                stdout=subprocess.PIPE, stderr=error)
            seen = set()
            expected = dict(zip(sorted(range(len(pts)), key=pts.__getitem__), reference))
            deadline = time.monotonic() + 15
            while True:
                header = exact(process.stdout, 28, deadline, eof=True)
                if header is None:
                    break
                phase, index, w, h, size, timestamp = struct.unpack("<IIIIIq", header)
                if phase or (w, h) != (width, height) or size != width * height * 3 // 2 or index >= len(pts) or index in seen:
                    raise RuntimeError("invalid/duplicate delayed-frame output")
                raw = exact(process.stdout, size, deadline)
                y_size = width * height
                digest = hashlib.md5(raw[:y_size] + raw[y_size::2] + raw[y_size + 1::2]).hexdigest()
                if timestamp != pts[index] or digest != expected[index]:
                    raise RuntimeError("delayed-frame token/PTS/pixel mismatch: %s index%d" % (mode, index))
                seen.add(index)
            process.wait(timeout=5)
            if process.returncode or seen != set(range(len(pts))):
                raise RuntimeError("delayed-frame wait failed: %s exit%d frames%d/%d" %
                    (mode, process.returncode, len(seen), len(pts)))
            return {"mode": mode, "frames_bitexact": len(seen), "exit": process.returncode}
        finally:
            if process and process.poll() is None:
                process.kill()
                process.wait(timeout=5)
            error.seek(0)
            sys.stderr.write(error.read().decode(errors="replace"))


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
    with tempfile.TemporaryDirectory(prefix="mine-vt-delayed-") as directory:
        folder = Path(directory)
        video, path = folder / "moving-b2.mp4", folder / "packets.bin"
        subprocess.run(["ffmpeg", "-v", "error", "-nostdin", "-f", "lavfi", "-i",
            "testsrc2=s=96x64:r=24:d=3", "-c:v", "libx264", "-preset", "medium", "-pix_fmt", "yuv420p",
            "-g", "60", "-bf", "2", "-x264-params", "scenecut=0", "-an", "-y", str(video)],
            check=True, timeout=15)
        stream = json.loads(subprocess.check_output(["ffprobe", "-v", "error", "-select_streams", "v:0",
            "-show_entries", "stream=has_b_frames", "-of", "json", str(video)], text=True, timeout=5))["streams"][0]
        if stream["has_b_frames"] != 2:
            raise RuntimeError("the authored H.264 fixture must exercise B2 reordering")
        width, height, pts, reference = fixture(str(video), path, allow_b_frames=True)
        if len(pts) != 72:
            raise RuntimeError("the authored fixture must have 72 packets/frames")
        modes = [run_mode(mine, runtime, probe, path, mode, width, height, pts, reference)
                 for mode in ("three-cuts", "each-frame")]
        print(json.dumps({"b_frames": 2, "modes": modes,
            "wait_delivers_pending_continued_non_IDR_invalidate_no_error_callbacks": True}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
