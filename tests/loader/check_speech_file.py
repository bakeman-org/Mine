#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check Speech's unavailable contract and optionally a real offline model."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile


def build_probe(clang, linker, runtime, arch, work):
    build = runtime.parent
    sdk = Path(__file__).resolve().parents[2] / "sdk/include"
    source = Path(__file__).with_name("guest") / "speech_file.m"
    resources = subprocess.check_output([clang, "-print-resource-dir"], text=True).strip()
    headers = build / "objc-headers" if arch == "x86_64" else build / "arm64-objects/objc-headers"
    obj, image = work / f"{arch}.o", work / arch
    subprocess.run([clang, "-target", f"{arch}-apple-macos11.0", "-nostdinc", "-isystem", sdk,
                    "-isystem", headers, "-isystem", Path(resources) / "include",
                    "-I", build / "dispatch-source", "-fblocks", "-c", source, "-o", obj], check=True)
    arch_runtime = runtime if arch == "x86_64" else runtime / "arm64"
    subprocess.run([linker, "-arch", arch, "-platform_version", "macos", "11.0", "15.6", "-Z",
                    "-no_fixup_chains", "-syslibroot", arch_runtime, obj,
                    "-F", arch_runtime / "System/Library/Frameworks", "-framework", "Foundation",
                    "-framework", "Speech", arch_runtime / "usr/lib/libobjc.A.dylib",
                    arch_runtime / "usr/lib/libSystem.B.dylib", "-o", image], check=True)
    return image


def main():
    mode = sys.argv[1]
    if mode not in ("--unavailable", "--backend"):
        raise SystemExit("mode must be --unavailable or --backend")
    mine, runtime, clang, arm_clang, linker = [Path(arg).absolute() for arg in sys.argv[2:]]
    audio = os.environ.get("MINE_SPEECH_TEST_AUDIO") if mode == "--backend" else None
    if mode == "--backend" and not audio:
        print("Set MINE_SPEECH_TEST_AUDIO to an offline speech fixture to run this test")
        return 77
    with tempfile.TemporaryDirectory(prefix="mine-speech-test-") as temporary:
        work = Path(temporary)
        for arch, compiler in (("x86_64", clang), ("arm64", arm_clang)):
            image = build_probe(compiler, linker, runtime, arch, work)
            run = [mine, "run", "--arch", arch, "--runtime", runtime, image]
            if audio:
                expected = os.environ.get("MINE_SPEECH_TEST_TRANSCRIPT")
                subprocess.run([*run, str(Path(audio).resolve()), *([expected] if expected else [])],
                               check=True, timeout=30)
            else:
                unavailable = dict(os.environ, MINE_SPEECH_MODEL_DIR=str(work / "absent-model"))
                subprocess.run([*run, "--unavailable"], env=unavailable, check=True, timeout=30)
    return 0


if __name__ == "__main__":
    sys.exit(main())
