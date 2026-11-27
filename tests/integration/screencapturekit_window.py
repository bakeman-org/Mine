#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check own-window ScreenCaptureKit streams and screenshots in a private virtual KWin session.

Run after building Mine and both guest runtimes:
  python3 tests/integration/screencapturekit_window.py --build build --output NEW_DIR
Requires kwin_wayland, dbus-run-session, wayland-info, and kscreen-doctor at 2×.
"""
import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import re
import signal
import subprocess
import sys
import tempfile
import time


ROOT = Path(__file__).resolve().parents[2]
SOCKET = "mine-window-capture"


def compositor_child(width="800", height="600", socket=SOCKET):
    runtime = Path(os.environ["XDG_RUNTIME_DIR"])
    (runtime / "bus-address").write_text(os.environ["DBUS_SESSION_BUS_ADDRESS"])
    (runtime / "kwin-pid").write_text(str(os.getpid()))
    os.execvp("kwin_wayland", ["kwin_wayland", "--virtual", "--no-lockscreen",
              "--no-global-shortcuts", "--no-kactivities", "--width", width,
              "--height", height, "--socket", socket])


def compile_guest(args, arch):
    arm = arch == "arm64"
    compiler = args.arm_clang if arm else args.clang
    minimum = "11.0" if arm else "10.13"
    headers = args.build / ("arm64-objects" if arm else "")
    dispatch = "dispatch-source-objc" if arm else "dispatch-source"
    runtime = args.runtime / (arch if arm else "")
    resource = Path(subprocess.check_output([compiler, "-print-resource-dir"],
                                           text=True).strip())
    source = Path(__file__).with_suffix(".m")
    program = args.output / f"window-capture-{arch}"
    obj = program.with_suffix(".o")
    subprocess.run([compiler, "-target", f"{arch}-apple-macos{minimum}",
                    "-nostdinc", "-isystem", resource / "include",
                    "-I", ROOT / "sdk/include", "-I", headers / "objc-headers",
                    "-I", headers / dispatch, "-I", ROOT / "src/runtime/objc/include",
                    "-ffreestanding", "-fno-builtin", "-fno-stack-protector",
                    "-fblocks", "-fobjc-exceptions", "-fno-objc-arc",
                    "-Wno-nullability-completeness", "-O1", "-c", source, "-o", obj],
                   check=True)
    command = [args.ld, "-arch", arch, "-platform_version", "macos", minimum, "15.6",
               "-Z", "-syslibroot", runtime, "-F", runtime / "System/Library/Frameworks",
               "-no_fixup_chains", "-e", "_main", obj]
    for framework in ("AppKit", "Foundation", "CoreFoundation", "CoreGraphics", "CoreMedia", "CoreVideo",
                      "ScreenCaptureKit"):
        command += ["-framework", framework]
    system = runtime / "usr/lib"
    command += [system / "libobjc.A.dylib", system / "system/libdispatch.dylib",
                system / "libSystem.B.dylib", "-o", program]
    subprocess.run(command, check=True)
    return program


def test_session(args, env, programs):
    for program in programs:
        for path in ("shm", "gpu"):
            log = args.output / f"{program.name}-{path}.log"
            with log.open("w") as stream:
                result = subprocess.run([args.mine, "run", program], env=dict(
                    env, MINE_RUNTIME=str(args.runtime), MINE_GPU_UI=str(int(path == "gpu")),
                    MINE_TRACE_GPU_UI="1"), stdout=stream, stderr=stream, timeout=40)
            output = log.read_text(errors="replace")
            match = re.search(r"ScreenCaptureKit window frames=\d+ colors=3 close=-\d+ scale=(\d+) screenshots=2 screenshotErrors=1", output)
            if result.returncode or not match or int(match[1]) != args.scale:
                raise RuntimeError(f"{program.name} {path} failed; see {log}")
            lines = re.findall(r"mine: GPU UI window=(\d+).*?readbacks=(\d+)", output)
            readbacks = {}
            for window, count in lines:
                readbacks.setdefault(window, []).append(int(count))
            if path == "gpu" and (len(readbacks) != 2 or any(row[0] for row in readbacks.values()) or
                                  sum(any(row) for row in readbacks.values()) != 1):
                raise RuntimeError(f"Expected GPU readback only on the subscribed window; see {log}")
            if path == "shm" and lines:
                raise RuntimeError(f"Expected the Wayland SHM path; see {log}")
            print(f"{program.name} {path}: {match[0]}", flush=True)


def set_output_scale(output, scale, env):
    log = output / "kscreen.log"
    with log.open("w") as stream:
        for attempt in range(3):
            result = subprocess.run(["kscreen-doctor", f"output.Virtual-0.scale.{scale}"],
                    timeout=10, env=dict(env, QT_QPA_PLATFORM="wayland", QT_QPA_PLATFORMTHEME="",
                                          KSCREEN_BACKEND="KWayland",
                                          QT_WAYLAND_SHELL_INTEGRATION="xdg-shell"),
                    stdout=stream, stderr=stream)
            if result.returncode == 0:
                return
            if attempt < 2:
                time.sleep(.3)
    raise RuntimeError(f"Could not set the private output scale; see {log}")


@contextmanager
def private_wayland_session(output, scale, size=(800, 600), *, input_capture=False):
    with tempfile.TemporaryDirectory(prefix="mine-window-capture-",
                                     ignore_cleanup_errors=True) as temporary:
        runtime = Path(temporary)
        env = dict(os.environ)
        for key in ("WAYLAND_DISPLAY", "WAYLAND_SOCKET", "DISPLAY", "XAUTHORITY",
                    "DBUS_SESSION_BUS_ADDRESS", "DBUS_STARTER_ADDRESS", "DBUS_STARTER_BUS_TYPE",
                    "SESSION_MANAGER", "XDG_SESSION_ID", "EGL_PLATFORM", "QT_IM_MODULE"):
            env.pop(key, None)
        for key in ("HOME", "XDG_RUNTIME_DIR", "XDG_CONFIG_HOME", "XDG_DATA_HOME",
                    "XDG_CACHE_HOME", "XDG_STATE_HOME"):
            folder = runtime if key == "XDG_RUNTIME_DIR" else runtime / key.lower()
            folder.mkdir(mode=0o700, exist_ok=True)
            env[key] = str(folder)
        env.update(QT_QPA_PLATFORM="offscreen", QT_QPA_PLATFORMTHEME="kde", QT_STYLE_OVERRIDE="Fusion",
                   GIO_USE_VFS="local", KWIN_COMPOSE="O2", MINE_ISOLATED_UI="1",
                   XDG_CURRENT_DESKTOP="KDE", XDG_SESSION_TYPE="wayland")
        socket = "mine-ui-test" if input_capture else SOCKET
        compositor_env = dict(env)
        if input_capture:
            compositor_env.update(KWIN_SCREENSHOT_NO_PERMISSION_CHECKS="1",
                                  KWIN_WAYLAND_NO_PERMISSION_CHECKS="1")
        with (output / "kwin.log").open("w") as stream:
            server = subprocess.Popen(["dbus-run-session", "--", sys.executable,
                                       str(Path(__file__).resolve()), "--compositor-child",
                                       str(size[0]), str(size[1]), socket],
                                      env=compositor_env, stdout=stream, stderr=stream,
                                      start_new_session=True)
            try:
                deadline = time.monotonic() + 20
                while True:
                    if server.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError(f"Private KWin did not initialize (exit {server.poll()})")
                    if (runtime / socket).is_socket():
                        with (output / "wayland-info.log").open("w+") as probe_log:
                            try:
                                probe = subprocess.run(["wayland-info"],
                                        env=dict(env, WAYLAND_DISPLAY=socket), stdout=probe_log,
                                        stderr=probe_log, timeout=3)
                            except subprocess.TimeoutExpired:
                                continue
                            probe_log.seek(0)
                            if probe.returncode == 0 and "xdg_wm_base" in probe_log.read():
                                break
                    time.sleep(.05)
                env["WAYLAND_DISPLAY"] = socket
                env["DBUS_SESSION_BUS_ADDRESS"] = (runtime / "bus-address").read_text()
                if scale > 1:
                    set_output_scale(output, scale, env)
                yield env
            finally:
                if server.poll() is None:
                    try:
                        os.kill(int((runtime / "kwin-pid").read_text()), signal.SIGTERM)
                    except (FileNotFoundError, ProcessLookupError):
                        os.killpg(server.pid, signal.SIGTERM)
                    try:
                        server.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(server.pid, signal.SIGKILL)
                        server.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--build", type=Path, default=ROOT / "build")
    parser.add_argument("--mine", type=Path)
    parser.add_argument("--runtime", type=Path)
    parser.add_argument("--clang", type=Path, default=ROOT / ".cache/llvm-build/bin/clang")
    parser.add_argument("--arm-clang", default="clang")
    parser.add_argument("--ld", type=Path, default=ROOT / ".cache/llvm-build/bin/ld64.lld")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--scale", default=2, choices=(1, 2), type=int)
    args = parser.parse_args()
    args.build = args.build.resolve(strict=True)
    args.mine = (args.mine or args.build / "bin/mine").resolve(strict=True)
    args.runtime = (args.runtime or args.build / "runtime").resolve(strict=True)
    args.output = args.output.resolve()
    args.output.mkdir(parents=True, exist_ok=False)
    programs = [compile_guest(args, arch) for arch in ("x86_64", "arm64")]
    with private_wayland_session(args.output, args.scale) as env:
        test_session(args, env, programs)


if __name__ == "__main__":
    if sys.argv[1:2] == ["--compositor-child"]:
        compositor_child(*sys.argv[2:])
    else:
        main()
