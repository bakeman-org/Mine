#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise named NSXPC service publication in separate Mach-O processes."""

import os
from pathlib import Path
import select
import signal
import subprocess
import sys
from tempfile import TemporaryDirectory


def build(clang, linker, runtime, arch, scratch, source="nsxpc_mach_service.m", frameworks=(), includes=()):
    root = Path(__file__).resolve().parents[2]
    object_headers = (runtime.parent if arch == "x86_64" else
                      runtime.parent.parent / "arm64-objects") / "objc-headers"
    clang_headers = Path(subprocess.check_output([clang, "-print-resource-dir"],
                                                text=True).strip()) / "include"
    obj = scratch / f"{arch}.o"
    subprocess.run([clang, "-target", f"{arch}-apple-macos11.0", "-nostdinc",
                    "-isystem", root / "sdk/include", "-isystem", object_headers,
                    "-isystem", clang_headers, *[arg for path in includes for arg in ("-isystem", path)],
                    "-fblocks", "-c",
                    Path(__file__).with_name("guest") / source,
                    "-o", obj], check=True)
    image = scratch / arch
    subprocess.run([linker, "-arch", arch, "-platform_version", "macos", "11.0", "15.6",
                    "-no_fixup_chains", "-Z", "-syslibroot", runtime, obj,
                    "-F", runtime / "System/Library/Frameworks", "-framework", "Foundation",
                    *[arg for name in frameworks for arg in ("-framework", name)],
                    runtime / "usr/lib/libobjc.A.dylib", runtime / "usr/lib/libSystem.B.dylib",
                    "-o", image], check=True)
    return image


def main():
    mine, runtime, x86_clang, arm_clang, linker = map(Path, sys.argv[1:])
    with TemporaryDirectory(prefix="mine-named-xpc-") as temporary:
        scratch = Path(temporary)
        x86 = build(x86_clang, linker, runtime, "x86_64", scratch)
        arm = build(arm_clang, linker, runtime / "arm64", "arm64", scratch)
        isolated = scratch / "isolated"
        isolated.mkdir(mode=0o700)
        env = dict(os.environ, XDG_RUNTIME_DIR=temporary)
        name = "org.mine.tests.named-xpc"

        def command(image, mode, *args):
            return [mine, "run", "--arch", image.name, "--runtime", runtime,
                    image, mode, name, *map(str, args)]

        def run(image, mode, *args, environment=env):
            result = subprocess.run(command(image, mode, *args), env=environment,
                                    capture_output=True, text=True, timeout=15)
            if result.returncode:
                raise RuntimeError(f"{image.name} {mode}: exit {result.returncode}\n"
                                   f"{result.stdout}{result.stderr}")

        run(x86, "absent")
        for index, server_image in enumerate((x86, arm)):
            server = subprocess.Popen(command(server_image, "server"), env=env,
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                      text=True, start_new_session=True)
            try:
                if not select.select([server.stdout], [], [], 15)[0]:
                    raise RuntimeError("named listener never became ready")
                ready = server.stdout.readline().strip().split()
                if len(ready) != 2 or ready[0] != "READY":
                    raise RuntimeError(f"{server_image.name} listener failed to publish: {ready}")
                guest_pid = int(ready[1])
                run(arm if server_image == x86 else x86, "duplicate")
                run(x86, "client", guest_pid)
                run(arm, "client", guest_pid)
                run(arm, "privileged")
                run(x86, "absent", environment=dict(env, XDG_RUNTIME_DIR=str(isolated)))
                if index == 0:
                    os.kill(guest_pid, signal.SIGKILL)
                    server.wait(timeout=15)
                else:
                    server.communicate(input="q\n", timeout=15)
                    if server.returncode:
                        raise RuntimeError(f"listener shutdown failed: {server.returncode}")
            finally:
                if server.poll() is None:
                    os.killpg(server.pid, signal.SIGKILL)
                    server.wait(timeout=15)
            run(arm, "absent")
    print("Named NSXPC RPC, duplicate names, namespaces and process-exit recovery passed on both architectures.")


if __name__ == "__main__":
    main()
