#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Compare native ARM64 loop exits/fallbacks with the checked interpreter."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import statistics
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mine', type=Path, default=ROOT / 'build/bin/mine')
    parser.add_argument('--runtime', type=Path, default=ROOT / 'build/runtime')
    parser.add_argument('--clang', type=Path, default=Path(shutil.which('clang') or 'clang'))
    parser.add_argument('--ld', type=Path, default=ROOT / '.cache/llvm-build/bin/ld64.lld')
    parser.add_argument('--baseline-mine', type=Path)
    parser.add_argument('--cpu', type=int, help='pin this Linux probe and its children to an allowed CPU')
    parser.add_argument('--samples', type=int, default=3)
    parser.add_argument('--iterations', type=int, default=10000000)
    args = parser.parse_args()
    if args.samples < 1 or args.iterations < 1:
        parser.error('samples and iterations must be positive')
    if args.cpu is not None:
        os.sched_setaffinity(0, {args.cpu})
    runtime = args.runtime.resolve()
    resource = subprocess.check_output([str(args.clang.resolve()), '-print-resource-dir'],
                                       text=True).strip()
    (ROOT / 'work').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='arm64-register-loops-', dir=ROOT / 'work') as directory:
        directory = Path(directory)
        objects = []
        for name in ('Loops.c', 'Loops.s'):
            target = directory / (name + '.o')
            subprocess.run([str(args.clang.resolve()), '-target', 'arm64-apple-macos11',
                            '-O2', '-nostdinc', '-isystem', str(ROOT / 'sdk/include'),
                            '-isystem', str(Path(resource) / 'include'),
                            '-c', str(ROOT / 'tests/abi/arm64-loop-registers' / name),
                            '-o', str(target)], check=True)
            objects.append(str(target))
        guest = directory / 'loop-registers'
        subprocess.run([str(args.ld.absolute()), '-arch', 'arm64', '-platform_version',
                        'macos', '11.0', '11.0', '-Z', '-syslibroot', str(runtime / 'arm64'),
                        '-e', '_main', *objects,
                        str(runtime / 'arm64/usr/lib/libSystem.B.dylib'),
                        '-o', str(guest)], check=True)

        def run(mine, jit, *options):
            env = dict(os.environ, MINE_ARM64_JIT=str(jit), MINE_ARM64_METRICS='1')
            result = subprocess.run([str(mine.resolve()), 'run', '--arch', 'arm64',
                                     '--runtime', str(runtime), str(guest), *options],
                                    env=env, capture_output=True, text=True, timeout=45)
            if result.returncode:
                raise RuntimeError(f'{mine} JIT={jit}: exit={result.returncode}\n{result.stderr}')
            return result

        interpreter = run(args.mine, 0)
        native = run(args.mine, 1)
        if interpreter.stdout != native.stdout:
            raise AssertionError('native loop registers/fallbacks differ from the interpreter\n'
                                 + interpreter.stdout + native.stdout)
        report = {'identical': True, 'correctness': native.stdout.splitlines()}
        benchmark = {}
        candidates = {'current': args.mine}
        if args.baseline_mine is not None:
            candidates['baseline'] = args.baseline_mine
        results = {label: [] for label in candidates}
        # Alternate binaries so frequency changes and background work do not
        # systematically favour one contiguous group of measurements.
        for _ in range(args.samples):
            for label, mine in candidates.items():
                results[label].append(run(mine, 1, str(args.iterations)))
        for label, samples in results.items():
            checksums = {re.search(r'result=([0-9a-f]+)', sample.stdout)[1] for sample in samples}
            if len(checksums) != 1:
                raise AssertionError('inconsistent benchmark checksum')
            benchmark[label] = {
                'iterations': args.iterations, 'checksum': checksums.pop(),
                'median_kernel_ns': statistics.median(
                    int(re.search(r'kernel_ns=(\d+)', sample.stdout)[1]) for sample in samples),
                'samples_ns': [int(re.search(r'kernel_ns=(\d+)', sample.stdout)[1]) for sample in samples],
            }
        if 'baseline' in benchmark and benchmark['baseline']['checksum'] != benchmark['current']['checksum']:
            raise AssertionError('benchmark differs from baseline')
        report['fixed_loop_benchmark'] = benchmark
        print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
