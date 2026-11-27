# SPDX-License-Identifier: MIT
"""Run the real client on a private AF_UNIX Wayland socket, including in bwrap."""
from contextlib import contextmanager
import os
import select
import subprocess
import sys
import tempfile

@contextmanager
def test_compositor(executable, *arguments):
    with tempfile.TemporaryDirectory(prefix="mine-display-") as runtime_dir:
        display_env = {"XDG_RUNTIME_DIR": runtime_dir, "WAYLAND_DISPLAY": "mine-fixture"}
        with subprocess.Popen([str(executable), *map(str, arguments)], env=dict(os.environ, **display_env),
                              stdout=subprocess.PIPE, text=True) as server:
            try:
                if not select.select([server.stdout], [], [], 5)[0] or server.stdout.readline().strip() != "ready":
                    raise RuntimeError("test compositor did not create its socket")
                yield display_env
                if server.wait(timeout=5):
                    raise RuntimeError("compositor rejected the guest's Wayland requests or pixels")
            finally:
                if server.poll() is None:
                    server.kill()
                    server.wait()

if __name__ == "__main__":
    with test_compositor(sys.argv[1]) as env:
        subprocess.run(sys.argv[2:], env=dict(os.environ, **env), check=True, timeout=10)
