#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Link missing Swift overlay FORCE_LOAD dylibs so two-level autolink binds."""
from guest_versions import SDK_VERSION, X86_DEPLOYMENT_TARGET
import argparse
import subprocess
from pathlib import Path

STUBS = (
    'swiftCoreAudio',
    'swiftCoreData',
    'swiftCoreImage',
    'swiftIOKit',
    'swiftMetal',
    'swiftOSLog',
    'swiftQuartzCore',
    'swiftXPC',
    'swift_Builtin_float',
    'swiftsimd',
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build', type=Path, required=True)
    parser.add_argument('--runtime', type=Path, required=True)
    parser.add_argument('--clang', type=Path, required=True)
    parser.add_argument('--linker', type=Path, required=True)
    parser.add_argument('--source-oslog', action='store_true')
    args = parser.parse_args()
    build = args.build.resolve()
    runtime = args.runtime.resolve()
    swift = runtime / 'usr/lib/swift'
    build.mkdir(parents=True, exist_ok=True)
    swift.mkdir(parents=True, exist_ok=True)
    for name in STUBS:
        if name == 'swiftOSLog' and args.source_oslog:
            continue
        source = build / (name + '.s')
        obj = build / (name + '.o')
        image = swift / ('lib' + name + '.dylib')
        symbol = '__swift_FORCE_LOAD_$_' + name
        source.write_text('.section __DATA,__data\n.globl ' + symbol + '\n.p2align 3\n' +
                          symbol + ':\n.quad 1\n')
        subprocess.run([str(args.clang), '-target', 'x86_64-apple-macos' + X86_DEPLOYMENT_TARGET, '-c',
                        str(source), '-o', str(obj)], check=True)
        subprocess.run([str(args.linker), '-Z', '-arch', 'x86_64', '-platform_version', 'macos', X86_DEPLOYMENT_TARGET, SDK_VERSION,
                        '-no_fixup_chains', '-no_implicit_dylibs', '-syslibroot', str(runtime),
                        '-dylib', '-install_name', '/usr/lib/swift/' + image.name,
                        '-compatibility_version', '1.0', '-current_version', '1.0',
                        str(obj), '-o', str(image)],
                       check=True)
        print(image)


if __name__ == '__main__':
    main()
