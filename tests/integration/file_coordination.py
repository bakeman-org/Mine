#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify file coordinator leases and presenter callbacks between real guests."""
import argparse
from contextlib import contextmanager
from pathlib import Path
import select
import subprocess
import tempfile


def require_event(process, expected):
    if not select.select([process.stdout], [], [], 8)[0]:
        raise AssertionError(f"Timed out waiting for {expected!r}")
    actual = process.stdout.readline().strip()
    if actual != expected.encode():
        raise AssertionError(f"Expected {expected!r}, observed {actual!r}")


@contextmanager
def guest(command, *args):
    process = subprocess.Popen([*command, *args], stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0)
    try:
        yield process
    finally:
        if process.poll() is None:
            process.stdin.close()
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=3)
        error = process.stderr.read().decode(errors="replace")
        process.stdout.close()
        process.stderr.close()
        process.stdin.close()
        if error:
            print(error, end="")


def run(command, *args):
    result = subprocess.run([*command, *args], capture_output=True, text=True, timeout=12)
    if result.returncode:
        raise AssertionError(f"{args}: {result.returncode}\n{result.stdout}{result.stderr}")
    return result.stdout


def expect(process, *events):
    for event in events:
        require_event(process, event)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("mine", "runtime", "probe"):
        parser.add_argument("--" + name, type=Path, required=True)
    parser.add_argument("--arch", choices=("x86_64", "arm64"))
    parser.add_argument("--presenter-arch", choices=("x86_64", "arm64"))
    parser.add_argument("--presenter-probe", type=Path)
    args = parser.parse_args()
    def launch(probe, arch):
        command = [str(args.mine.resolve()), "run"]
        if arch:
            command += ["--arch", arch]
        return command + ["--runtime", str(args.runtime.resolve()), str(probe.resolve())]

    command = launch(args.probe, args.arch)
    presenter_command = launch(args.presenter_probe or args.probe, args.presenter_arch or args.arch)
    assert "callbacks, locks, batch" in run(command)
    with tempfile.TemporaryDirectory(prefix="mine-presenter-test-") as tmp:
        original = Path(tmp) / "original"
        moved = Path(tmp) / "moved"
        original.write_text("before")
        with guest(presenter_command, "--present", original, "normal") as presenter:
            expect(presenter, "registered")
            run(command, "--remote", original, "read")
            expect(presenter, "save", "reader", "reacquired")
            assert original.read_text() == "presenter saved"

            run(command, "--remote", original, "write")
            expect(presenter, "writer", "reacquired", "changed")
            assert original.read_text() == "client wrote"

            run(command, "--remote", original, "move", moved)
            expect(presenter, "writer", "reacquired", "moved")
            assert not original.exists() and moved.read_text() == "client wrote"

            with guest(command, "--hold", moved, "read", "30000") as client:
                expect(presenter, "reader")
                if not select.select([client.stdout], [], [], 8)[0]:
                    raise AssertionError("The doomed reader never entered its accessor")
                assert client.stdout.readline().startswith(b"begin ")
                client.kill()
                client.wait(timeout=3)
            expect(presenter, "reacquired")
            run(command, "--remote", moved, "delete")
            expect(presenter, "delete", "writer", "reacquired")
            assert not moved.exists()
            presenter.stdin.close()
            assert presenter.wait(timeout=4) == 0

        original.write_text("untouched")
        with guest(presenter_command, "--present", original, "reject") as presenter:
            expect(presenter, "registered")
            run(command, "--remote", original, "reject")
            expect(presenter, "save")
            assert original.read_text() == "untouched"
            presenter.kill()
            presenter.wait(timeout=3)
        assert "client complete" in run(command, "--remote", original, "plain")

        with guest(presenter_command, "--present", original, "delay") as presenter:
            expect(presenter, "registered")
            with guest(command, "--remote", original, "cancel") as client:
                expect(presenter, "reader")
                client.stdin.write(b"c")
                expect(client, "client complete")
                assert client.wait(timeout=4) == 0
            original.with_suffix(".grant").touch()
            expect(presenter, "reacquired")
            presenter.stdin.close()
            assert presenter.wait(timeout=4) == 0

    print("cross-process file presenter save, relinquish, change, move, delete, rejection, cancellation and peer exit passed")


if __name__ == "__main__":
    main()
