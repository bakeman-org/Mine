#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- verify Mine VT hardware HEVC frames bit-exact.

"""Verify Mine VT hardware HEVC frames against an independent software decoder.

Usage: check_videotoolbox_hevc.py MINE RUNTIME PROBE VIDEO
The fixture protocol, frame digesting and seek/rebuild phases are the HEVC
twin of check_videotoolbox.py; ffmpeg/ffprobe are external test oracles.
"""
import hashlib
import json
import os
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import time
from fractions import Fraction
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from check_videotoolbox import exact, unhex


def fixture(video, path):
    info = json.loads(subprocess.check_output([
        "ffprobe", "-v", "error", "-select_streams", "v:0", "-show_streams",
        "-show_packets", "-show_data", "-show_entries",
        "stream=width,height,color_range,extradata:packet=pts,dts,flags,data",
        "-of", "json", video], text=True, timeout=30))
    stream, packets = info["streams"][0], info["packets"]
    width, height = stream["width"], stream["height"]
    extra = unhex(stream["extradata"])
    if not extra or extra[0] != 1 or len(extra) < 23:
        raise RuntimeError("the HEVC probe requires an HEVC fixture clip with an hvcC record")
    bit_depth = 8 + (extra[17] & 7)
    if bit_depth not in (8,10) or bit_depth != 8 + (extra[18] & 7) or (extra[16] & 3) != 1:
        raise RuntimeError("expected eight- or ten-bit HEVC 4:2:0")
    full_range = bit_depth == 10 and stream.get("color_range") == "pc"
    pts = []
    with path.open("wb") as output:
        output.write(b"MNV1" + struct.pack("<IIII", width, height, len(packets), len(extra)) + extra)
        for packet in packets:
            data = unhex(packet["data"])
            pts.append(int(packet["pts"]))
            output.write(struct.pack("<IIqq", len(data), int("K" in packet["flags"]),
                                     int(packet["pts"]), int(packet.get("dts", packet["pts"]))))
            output.write(data)
    reference = subprocess.check_output([
        "ffmpeg", "-v", "error", "-nostdin", "-threads", "1", "-i", video,
        "-map", "0:v:0", "-an", "-pix_fmt", "p010le" if bit_depth == 10 else "nv12",
        "-f", "framemd5", "-"],
        text=True, timeout=60)
    hashes = [line.split(",")[-1].strip() for line in reference.splitlines() if not line.startswith("#")]
    if len(hashes) != len(packets):
        raise RuntimeError("fixture packets and decoded frame counts differ")
    return width, height, bit_depth, full_range, pts, hashes


def main():
    if len(sys.argv) != 5:
        raise SystemExit(__doc__)
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        return 77
    mine, runtime, probe = (str(Path(p).resolve()) for p in sys.argv[1:4])
    video = str(Path(sys.argv[4]).resolve())
    if not os.access(os.environ.get("MINE_VAAPI_DEVICE", "/dev/dri/renderD128"), os.R_OK | os.W_OK):
        return 77
    with tempfile.TemporaryDirectory(prefix="mine-vt-hevc-") as directory:
        path = Path(directory) / "packets.bin"
        width, height, depth, full_range, pts, reference = fixture(video, path)
        frame_bytes = width * height * 3 // 2 * (2 if depth == 10 else 1)
        backend = os.environ.get("MINE_VT_HEVC_BACKEND")
        if backend not in (None, "vaapi", "vulkan"):
            raise ValueError("MINE_VT_HEVC_BACKEND must be vaapi or vulkan")
        environment = dict(os.environ, MINE_RUNTIME=runtime)
        if backend:
            environment["MINE_TRACE_CGL"] = "1"
        with tempfile.TemporaryFile() as error:
            process = None
            try:
                start = time.monotonic()
                argv = [mine, "run", probe, str(path)]
                if full_range:
                    argv.append("full")
                process = subprocess.Popen(argv, env=environment, stdout=subprocess.PIPE, stderr=error)
                seen = []
                deadline = start + 90
                while True:
                    header = exact(process.stdout, 28, deadline, eof=True)
                    if header is None:
                        break
                    phase, index, w, h, size, timestamp = struct.unpack("<IIIIIq", header)
                    if (w, h) != (width, height) or size != frame_bytes or index >= len(pts):
                        raise RuntimeError("invalid HEVC VT output dimensions or token index")
                    raw = exact(process.stdout, size, deadline)
                    digest = hashlib.md5(raw)
                    if timestamp != pts[index] or digest.hexdigest() != reference[index]:
                        raise RuntimeError("HEVC hardware pixel/PTS mismatch: phase=%d index=%d" % (phase, index))
                    seen.append((phase, index))
                process.wait(timeout=5)
                expected = [(0, i) for i in range(len(pts))] + [(1, i) for i in range(32)] + [(2, i) for i in range(64)]
                if process.returncode or seen != expected:
                    raise RuntimeError("HEVC VT probe failed or frames were lost/reordered: %d/%d"
                                       % (len(seen), len(expected)))
                error.seek(0)
                diagnostic = error.read().decode(errors="replace")
                if backend and ((" with VAAPI " if backend == "vaapi" else " with Vulkan Video ") not in diagnostic):
                    raise RuntimeError("did not observe the requested HEVC backend")
                print(json.dumps({"hevc_hardware_frames_bitexact": len(pts),
                    "hevc_seek_replay_bitexact": 32, "hevc_invalidate_rebuild_bitexact": 64,
                    "bit_depth": depth, "full_range": full_range, "backend": backend,
                    "all_output_tokens_pts_matched": True,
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
