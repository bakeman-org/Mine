#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Capture an idle V4L2 loopback and a concurrently running private Pulse monitor."""

from array import array
from contextlib import contextmanager
import math
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory
import time

from check_audio_unit_cancel import CONFIG as PRIVATE_PULSE_CONFIG
from check_coremediaio_camera import device_format, send_frames
from check_nsxpc_mach_service import build


SINK = "mine_private_reconnect_sink"
CORE = "mine-reconnect-core"
PLAYER = "MineOwnedCaptureTone"
RECORDER = "Mine audio capture"
SOURCE_ID = f"pulse:{SINK}.monitor"
RATE = 44100


def terminate(process, group=False):
    if process.poll() is None:
        send = (lambda value: os.killpg(process.pid, value)) if group else process.send_signal
        try:
            send(signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            process.wait(timeout=3)
        except subprocess.TimeoutExpired:
            try:
                send(signal.SIGKILL)
            except ProcessLookupError:
                pass
            process.wait(timeout=3)


def call(env, *args):
    return subprocess.run(args, env=env, capture_output=True, text=True, timeout=4)


@contextmanager
def private_pulse(path, tone):
    path.mkdir()
    runtime = path / "pipewire"
    runtime.mkdir(mode=0o700)
    socket = runtime / "pulse-native"
    config = path / "capture.conf"
    config.write_text(PRIVATE_PULSE_CONFIG.replace("@PULSE_SOCKET@", str(socket)))
    omitted = {
        "DBUS_SESSION_BUS_ADDRESS", "PIPEWIRE_CONFIG_DIR", "PIPEWIRE_CONFIG_PREFIX",
        "PIPEWIRE_CONFIG_NAME", "PIPEWIRE_REMOTE", "PIPEWIRE_RUNTIME_DIR", "PULSE_COOKIE",
        "PULSE_SERVER", "PULSE_SINK", "PULSE_SOURCE", "PULSE_RUNTIME_PATH",
    }
    env = {key: value for key, value in os.environ.items() if key not in omitted}
    for key in ("HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"):
        local = path / key.lower()
        local.mkdir()
        env[key] = str(local)
    env.update(XDG_RUNTIME_DIR=str(runtime), PIPEWIRE_RUNTIME_DIR=str(runtime),
               PIPEWIRE_REMOTE=CORE, PULSE_SERVER=f"unix:{socket}", PULSE_SINK=SINK,
               PULSE_SOURCE=f"{SINK}.monitor", PULSE_RUNTIME_PATH=str(runtime), LC_ALL="C")
    with (path / "pipewire.stderr").open("w") as log:
        server = subprocess.Popen(["pipewire", "-c", config], env=env, stdout=subprocess.DEVNULL, stderr=log)
        try:
            deadline = time.monotonic() + 6
            while time.monotonic() < deadline and server.poll() is None:
                if socket.is_socket() and SINK in call(env, "pactl", "list", "short", "sources").stdout:
                    break
                time.sleep(.025)
            else:
                raise RuntimeError(f"Private Pulse server did not publish its monitor\n{(path / 'pipewire.stderr').read_text()}")
            with (path / "tone.stderr").open("w") as tone_log, tone.open("rb") as pcm:
                player = subprocess.Popen([
                    "pacat", "--playback", "--raw", "--format=float32le", f"--rate={RATE}", "--channels=2",
                    f"--device={SINK}", f"--client-name={PLAYER}", f"--stream-name={PLAYER}",
                    "--latency-msec=25", "--process-time-msec=10",
                ], env=env, stdin=pcm, stdout=subprocess.DEVNULL, stderr=tone_log)
                try:
                    yield env, server, player
                finally:
                    terminate(player)
        finally:
            terminate(server)


def wire_streams(env):
    outputs = call(env, "pw-link", "--output").stdout.splitlines()
    inputs = call(env, "pw-link", "--input").stdout.splitlines()
    active = set()
    origin = None
    for line in call(env, "pw-link", "--links").stdout.splitlines():
        if line.startswith("  |-> "):
            active.add((origin, line.removeprefix("  |-> ")))
        elif not line.startswith(" "):
            origin = line
    for channel in ("FL", "FR"):
        playback = f"{SINK}:playback_{channel}"
        monitor = f"{SINK}:monitor_{channel}"
        producers = [port for port in outputs if port.startswith(f"{PLAYER}:") and port.endswith(f"_{channel}")]
        consumers = [port for port in inputs if port.startswith(f"{RECORDER}:") and port.endswith(f"_{channel}")]
        links = [(source, playback) for source in producers if playback in inputs]
        links.extend((monitor, target) for target in consumers if monitor in outputs)
        # A recreated recorder can reuse the previous port names. Inspect the
        # live graph so it gets wired even when the old names are unchanged.
        for source, target in links:
            if (source, target) not in active:
                call(env, "pw-link", source, target)


def write_tone(path, seconds=32):
    # Integral cycles in a one-second block make repetition phase continuous.
    wave = array("f", (0.35 * math.sin(2 * math.pi * frequency * i / RATE)
                       for i in range(RATE) for frequency in (523, 997)))
    if sys.byteorder != "little":
        wave.byteswap()
    path.write_bytes(wave.tobytes() * seconds)


def run_guest(command, path, env, server, player, *, disconnect_marker="DISCONNECT PRIVATE PULSE", timeout=28):
    stdout, stderr = path / "guest.stdout", path / "guest.stderr"
    with stdout.open("w") as out, stderr.open("w") as err:
        guest = subprocess.Popen(command, env=env, stdout=out, stderr=err, start_new_session=True)
        try:
            disconnected = False
            deadline = time.monotonic() + timeout
            while guest.poll() is None:
                if time.monotonic() >= deadline:
                    raise RuntimeError("Guest capture timed out")
                if not disconnected and disconnect_marker and disconnect_marker in stdout.read_text():
                    terminate(server)
                    disconnected = True
                if not disconnected:
                    if server.poll() is not None or player.poll() is not None:
                        raise RuntimeError("Private audio server or tone generator exited early")
                    wire_streams(env)
                time.sleep(.04)
            if guest.returncode or (disconnect_marker and not disconnected):
                raise RuntimeError(f"Guest capture returned {guest.returncode}")
            return stdout.read_text().strip()
        except (RuntimeError, subprocess.TimeoutExpired) as error:
            raise RuntimeError(f"{error}\n{stdout.read_text()}{stderr.read_text()}\n"
                               f"PipeWire tone: {(path / 'tone.stderr').read_text()}") from error
        finally:
            terminate(guest, group=True)


def main():
    synchronized = sys.argv[1:2] == ["--synchronizer"]
    arguments = sys.argv[2:] if synchronized else sys.argv[1:]
    mine, runtime, x86, arm, linker = (Path(value).absolute() for value in arguments)
    selected = os.environ.get("MINE_TEST_V4L2_LOOPBACK")
    if not selected or any(not shutil.which(tool) for tool in ("pipewire", "pacat", "pactl", "pw-link")):
        print("Capture sync test requires an explicit MINE_TEST_V4L2_LOOPBACK and private Pulse tools")
        return 77
    node = Path(selected).resolve(strict=True)
    if not re.fullmatch(r"/dev/video\d+", str(node)) or not os.access(node, os.R_OK | os.W_OK):
        raise RuntimeError("Selected loopback must be a readable, writable /dev/video node")
    geometry = device_format(node)
    if not geometry:
        print("Selected loopback is busy or lacks a supported existing packed-pixel format")
        return 77
    width, height, *_, packed = geometry
    with TemporaryDirectory(prefix="mine-avsync-") as directory:
        work = Path(directory)
        tone = work / "stereo.f32"
        write_tone(tone)
        guests = [build(compiler, linker, root, arch, work, "avcapture_av_sync.m",
                        ("CoreFoundation", "CoreMedia", "CoreVideo", "AVFoundation"),
                        includes=(runtime.parent / "dispatch-source",))
                  for arch, compiler, root in (("x86_64", x86, runtime), ("arm64", arm, runtime / "arm64"))]
        with send_frames(node, geometry):
            for guest in guests:
                path = work / f"{guest.name}-pulse"
                with private_pulse(path, tone) as (env, server, player):
                    command = [mine, "run", "--arch", guest.name, "--runtime", runtime, guest,
                               node, SOURCE_ID, str(width), str(height), "yuv" if packed else "bgra"]
                    if synchronized:
                        command.append("synchronizer")
                    result = run_guest(command, path, env, server, player)
                    print(f"{guest.name}:\n{result}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
