#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise guest AudioUnit output against an isolated Pulse monitor.

Usage: check_audio_output.py MINE RUNTIME AUDIO_UNIT_PROBE
Exit 77 means that this host has no usable Pulse server/null-sink module.
"""
import array
import math
import os
from pathlib import Path
import select
import shutil
import subprocess
import sys
import tempfile
import time


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    if not shutil.which("pactl") or not shutil.which("parec"):
        return 77
    mine, runtime, probe = (str(Path(p).resolve()) for p in sys.argv[1:])
    sink = "mine_audio_test_" + str(os.getpid())
    modules = []
    capture = process = None

    def create(name):
        result = subprocess.run(
            ["pactl", "load-module", "module-null-sink", "sink_name=" + name,
             "rate=32000", "channels=2", "format=float32le"],
            text=True, capture_output=True, timeout=5)
        if result.returncode:
            return False
        modules.append(result.stdout.strip())
        return True

    try:
        if not create(sink):
            return 77
        with tempfile.TemporaryDirectory(prefix="mine-audio-test-") as directory:
            recording = Path(directory) / "output.f32"
            with recording.open("wb") as output:
                capture = subprocess.Popen(
                    ["parec", "--device=" + sink + ".monitor", "--latency-msec=10",
                     "--process-time-msec=10", "--format=float32le", "--rate=32000",
                     "--channels=2", "--raw"], stdout=output, stderr=subprocess.PIPE)
                time.sleep(0.2)
                environment = dict(os.environ, PULSE_SINK=sink, MINE_RUNTIME=runtime,
                                   MINE_AUDIO_EXPECT_HOTPLUG="1")
                process = subprocess.Popen([mine, "run", probe], env=environment,
                                           text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
                if not select.select([process.stdout], [], [], 10)[0]:
                    raise RuntimeError("guest audio probe did not start")
                first = process.stdout.readline()
                if "audio probe ready" not in first:
                    stdout, stderr = process.communicate(timeout=5)
                    raise RuntimeError(first + stdout + stderr)
                if not create(sink + "_hotplug"):
                    raise RuntimeError("cannot create the hotplug test sink")
                stdout, stderr = process.communicate(timeout=12)
                if process.returncode:
                    raise RuntimeError(first + stdout + stderr)
                time.sleep(0.2)
                capture.terminate()
                _, capture_error = capture.communicate(timeout=5)
                if capture.returncode:
                    raise RuntimeError(capture_error.decode())
                print(stdout.strip())
            values = array.array("f")
            values.frombytes(recording.read_bytes())
            if sys.byteorder != "little":
                values.byteswap()
            if not values or not all(math.isfinite(v) for v in values):
                raise RuntimeError("no finite PCM received from the guest AudioUnit")
            nonzero = sum(abs(v) > 0.00001 for v in values)
            peak = max(abs(v) for v in values)
            if nonzero < 64000 or not 0.035 < peak < 0.065:
                raise RuntimeError("incorrect stream volume or missing PCM: " +
                                   repr({"nonzero_samples": nonzero, "peak": peak}))
            print("Pulse monitor PCM: nonzero_samples=%d peak=%.6f" % (nonzero, peak))
        return 0
    finally:
        for child in (process, capture):
            if child and child.poll() is None:
                child.kill()
                child.communicate(timeout=5)
        for module in reversed(modules):
            subprocess.run(["pactl", "unload-module", module], check=True, timeout=5)


if __name__ == "__main__":
    sys.exit(main())
