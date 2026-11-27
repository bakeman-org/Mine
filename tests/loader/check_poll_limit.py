#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify poll at an owned child's low descriptor limit without changing the parent."""
import argparse
import json
import os
from pathlib import Path
import resource
import signal
import subprocess


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--mine', type=Path, required=True)
    parser.add_argument('--runtime', type=Path, required=True)
    parser.add_argument('--probe', type=Path, required=True)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    parent_limit = resource.getrlimit(resource.RLIMIT_NOFILE)
    if parent_limit[0] < 32:
        parser.error('parent soft limit must be at least 32; the test never raises limits')

    def lower_child_limit():
        resource.setrlimit(resource.RLIMIT_NOFILE, (32, parent_limit[1]))

    records = []
    for mode in ['normal', 'exhaust']:
        command = [str(args.mine.resolve()), 'run', '--runtime', str(args.runtime.resolve()),
                   str(args.probe.resolve())] + (['exhaust'] if mode == 'exhaust' else [])
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                   text=True, preexec_fn=lower_child_limit, start_new_session=True)
        timed_out = False
        try:
            try:
                stdout, stderr = process.communicate(timeout=8)
            except subprocess.TimeoutExpired:
                timed_out = True
                os.killpg(process.pid, signal.SIGKILL)
                stdout, stderr = process.communicate()
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
        events = []
        for line in stdout.split('\n'):
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if isinstance(event, dict):
                events.append(event)
        passed = (process.returncode == 0 and not timed_out and any(
            e.get('case') == 'poll_nfds_softlimit' and e.get('pass') == 1
            and e.get('nfds') == 32 and e.get('exhausted') == (mode == 'exhaust')
            for e in events))
        records.append(dict(mode=mode, command=command, child_soft_limit=32,
                            exit=process.returncode, timed_out=timed_out,
                            stdout=stdout, stderr=stderr, pass_result=passed))
    parent_after = resource.getrlimit(resource.RLIMIT_NOFILE)
    passed = all(r['pass_result'] for r in records) and parent_after == parent_limit
    result = dict(pass_result=passed, parent_limit_before=parent_limit,
                  parent_limit_after=parent_after, cases=records)
    text = json.dumps(result, indent=2) + '\n'
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(text)
    print(text, end='')
    return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
