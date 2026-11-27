#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compile and run the same Swift language feature client for both Mach-O architectures."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile

SOURCE = Path(__file__).resolve().parents[1] / 'abi/swift-language-overlays.swift'


def run(command):
    result = subprocess.run(command, capture_output=True, text=True, timeout=30)
    if result.returncode:
        raise RuntimeError(f'{command[0]} exited with {result.returncode}:\n{result.stdout}{result.stderr[-6000:]}')
    return result.stdout


def check(args, arch, scratch):
    arm = arch == 'arm64'
    swift = args.build / ('swift-arm64' if arm else 'swift-runtime')
    regex = args.build / ('swift-arm64-stringprocessing' if arm else 'swift-stringprocessing')
    runtime = args.build / ('runtime/arm64' if arm else 'runtime')
    resource = swift / 'resource'
    sdk = regex / 'sdk-view'
    host = Path(json.loads((swift / 'build-record.json').read_text())['host_toolchain_directory'])
    obj = scratch / f'{arch}.o'
    program = scratch / arch
    run([host / 'bin/swift-frontend', '-emit-object', '-o', obj,
         '-target', f'{arch}-apple-macosx15.0', '-module-name', 'MineSwiftLanguageProbe',
         '-enable-objc-interop', '-O', '-enable-experimental-feature', 'Macros',
         '-enable-experimental-feature', 'ExtensionMacros', '-plugin-path', host / 'lib/swift/host/plugins',
         '-resource-dir', resource, '-I', resource / 'macosx', '-I', sdk,
         '-module-cache-path', scratch / f'{arch}-clang-cache',
         '-runtime-compatibility-version', 'none',
         '-Xcc', '-nostdinc', '-Xcc', '-I' + str(sdk),
         '-Xcc', '-isystem', '-Xcc', host / 'lib/clang/17/include', SOURCE])
    lib = runtime / 'usr/lib'
    swift_lib = lib / 'swift'
    run([args.linker, '-Z', '-arch', arch, '-platform_version', 'macos', '15.0', '15.6',
         '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', runtime, obj,
         '-L', swift_lib, '-L', lib, swift_lib / 'libswiftCore.dylib',
         swift_lib / 'libswift_Concurrency.dylib', lib / 'libobjc.A.dylib',
         lib / 'libSystem.B.dylib', '-o', program])
    result = run([args.mine, 'run', '--arch', arch, '--runtime', args.build / 'runtime', program])
    if 'Swift Observation and RegexBuilder runtime passed' not in result:
        raise RuntimeError(f'{arch} did not complete its feature checks: {result}')
    print(f'{arch}: observable macros, access tracking, regular expressions and typed captures passed')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('mine', 'build', 'linker'):
        parser.add_argument('--' + name, required=True, type=lambda path: Path(path).absolute())
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix='mine-swift-language-') as directory:
        for arch in ('x86_64', 'arm64'):
            check(args, arch, Path(directory))


if __name__ == '__main__':
    main()
