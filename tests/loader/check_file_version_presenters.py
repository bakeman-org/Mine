#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify local and cross-ABI NSFileVersion presenter delivery."""

import os
from pathlib import Path
import select
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_nsxpc_mach_service import build


def wait_event(process):
    if not select.select([process.stdout], [], [], 8)[0]:
        raise RuntimeError("Timed out waiting for file version callback")
    line = process.stdout.readline().decode().strip()
    if not line:
        diagnostics = os.read(process.stderr.fileno(), 16000) if select.select(
            [process.stderr], [], [], 0)[0] else b""
        raise RuntimeError(f"Presenter exited without a callback: {diagnostics!r}")
    return line


def check_pair(process, activity, identifier, available):
    observed = {wait_event(process), wait_event(process)}
    expected = {f"{activity} {kind} {identifier} {available}" for kind in ("item", "subitem")}
    if observed != expected:
        raise RuntimeError(f"Expected {expected}, got {observed}")


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-file-version-presenters-") as temporary:
        root = Path(temporary)
        images = {
            "x86_64": build(x86_clang, linker, runtime, "x86_64", root, "file_version_presenters.m"),
            "arm64": build(arm_clang, linker, runtime / "arm64", "arm64", root, "file_version_presenters.m"),
        }
        for producer, listener in (("x86_64", "arm64"), ("arm64", "x86_64")):
            scenario = root / f"{producer}-test"
            ancestor = scenario / "ancestor"
            nested = ancestor / "nested"
            nested.mkdir(parents=True)
            document = nested / "versioned.txt"
            document.write_text("current content")
            source = scenario / "source"
            source.write_text("actual snapshot data")
            unrelated = scenario / "unrelated"
            unrelated.mkdir()
            env = dict(os.environ, XDG_DATA_HOME=str(scenario / "data"))

            def command(arch, mode, *args):
                return [mine, "run", "--arch", arch, "--runtime", runtime, images[arch], mode, document, *args]

            def run(arch, mode, *args):
                result = subprocess.run(command(arch, mode, *args), env=env, text=True,
                                        capture_output=True, timeout=15)
                if result.returncode:
                    raise RuntimeError(f"{arch} {mode}: exit {result.returncode}\n"
                                       f"{result.stdout}{result.stderr}")
                return result.stdout.strip()

            local = [line.split() for line in run(producer, "local", source).splitlines()]
            assert [row[:2] for row in local] == [["gain", "item"], ["lose", "item"]], local
            assert local[0][2] == local[1][2] and [row[3] for row in local] == ["0", "0"], local

            remote = subprocess.Popen(command(listener, "listen", ancestor, unrelated), env=env,
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                      start_new_session=True, bufsize=0)
            try:
                assert wait_event(remote) == "registered"
                direct = run(producer, "direct", source)
                check_pair(remote, "gain", direct, 1)
                run(producer, "remove", direct)
                check_pair(remote, "lose", direct, 0)
                batch = run(producer, "batch", source)
                check_pair(remote, "gain", batch, 0)
                check_pair(remote, "lose", batch, 0)
                run(producer, "missing", scenario / "missing-source")
                remote.stdin.write(b"q")
                assert wait_event(remote) == "total 4 4"
                assert remote.wait(timeout=8) == 0
            finally:
                if remote.poll() is None:
                    os.killpg(remote.pid, signal.SIGKILL)
                    remote.wait(timeout=5)
                remote.stdin.close()
                remote.stdout.close()
                remote.stderr.close()
            assert document.read_text() == "current content"
            print(f"{producer} -> {listener}: ordered exact/subitem gain and loss, live and removed versions, "
                  "same-process originator notification and failed mutation suppression passed")


if __name__ == "__main__":
    main()
