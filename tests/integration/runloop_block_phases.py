#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise public CF block phases with active, nested and throwing callbacks."""
import argparse
import json
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('mine', 'runtime', 'clang', 'ld', 'resource-dir', 'objc-headers'):
        parser.add_argument('--' + name, type=Path, required=True)
    args = parser.parse_args()
    runtime = args.runtime.resolve()
    frameworks = runtime / 'System/Library/Frameworks'
    (ROOT / 'work').mkdir(exist_ok=True)
    results = []
    with tempfile.TemporaryDirectory(prefix='runloop-blocks-', dir=ROOT / 'work') as tmp:
        directory = Path(tmp)
        for name in ('SourceOrder.c', 'Batch.m'):
            source = ROOT / 'tests/abi/runloop-block-phases' / name
            target = directory / (name + '.o')
            command = [str(args.clang.resolve()), '-target', 'x86_64-apple-macos10.13',
                       '-O1', '-nostdinc', '-isystem', str(ROOT / 'sdk/include'),
                       '-isystem', str(args.resource_dir / 'include'), '-I',
                       str(args.objc_headers), '-fblocks']
            if source.suffix == '.m':
                command += ['-fobjc-exceptions', '-fexceptions', '-funwind-tables',
                            '-fobjc-weak', '-fno-objc-arc']
            subprocess.run(command + ['-c', str(source), '-o', str(target)], check=True)
            guest = directory / source.stem
            subprocess.run([str(args.ld.absolute()), '-arch', 'x86_64', '-platform_version',
                            'macos', '10.13', '10.13', '-Z', '-no_fixup_chains',
                            '-syslibroot', str(runtime), '-L', str(runtime / 'usr/lib'),
                            '-L', str(runtime / 'usr/lib/system'), '-F', str(frameworks),
                            '-e', '_main', str(target), '-framework', 'Foundation',
                            '-framework', 'CoreFoundation', str(runtime / 'usr/lib/libobjc.A.dylib'),
                            str(runtime / 'usr/lib/libSystem.B.dylib'), '-o', str(guest)], check=True)
            result = subprocess.run([str(args.mine.resolve()), 'run', '--runtime',
                                     str(runtime), str(guest)], capture_output=True,
                                    text=True, timeout=20)
            if result.returncode or 'failures=0' not in result.stdout:
                raise AssertionError(f'{name}: exit={result.returncode}\n'
                                     f'{result.stdout}{result.stderr}')
            results.append({'case': name, 'exit': result.returncode,
                            'stdout': result.stdout.strip()})
    print(json.dumps(results, indent=2))


if __name__ == '__main__':
    main()
