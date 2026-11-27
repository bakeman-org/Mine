#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check resolver changes in an owned mount namespace; never edit host DNS."""
import argparse
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('mine', 'runtime', 'probe'):
        parser.add_argument('--' + name, type=Path, required=True)
    parser.add_argument('--arch', choices=('x86_64', 'arm64'), default='x86_64')
    parser.add_argument('--child', action='store_true')
    parser.add_argument('--parent-mount-namespace')
    parser.add_argument('--fixture', type=Path)
    args = parser.parse_args()
    for name in ('mine', 'runtime', 'probe'):
        setattr(args, name, getattr(args, name).resolve(strict=True))
    namespace = os.readlink('/proc/self/ns/mnt')
    if args.child:
        if not args.parent_mount_namespace or args.parent_mount_namespace == namespace:
            raise RuntimeError('DNS setup requires a distinct owned mount namespace')
        fixture = args.fixture.resolve(strict=True)
        subprocess.run(['mount', '--bind', str(fixture), '/etc/resolv.conf'], check=True)
        if not os.path.samefile(fixture, '/etc/resolv.conf'):
            raise RuntimeError('The private resolver file was not mounted')
        command = [str(args.mine), 'run', '--arch', args.arch, '--runtime', str(args.runtime),
                   str(args.probe), str(fixture)]
        return subprocess.run(command, timeout=15).returncode

    with tempfile.TemporaryDirectory(prefix='mine-dns-configuration-') as directory:
        fixture = Path(directory) / 'resolv.conf'
        fixture.write_text('nameserver 192.0.2.53\nnameserver 2001:db8::53\n'
                           'search alpha.test beta.test\n'
                           'options timeout:2 attempts:3 ndots:2 rotate\n')
        command = ['unshare', '-Ur', '-m', sys.executable, str(Path(__file__).resolve()),
                   '--child', '--parent-mount-namespace', namespace, '--fixture', str(fixture),
                   '--arch', args.arch]
        for name in ('mine', 'runtime', 'probe'):
            command += ['--' + name, str(getattr(args, name))]
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                   text=True, start_new_session=True)
        timed_out = False
        try:
            stdout, stderr = process.communicate(timeout=20)
        except subprocess.TimeoutExpired:
            timed_out = True
            os.killpg(process.pid, signal.SIGKILL)
            stdout, stderr = process.communicate()
        finally:
            # The namespace child and any guest helper share this owned group.
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        passed = (process.returncode == 0 and not timed_out and
                  'change/FD/dispatch/coalescing' in stdout and
                  os.readlink('/proc/self/ns/mnt') == namespace)
        print(json.dumps(dict(passed=passed, arch=args.arch, exit=process.returncode,
                              timed_out=timed_out, stdout=stdout, stderr=stderr), indent=2))
        return 0 if passed else 1


if __name__ == '__main__':
    raise SystemExit(main())
