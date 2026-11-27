#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare ARM64 atomic and descriptor execution leases with the interpreter."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mine', type=Path, default=ROOT / 'build/bin/mine')
    parser.add_argument('--runtime', type=Path, default=ROOT / 'build/runtime')
    parser.add_argument('--clang', type=Path, default=Path(shutil.which('clang') or 'clang'))
    parser.add_argument('--ld', type=Path, default=ROOT / '.cache/llvm-build/bin/ld64.lld')
    args = parser.parse_args()
    runtime = args.runtime.resolve()
    resource = Path(subprocess.check_output([str(args.clang.resolve()), '-print-resource-dir'],
                                             text=True).strip())
    (ROOT / 'work').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='arm64-native-atomics-', dir=ROOT / 'work') as tmp:
        directory = Path(tmp)
        objects = {}
        for name in ('Atomics.c', 'Atomics.s', 'Select.c'):
            target = directory / (name + '.o')
            subprocess.run([str(args.clang.resolve()), '-target', 'arm64-apple-macos11',
                            '-march=armv8.1-a+lse', '-O2', '-nostdinc', '-isystem',
                            str(ROOT / 'sdk/include'), '-isystem', str(resource / 'include'),
                            '-c', str(ROOT / 'tests/abi/arm64-native-atomics' / name),
                            '-o', str(target)], check=True)
            objects[name] = str(target)
        guest = directory / 'native-atomics'
        descriptor_guest = directory / 'select-wait'
        for target, inputs in ((guest, [objects['Atomics.c'], objects['Atomics.s']]),
                               (descriptor_guest, [objects['Select.c']])):
            subprocess.run([str(args.ld.absolute()), '-arch', 'arm64', '-platform_version',
                            'macos', '11.0', '11.0', '-Z', '-syslibroot', str(runtime / 'arm64'),
                            '-e', '_main', *inputs, str(runtime / 'arm64/usr/lib/libSystem.B.dylib'),
                            '-o', str(target)], check=True)
        report = {}
        for jit in (0, 1):
            results = {}
            for case in ('normal', 'hints', 'unaligned', 'readonly', 'unmapped'):
                result = subprocess.run([str(args.mine.resolve()), 'run', '--arch', 'arm64',
                                         '--runtime', str(runtime), str(guest),
                                         *([] if case == 'normal' else [case])],
                                        env=dict(os.environ, MINE_ARM64_JIT=str(jit)),
                                        capture_output=True, text=True, timeout=45)
                expected = 0 if case in ('normal', 'hints') else 125
                if result.returncode != expected:
                    raise AssertionError(f'JIT={jit} {case}: exit={result.returncode}\n'
                                         f'{result.stdout}{result.stderr}')
                if expected == 0 and 'PASS ' not in result.stdout:
                    raise AssertionError(f'JIT={jit} {case}: missing checks')
                if expected == 125 and 'arm64_data_address' not in result.stderr:
                    raise AssertionError(f'JIT={jit} {case}: wrong fault: {result.stderr}')
                results[case] = {'exit': result.returncode, 'stdout': result.stdout.strip()}
            result = subprocess.run([str(args.mine.resolve()), 'run', '--arch', 'arm64',
                                     '--runtime', str(runtime), str(descriptor_guest)],
                                    env=dict(os.environ, MINE_ARM64_JIT=str(jit)),
                                    capture_output=True, text=True, timeout=15)
            if result.returncode or 'PASS select checks=' not in result.stdout:
                raise AssertionError(f'JIT={jit} select wait: exit={result.returncode}\n'
                                     f'{result.stdout}{result.stderr}')
            results['descriptor_wait'] = {'exit': result.returncode,
                                          'stdout': result.stdout.strip()}
            report['native' if jit else 'interpreter'] = results
        if report['native'] != report['interpreter']:
            raise AssertionError('LSE native/interpreter result mismatch')
        print(json.dumps({'identical': True, **report}, indent=2))


if __name__ == '__main__':
    main()
