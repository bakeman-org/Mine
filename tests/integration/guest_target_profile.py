#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Exercise a sealed process ABI in dependency constructors and real children."""
import argparse
import json
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def check_commpage_collision(mine, runtime, probe, library):
    native = [mine, 'run', '--arch', 'x86_64', '--runtime', runtime, '--guest-target', '10.13', probe, '10', '13']
    replaced = [mine, '__exec', runtime, '10.13', probe, probe, '10', '13']
    with TemporaryDirectory(prefix='mine-commpage-') as directory:
        for label, command, overrides in (
            ('launch', native, {}),
            ('ptrace', native, {'MINE_SYSCALL_BACKEND': 'ptrace'}),
            ('replacement', replaced, {}),
            ('persistent', native, {'MINE_TEST_COMMPAGE_PERSISTENT': '1'}),
        ):
            trace = Path(directory) / label
            environment = dict(os.environ, LD_PRELOAD=str(library), MINE_TEST_COMMPAGE_TRACE=str(trace))
            environment.update(overrides)
            result = subprocess.run(command, env=environment, capture_output=True, text=True, timeout=20)
            attempts = [tuple(map(int, line.split())) for line in trace.read_text().splitlines()]
            assert len(attempts) == 2 and attempts[0][0] == attempts[1][0], (label, result, attempts)
            if label == 'persistent':
                assert [attempt[1] for attempt in attempts] == [1, 1], attempts
                assert result.returncode == 125 and json.loads(result.stderr)['error'] == 'commpage_mapping', result
            else:
                assert [attempt[1] for attempt in attempts] == [1, 0], attempts
                assert result.returncode == 0 and json.loads(result.stdout)['failures'] == 0, (label, result)
            print(f'guest-target: commpage collision {label} verified in one launcher PID')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mine', type=Path, required=True)
    parser.add_argument('--build', type=Path, required=True)
    parser.add_argument('--collision-library', type=Path, required=True)
    args = parser.parse_args()
    build = args.build.resolve()
    base = [str(args.mine.resolve()), 'run', '--runtime', str(build / 'runtime')]
    probe = str(build / 'probes/guest_target_profile')
    spawn = str(build / 'probes/guest_target_spawn')
    results = []

    def run(arguments, expected=0):
        command = base + arguments
        process = subprocess.run(command, capture_output=True, text=True, timeout=20)
        result = dict(command=command, exit=process.returncode,
                      stdout=process.stdout, stderr=process.stderr)
        results.append(result)
        (build / 'guest-target-results.json').write_text(json.dumps(results, indent=2) + '\n')
        assert process.returncode == expected, result
        return process

    for target in (None, '10.13', '10.14'):
        # Auto no longer pins the image's deployment target: a 10.13-built
        # probe reports the running-system default (15.6) instead.
        major, minor = {'10.13': (10, 13), '10.14': (10, 14)}.get(target, (15, 6))
        options = ['--guest-target', target] if target else []
        row = json.loads(run(options + [probe, str(major), str(minor)]).stdout)
        assert row['checks'] == 36 and row['failures'] == 0, row
        assert row['constructor_checks'] == 10 and row['constructor_failures'] == 0, row
        assert row['mac_minor'] == minor, row

    for target in ('10.13', '10.14'):
        minor = int(target.split('.')[1])
        process = run(['--guest-target', target, spawn, probe, '10', str(minor)])
        rows = [json.loads(line) for line in process.stdout.splitlines()]
        assert len(rows) == 2 and rows[0]['failures'] == 0, rows
        assert rows[0]['constructor_failures'] == 0 and rows[0]['mac_minor'] == minor, rows
        assert rows[1]['child_target_inherited'] and rows[1]['parent_minor'] == minor, rows

    modern = str(build / 'probes/guest_target_auto')
    for options, major, minor, patch in (([], 15, 6, 0), (['--guest-target', 'auto'], 15, 6, 0),
            (['--guest-target', '10.14'], 10, 14, 0), (['--guest-target', '12.1'], 12, 1, 0),
            (['--guest-target', '10.14.0'], 10, 14, 0), (['--guest-target', '26.1.2'], 26, 1, 2)):
        row = json.loads(run(options + [modern, str(major), str(minor), str(patch)]).stdout)
        assert row['mac_major'] == major and row['mac_minor'] == minor and row['mac_patch'] == patch, row

    for options in (['--guest-target', '10.12'], ['--guest-target', '16.0'],
                    ['--guest-target', ''],
                    ['--guest-target', '10.14', '--guest-target', '10.13'],
                    ['--guest-target']):
        command = options + ([probe] if len(options) != 1 else [])
        process = run(command, 125)
        assert 'guest_target' in process.stderr or 'arguments' in process.stderr, process.stderr
    check_commpage_collision(base[0], build / 'runtime', probe, args.collision_library.resolve())
    print('guest-target: profiles3 dependent-constructors50 child-inheritance2 image-and-release-targets6 invalid-CLI5 passed')


if __name__ == '__main__':
    main()
