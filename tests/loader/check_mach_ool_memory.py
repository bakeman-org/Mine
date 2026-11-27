#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify Mach-O out-of-line memory ownership in both guest architectures."""

import os
from pathlib import Path
import select
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory

from check_mach_bootstrap_rights import compile_probe


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-mach-ool-") as directory:
        temporary = Path(directory)
        x86 = compile_probe(x86_clang, linker, runtime, "x86_64", temporary, "mach_ool_memory.c")
        arm = compile_probe(arm_clang, linker, runtime / "arm64", "arm64", temporary, "mach_ool_memory.c")
        env = dict(os.environ, XDG_RUNTIME_DIR=directory)

        def command(image, phase, service):
            return [mine, "run", "--arch", image.name, "--runtime", runtime, image, phase, service]

        for guest in (x86, arm):
            subprocess.run(command(guest, "local", "-"), env=env, check=True, timeout=12)

        def across(server, client, cancel=False):
            service = f"org.mine.tests.ool.{server.name}.{client.name}"
            prefix = "cancelled-" if cancel else ""
            with subprocess.Popen(command(server, prefix + "server", service), env=env,
                                  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  text=True, start_new_session=True) as proc:
                try:
                    if not select.select([proc.stdout], [], [], 10)[0] or proc.stdout.readline().strip() != "READY":
                        details = proc.stderr.read() if proc.poll() is not None else ""
                        raise RuntimeError(f"{server.name} fixture did not publish: {details}")
                    if cancel:
                        os.killpg(proc.pid, signal.SIGSTOP)
                    sent = subprocess.run(command(client, prefix + "client", service), env=env,
                                          capture_output=True, text=True, timeout=12)
                    if cancel:
                        os.killpg(proc.pid, signal.SIGCONT)
                    _, received = proc.communicate(input="r" if cancel else None, timeout=10)
                    if sent.returncode or proc.returncode:
                        raise RuntimeError(f"{service}: server={proc.returncode}, client={sent.returncode}\n"
                                           f"{received}{sent.stderr}")
                finally:
                    if proc.poll() is None:
                        os.killpg(proc.pid, signal.SIGKILL)
                        proc.wait(timeout=10)

        for server, client in ((x86, arm), (arm, x86), (x86, x86), (arm, arm)):
            across(server, client)
        across(arm, x86, cancel=True)
        across(x86, arm, cancel=True)

    print("Mach OOL snapshots, moved mappings, mixed rights, kqueue delivery and admission timeouts passed.")


if __name__ == "__main__":
    main()
