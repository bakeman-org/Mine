#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Inject input and read reported presentation timestamps on an owned KWin output."""

from contextlib import contextmanager
import json
import os
from pathlib import Path
import select
import shlex
import signal
import subprocess
import time


def raw_time():
    return time.clock_gettime_ns(time.CLOCK_MONOTONIC_RAW)


def compile_input(protocol, output):
    source = Path(__file__).with_name("wayland_input.c")
    header, wire, executable = (output / name for name in
                                ("fake-input-client.h", "fake-input.c", "wayland-input"))
    subprocess.run(["wayland-scanner", "client-header", protocol, header], check=True)
    subprocess.run(["wayland-scanner", "private-code", protocol, wire], check=True)
    flags = subprocess.check_output(["pkg-config", "--cflags", "--libs", "wayland-client"], text=True)
    subprocess.run(["cc", "-O2", "-Wall", "-Wextra", "-I", output, source,
                    wire, *shlex.split(flags), "-lm", "-o", executable], check=True)
    return executable


@contextmanager
def owned_process(command, *, env, **kwargs):
    with subprocess.Popen(command, env=env, start_new_session=True, **kwargs) as process:
        try:
            yield process
        finally:
            if process.poll() is None:
                try:
                    os.killpg(process.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
                try:
                    process.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
                    process.wait(timeout=5)


def read_reply(process):
    if not select.select([process.stdout], [], [], 4)[0]:
        raise RuntimeError("KWin input helper did not acknowledge the request.")
    reply = process.stdout.readline().strip()
    if not reply:
        raise RuntimeError(f"KWin input helper exited with {process.poll()}.")
    return reply


@contextmanager
def private_input(executable, env):
    with owned_process([executable], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                       text=True) as process:
        if read_reply(process) != "ready":
            raise RuntimeError("KWin fake input protocol is unavailable.")

        def send(command):
            process.stdin.write(command + "\n")
            process.stdin.flush()
            start, end = map(int, read_reply(process).split())
            if start > end:
                raise RuntimeError("KWin input helper timestamps went backwards.")
            return {"command": command, "request_ns": start, "roundtrip_ns": end}

        yield send
        process.stdin.close()
        if process.wait(timeout=4):
            raise RuntimeError("KWin input helper failed to close cleanly.")


def screenshot(executable, path, env):
    start = raw_time()
    capture = subprocess.run([executable, path], env=env, check=True, capture_output=True, timeout=12)
    return {"path": path.name, "capture_request_ns": start, "capture_return_ns": raw_time(),
            "output": json.loads(capture.stdout)}


def presentations(log, category):
    prefix = f"mine: {category} "
    keys = {"window", "type", "seq", "input_seq", "output", "retrace", "flags", "commit"}
    for line in log.splitlines():
        if line.startswith(prefix):
            values = dict(field.split("=", 1) for field in line[len(prefix):].split())
            yield {key: int(value, 0) if key in keys or key.endswith("_ns") else value
                   for key, value in values.items()}


def first_input_frame(rows, action, event_type):
    start, end = action["request_ns"], action["roundtrip_ns"]
    # KWin's seat timestamp has millisecond precision. The round trip
    # bounds generation but receipt on a separately scheduled client may lag.
    matching = [row for row in rows if row["type"] == event_type and
                start - 1_000_000 <= row["input_ns"] <= end + 2_000_000 and
                row["input_ns"] <= row["dispatch_ns"] <= row["submit_ns"] <= row["present_ns"]]
    if len(matching) != 1:
        return None
    frame = matching[0].copy()
    frame["request_to_present_ms"] = (frame["present_ns"] - start) / 1e6
    frame["seat_to_present_ms"] = (frame["present_ns"] - frame["input_ns"]) / 1e6
    frame["seat_to_dispatch_ms"] = (frame["dispatch_ns"] - frame["input_ns"]) / 1e6
    frame["dispatch_to_submit_ms"] = (frame["submit_ns"] - frame["dispatch_ns"]) / 1e6
    frame["submit_to_present_ms"] = (frame["present_ns"] - frame["submit_ns"]) / 1e6
    return frame
