#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Run real Mach-O clients and servers on opposite guest architectures."""

import os
from pathlib import Path
import select
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory


def compile_probe(clang, linker, runtime, arch, temporary, name="mach_bootstrap_rights.c"):
    source = Path(__file__).with_name("guest") / name
    sdk = source.parents[3] / "sdk/include"
    builtins = Path(subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()) / "include"
    obj = temporary / f"{arch}.o"
    subprocess.run([clang, "-target", f"{arch}-apple-macos11.0", "-nostdinc",
                    "-isystem", sdk, "-isystem", builtins, "-O2", "-c", source, "-o", obj], check=True)
    executable = temporary / arch
    subprocess.run([linker, "-arch", arch, "-platform_version", "macos", "11.0", "15.6",
                    "-no_fixup_chains", "-Z", "-syslibroot", runtime, obj,
                    runtime / "usr/lib/libSystem.B.dylib", "-o", executable], check=True)
    return executable


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-mach-rights-") as name:
        temporary = Path(name)
        x86 = compile_probe(x86_clang, linker, runtime, "x86_64", temporary)
        arm = compile_probe(arm_clang, linker, runtime / "arm64", "arm64", temporary)
        environment = dict(os.environ, XDG_RUNTIME_DIR=name)

        def command(image, mode, service):
            return [mine, "run", "--arch", image.name, "--runtime", runtime, image, mode, service]

        for server, client in ((x86, arm), (arm, x86), (x86, x86), (arm, arm)):
            service = f"org.mine.tests.port-rights.{server.name}.{client.name}"
            with subprocess.Popen(command(server, "server", service), env=environment,
                                  stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  text=True, start_new_session=True) as process:
                try:
                    if not select.select([process.stdout], [], [], 12)[0] or process.stdout.readline().strip() != "READY":
                        if process.poll() is not None:
                            print(process.stderr.read(), file=sys.stderr)
                        raise RuntimeError(f"{server.name} server did not publish {service}")
                    result = subprocess.run(command(client, "client", service), env=environment,
                                            capture_output=True, text=True, timeout=28)
                    _, stderr = process.communicate(timeout=8)
                    if process.returncode or result.returncode:
                        raise RuntimeError(f"{service}: server={process.returncode}, client={result.returncode}\n"
                                           f"{stderr}{result.stdout}{result.stderr}")
                finally:
                    if process.poll() is None:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait(timeout=10)
    print("Cross-process Mach port descriptors, forwarding and concurrent reply rights passed.")


if __name__ == "__main__":
    main()
