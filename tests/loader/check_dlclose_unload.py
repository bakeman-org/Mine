#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- verify Mine's dlclose image reclamation.

"""Verify dlclose runs finalizers, unmaps images, reloads from scratch, pins
RTLD_NODELETE images and cascades orphaned dependencies.

Usage: check_dlclose_unload.py MINE RUNTIME
Fixtures (plug/user/main) compile at test time with Mine's locked toolchain.
"""
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

SOURCE = Path(__file__).resolve().parent / "guest" / "dlclose"


def main():
    if len(sys.argv) != 3:
        raise SystemExit(__doc__)
    mine, runtime = (Path(p).resolve() for p in sys.argv[1:3])
    clang = Path(os.environ.get("MINE_TEST_CLANG", ""))
    if not clang.is_file():
        candidates = [runtime.resolve().parents[1] / ".cache/llvm-build/bin/clang",
                      Path.cwd() / ".cache/llvm-build/bin/clang"]
        clang = next((c for c in candidates if c.is_file()), None)
    if clang is None:
        return 77
    linker = clang.parent / "ld64.lld"
    if not linker.is_file():
        return 77
    with tempfile.TemporaryDirectory(prefix="mine-dlclose-") as directory:
        work = Path(directory)
        resource = subprocess.check_output([str(clang), "-print-resource-dir"], text=True).strip()
        compile_args = [str(clang), "-target", "x86_64-apple-macos15.0", "-nostdinc",
                        "-I", str(runtime.parents[1] / "sdk/include"),
                        "-isystem", resource + "/include", "-O1"]

        def build_dylib(source, name, extra=()):
            obj = work / (name + ".o")
            subprocess.run([*compile_args, "-c", str(SOURCE / source), "-o", str(obj)], check=True)
            image = work / (name + ".dylib")
            subprocess.run([str(linker), "-arch", "x86_64", "-platform_version", "macos", "15.0", "15.0",
                           "-no_fixup_chains", "-Z", "-syslibroot", str(runtime), "-dylib",
                           "-install_name", f"@executable_path/{name}.dylib", str(obj), *extra,
                           str(runtime / "usr/lib/libSystem.B.dylib"), "-o", str(image)], check=True)
            return image

        plug = build_dylib("plug.c", "libplug")
        user = build_dylib("user.c", "libuser", extra=[str(plug)])
        main_obj = work / "main.o"
        subprocess.run([*compile_args, "-c", str(SOURCE / "main.c"), "-o", str(main_obj)], check=True)
        probe = work / "dlclose_probe"
        subprocess.run([str(linker), "-arch", "x86_64", "-platform_version", "macos", "15.0", "15.0",
                        "-no_fixup_chains", "-Z", "-syslibroot", str(runtime), str(main_obj),
                        str(runtime / "usr/lib/libSystem.B.dylib"), "-o", str(probe)], check=True)

        run = subprocess.run([str(mine), "run", str(probe), str(work)],
                              capture_output=True, text=True, timeout=60)
        markers = [line for line in run.stderr.splitlines() if line and len(line) < 40]
        if run.returncode or "DLCLOSE_ALL_OK" not in run.stdout:
            sys.stderr.write(run.stderr)
            raise RuntimeError("dlclose probe failed: rc=%d" % run.returncode)
        expected = ["SA", "INIT", "TERM", "ATEXIT",
                    "SB", "INIT", "TERM", "ATEXIT",
                    "SD", "INIT", "UINIT", "UTERM", "TERM", "ATEXIT",
                    "SE", "INIT", "DONE"]
        if markers[:len(expected)] != expected:
            raise RuntimeError("unexpected dlclose marker order: %r" % (markers,))
        print(json.dumps({"dlclose_runs_finalizers": True, "dlclose_unmaps_and_reloads": True,
                          "dlclose_cascade_unloads_orphan_dependencies": True,
                          "rtld_nodelete_pins_image": True, "marker_sequence": expected}))
    return 0


if __name__ == "__main__":
    sys.exit(main())
