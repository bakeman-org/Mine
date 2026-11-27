#!/usr/bin/env python3
"""Check actual signed C callbacks through Mine's unsigned ARM64 libSystem."""

import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def run(command):
    subprocess.run(command, check=True, capture_output=True, text=True, timeout=20)


def main():
    mine, runtime, clang, linker = sys.argv[1:]
    root = Path(__file__).resolve().parents[2]
    sdk = root / "sdk" / "include"
    clang_headers = Path(subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()) / "include"
    source = root / "tests" / "loader" / "guest" / "arm64e_callback_abi.c"
    arm_runtime = Path(runtime) / "arm64"
    system = arm_runtime / "usr/lib/libSystem.B.dylib"
    with tempfile.TemporaryDirectory(prefix="mine-arm64e-callback-abi-") as temp:
        directory = Path(temp)
        executable, dylib = directory / "callbacks", directory / "libplain.dylib"
        for arch, image in (("arm64", dylib), ("arm64e", executable)):
            obj = image.with_suffix(".o")
            extra = ["-DMINE_UNSIGNED_CALLBACK_DYLIB"] if arch == "arm64" else []
            run([clang, "-target", f"{arch}-apple-macos15.6", "-nostdinc", "-O2", "-fno-stack-protector",
                 "-isystem", str(sdk), "-isystem", str(clang_headers), *extra, "-c", str(source), "-o", str(obj)])
            extra = ["-dylib", "-install_name", "@loader_path/libplain.dylib"] if arch == "arm64" else []
            # ld64.lld uses ordinary classic stubs here. Clang emits the actual
            # arm64e signed callback production and authenticated call sites.
            run([linker, "-arch", arch, "-platform_version", "macos", "15.6", "15.6",
                 "-syslibroot", str(arm_runtime), "-no_fixup_chains", "-no_adhoc_codesign",
                 *extra, str(obj), str(system), "-o", str(image)])
            if arch == "arm64e":
                binary = bytearray(image.read_bytes())
                assert struct.unpack_from("<II", binary) == (0xFEEDFACF, 0x0100000C)
                # The bundled linker retains the instructions but emits the
                # generic ARM64 subtype. Restore the input object subtype.
                subtype = struct.unpack_from("<I", obj.read_bytes(), 8)[0]
                assert (subtype & 0x00FFFFFF) == 2
                struct.pack_into("<I", binary, 8, subtype)
                image.write_bytes(binary)

        base = [mine, "run", "--runtime", runtime, str(executable)]
        for jit in ("0", "1"):
            env = dict(os.environ, MINE_ARM64_JIT=jit)
            result = subprocess.run(base, env=env, capture_output=True, text=True, timeout=15)
            assert result.returncode == 0 and result.stdout == "arm64e atexit callback\n", (jit, result)
            print(f"JIT {jit}: pthread, TLS, exit, dyld and signal callbacks, sort/search, and mixed dlsym code/data passed")
            for mode in ("thread", "sort", "guest-signal"):
                result = subprocess.run([*base, mode], env=env, capture_output=True, text=True, timeout=15)
                diagnostic = ("ARM64e signal handler authentication failed" if mode == "guest-signal"
                              else "ARM64e C callback authentication failed")
                assert result.returncode == 125 and diagnostic in result.stderr, (jit, mode, result)
                print(f"JIT {jit}: {mode} rejected altered callback before entering unsigned runtime")


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        print(error.stderr, file=sys.stderr)
        raise
