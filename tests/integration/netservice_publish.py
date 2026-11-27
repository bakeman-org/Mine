#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify both guest Foundation publishers with Avahi on isolated loopback."""
import argparse
from contextlib import ExitStack
import os
from pathlib import Path
import select
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]


def run(*command, **options):
    return subprocess.run([str(arg) for arg in command], check=True, **options)


def own_process(stack, command, **options):
    process = subprocess.Popen(command, start_new_session=True, **options)

    def cleanup():
        if process.poll() is None:
            try:
                os.killpg(process.pid, signal.SIGTERM)
            except ProcessLookupError:
                pass
            try:
                process.wait(timeout=3)
            except subprocess.TimeoutExpired:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()

    stack.callback(cleanup)
    return process


def build_probe(args, arch, clang, directory, fixture='netservice_publish'):
    version = '11.0' if arch == 'arm64' else '10.13'
    runtime = args.runtime / 'arm64' if arch == 'arm64' else args.runtime
    resource = Path(run(clang, '-print-resource-dir', capture_output=True, text=True).stdout.strip())
    source = ROOT / 'tests/loader/guest' / (fixture + '.m')
    stem = arch + '-' + fixture
    obj, executable = directory / (stem + '.o'), directory / stem
    run(clang, '-target', f'{arch}-apple-macos{version}', '-fblocks',
        '-fno-objc-arc', '-fobjc-weak', '-O2', '-nostdinc',
        '-isystem', ROOT / 'sdk/include', '-isystem', args.objc_headers,
        '-isystem', resource / 'include', '-c', source, '-o', obj)
    run(args.ld, '-arch', arch, '-platform_version', 'macos', version, version,
        '-Z', '-syslibroot', runtime, '-F', runtime / 'System/Library/Frameworks',
        '-e', '_main', obj, '-framework', 'Foundation', runtime / 'usr/lib/libobjc.A.dylib',
        runtime / 'usr/lib/libSystem.B.dylib', '-o', executable)
    return executable


def await_record(env, name, expected):
    deadline = time.monotonic() + 6
    pattern = None
    while time.monotonic() < deadline:
        result = run('avahi-browse', '--parsable', '--resolve', '--terminate',
                     '_minepub._tcp', env=env, capture_output=True, text=True, timeout=5)
        records = [line.split(';', maxsplit=9) for line in result.stdout.splitlines() if line.startswith('=;')]
        pattern = [(entry[3], entry[8], entry[9]) for entry in records
                   if len(entry) == 10 and entry[3].startswith(name)]
        if expected is None and not pattern:
            return
        if (expected is not None and (name, '18231', '"state=' + expected + '"') in pattern
                and any(renamed != name and port == '18233' for renamed, port, _ in pattern)
                and not any(port == '18232' for _, port, _ in pattern)):
            return
        time.sleep(.05)
    raise RuntimeError(f'{name}: expected TXT={expected!r}, found {pattern}')


def check_probe(args, arch, executable, publisher, env, directory):
    name = 'MinePublisher' + arch.replace('_', '')
    stderr_path = directory / (arch + '.stderr')
    with ExitStack() as stack:
        stderr = stack.enter_context(stderr_path.open('w'))
        child = own_process(stack, [args.mine, 'run', '--arch', arch, '--runtime', args.runtime,
                                   executable, name], stdin=subprocess.PIPE,
                            stdout=subprocess.PIPE, stderr=stderr, text=True, env=env)
        records = own_process(stack, [publisher], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=stderr, text=True, env=env)

        def expect(marker, process=child):
            observed = process.stdout.readline().strip() if select.select([process.stdout], [], [], 14)[0] else None
            if observed != marker:
                raise RuntimeError(f'{arch}: expected {marker}, got {observed!r}; {stderr_path.read_text()}')

        def send(command, process=child):
            process.stdin.write(command)
            process.stdin.flush()

        expect('PTRS_READY', records)
        expect('DOMAINS_READY')
        send('a', records)
        expect('PTRS_ACTIVE', records)
        expect('DOMAINS_FOUND')
        send('r', records)
        expect('PTRS_WITHDRAWN', records)
        expect('DOMAINS_REMOVED')
        send('q', records)
        if records.wait(timeout=5):
            raise RuntimeError(f'{arch}: Avahi domain publisher failed')
        records.stdin.close()
        records.stdout.close()
        expect('READY')
        await_record(env, name, 'initial')
        send('u')
        expect('UPDATED')
        await_record(env, name, 'updated')
        send('s')
        expect('STOPPED')
        await_record(env, name, None)
        send('q')
        if child.wait(timeout=5):
            raise RuntimeError(f'{arch}: guest failed; {stderr_path.read_text()}')
        child.stdin.close()
        child.stdout.close()
        print(f'{arch}: browsable and registration domains added and removed, publication and TXT passed')


def check_listener(args, arch, executable, env, directory):
    name = 'MineListener' + arch.replace('_', '')
    error_log = directory / (arch + '-listener.stderr')
    with ExitStack() as stack:
        stderr = stack.enter_context(error_log.open('w'))
        child = own_process(stack, [args.mine, 'run', '--arch', arch, '--runtime', args.runtime,
                                    executable, name], env=env, stdin=subprocess.PIPE,
                            stdout=subprocess.PIPE, stderr=stderr)

        def receive_line():
            result = b''
            deadline = time.monotonic() + 10
            fd = child.stdout.fileno()
            while time.monotonic() < deadline and select.select([fd], [], [], deadline - time.monotonic())[0]:
                value = os.read(fd, 1)
                if value == b'\n':
                    return result.decode()
                if not value:
                    break
                result += value
            raise RuntimeError(f'{arch}: no complete listener output; {error_log.read_text()}')

        announcement = receive_line().split()
        if len(announcement) != 2 or announcement[0] != 'LISTEN':
            raise RuntimeError(f'{arch}: invalid listener announcement {announcement!r}')
        port = int(announcement[1])
        result = run('avahi-browse', '--parsable', '--resolve', '--terminate',
                     '_minelisten._tcp', env=env, capture_output=True, text=True, timeout=5)
        records = [row.split(';', maxsplit=9) for row in result.stdout.splitlines() if row.startswith('=;')]
        if not any(len(row) == 10 and row[3] == name and row[8] == str(port) for row in records):
            raise RuntimeError(f'{arch}: port {port} was not advertised: {records!r}')

        for family, address in ((socket.AF_INET, '127.0.0.1'), (socket.AF_INET6, '::1')):
            with socket.socket(family, socket.SOCK_STREAM) as client:
                client.settimeout(6)
                client.connect((address, port))
                if family == socket.AF_INET6 and receive_line() != 'MODE_ARMED':
                    raise RuntimeError(f'{arch}: stream delegate did not arm its run-loop mode')
                client.sendall(b'ping')
                response = b''
                while (value := client.recv(16)):
                    response += value
                if response != b'pong':
                    raise RuntimeError(f'{arch} {address}: received {response!r}')
                client.sendall(b'still')
                client.shutdown(socket.SHUT_WR)
            if receive_line() != 'EXCHANGED':
                raise RuntimeError(f'{arch} {address}: stream exchange failed')
        with socket.create_connection(('127.0.0.1', port), timeout=6) as reset_client:
            if receive_line() != 'RESET_ARMED':
                raise RuntimeError(f'{arch}: stream delegate did not arm its reset test')
            reset_client.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0))
        if receive_line() != 'RESET_EVENTS':
            raise RuntimeError(f'{arch}: unexpected TCP reset events')
        if receive_line() != 'STOPPED':
            raise RuntimeError(f'{arch}: listener failed to stop')
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as retry:
            retry.settimeout(3)
            try:
                retry.connect(('127.0.0.1', port))
            except ConnectionRefusedError:
                pass
            else:
                raise RuntimeError(f'{arch}: stop left the TCP port listening')
        child.stdin.write(b'q')
        child.stdin.flush()
        if child.wait(timeout=5):
            raise RuntimeError(f'{arch}: listener guest failed; {error_log.read_text()}')
        child.stdin.close()
        child.stdout.close()
        print(f'{arch}: real IPv4/IPv6 stream exchange, scheduled delegate events, half-close and TCP reset passed')


def check_txt_monitor(args, publisher_arch, monitor_arch, images, env, directory):
    # A dot and a backslash must remain in the service instance label.
    name = rf'Mine TXT.{publisher_arch}\Monitor'
    log = directory / (publisher_arch + '-monitor.stderr')
    with ExitStack() as stack:
        stderr = stack.enter_context(log.open('w'))

        def start(arch, role):
            return own_process(stack, [args.mine, 'run', '--arch', arch, '--runtime', args.runtime,
                                       images[arch], role, name], env=env, stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, stderr=stderr, text=True)

        def expect(child, marker):
            observed = child.stdout.readline().strip() if select.select([child.stdout], [], [], 12)[0] else None
            if observed != marker:
                raise RuntimeError(f'{name}: expected {marker}, got {observed!r}; {log.read_text()}')

        def send(child, command):
            child.stdin.write(command)
            child.stdin.flush()

        monitor = start(monitor_arch, 'monitor')
        expect(monitor, 'MONITORING')
        publisher = start(publisher_arch, 'publish')
        expect(publisher, 'PUBLISHED')
        expect(monitor, 'INITIAL_AND_RESOLVED')
        send(publisher, 'u')
        expect(publisher, 'UPDATE_SENT')
        expect(monitor, 'UPDATED_AND_STOPPED')
        send(publisher, 's')
        expect(publisher, 'PAUSED_UPDATE_SENT')
        send(monitor, 'r')
        expect(monitor, 'RESTARTED')
        send(publisher, 'q')
        if monitor.wait(timeout=5) or publisher.wait(timeout=5):
            raise RuntimeError(f'{name}: TXT monitor fixture failed; {log.read_text()}')
        for child in (monitor, publisher):
            child.stdin.close()
            child.stdout.close()
        print(f'{publisher_arch} → {monitor_arch}: isolated TXT updates, simultaneous resolution, stop and restart passed')


def inside_namespace(args):
    with tempfile.TemporaryDirectory(prefix='mine-netservice-') as path, ExitStack() as stack:
        directory = Path(path)
        # This process has a private mount, user and network namespace.
        # The Avahi account and runtime paths exist only in that namespace.
        run('mount', '-t', 'tmpfs', 'tmpfs', '/run')
        (directory / 'passwd').write_text('root:x:0:0:root:/root:/bin/sh\n'
                                          'avahi:x:0:0:avahi:/run/avahi-daemon:/bin/sh\n')
        (directory / 'group').write_text('root:x:0:\navahi:x:0:\n')
        run('mount', '--bind', directory / 'passwd', '/etc/passwd')
        run('mount', '--bind', directory / 'group', '/etc/group')
        run('ip', 'link', 'set', 'lo', 'up')
        run('ip', 'link', 'set', 'lo', 'multicast', 'on')
        config = directory / 'avahi.conf'
        config.write_text('[server]\nhost-name=mine-bonjour-test\nuse-ipv4=yes\n'
                          'use-ipv6=no\nallow-interfaces=lo\nenable-dbus=yes\nbrowse-domains=configured.test\n'
                          '[wide-area]\nenable-wide-area=no\n'
                          '[publish]\nadd-service-cookie=yes\npublish-workstation=no\n')
        bus = 'unix:path=' + str(directory / 'bus')
        env = dict(os.environ, DBUS_SYSTEM_BUS_ADDRESS=bus, DBUS_SESSION_BUS_ADDRESS=bus,
                   LC_ALL='C', HOME=path, XDG_RUNTIME_DIR=path)
        daemon_log = stack.enter_context((directory / 'daemon.log').open('w+'))
        own_process(stack, ['dbus-daemon', '--session', '--nofork', '--address=' + bus],
                    env=env, stdout=daemon_log, stderr=daemon_log)
        deadline = time.monotonic() + 5
        while not (directory / 'bus').exists():
            if time.monotonic() >= deadline:
                raise RuntimeError('private D-Bus failed to start')
            time.sleep(.03)
        daemon = own_process(stack, ['avahi-daemon', '--no-drop-root', '--no-chroot',
                                     '--no-rlimits', '--file=' + str(config)],
                             env=env, stdout=daemon_log, stderr=daemon_log)
        deadline = time.monotonic() + 5
        while True:
            state = subprocess.run(['dbus-send', '--system', '--type=method_call', '--print-reply',
                                    '--dest=org.freedesktop.Avahi', '/', 'org.freedesktop.Avahi.Server.GetState'],
                                   env=env, text=True, capture_output=True, timeout=2)
            if not state.returncode and 'int32 2' in state.stdout:
                break
            if time.monotonic() >= deadline or daemon.poll() is not None:
                daemon_log.seek(0)
                raise RuntimeError('private Avahi failed to start: ' + daemon_log.read())
            time.sleep(.05)
        publisher = directory / 'bonjour-domain-fixture'
        flags = run('pkg-config', '--cflags', '--libs', 'avahi-client', capture_output=True, text=True).stdout.split()
        run('cc', '-O2', ROOT / 'tests/integration/bonjour_domain_fixture.c', '-o', publisher, *flags)
        images = {}
        for arch, clang in [('x86_64', args.clang_x86), ('arm64', args.clang_arm)]:
            check_probe(args, arch, build_probe(args, arch, clang, directory), publisher, env, directory)
            check_listener(args, arch, build_probe(args, arch, clang, directory, 'netservice_listener'), env, directory)
            images[arch] = build_probe(args, arch, clang, directory, 'netservice_txt_monitor')
        check_txt_monitor(args, 'x86_64', 'arm64', images, env, directory)
        check_txt_monitor(args, 'arm64', 'x86_64', images, env, directory)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ('mine', 'runtime', 'clang-x86', 'clang-arm', 'ld', 'objc-headers'):
        parser.add_argument('--' + name, required=True, type=lambda path: Path(path).absolute())
    parser.add_argument('--inside-namespace', action='store_true')
    args = parser.parse_args()
    if args.inside_namespace:
        inside_namespace(args)
        return 0
    for command in ('unshare', 'mount', 'ip', 'dbus-daemon', 'dbus-send', 'avahi-daemon', 'avahi-browse', 'cc', 'pkg-config'):
        if not shutil.which(command):
            print(f'Private Avahi test requires {command}')
            return 77
    isolate = ['unshare', '-Urnmp', '--fork', '--kill-child', '--mount-proc']
    if subprocess.run([*isolate, 'true'], capture_output=True).returncode:
        print('Private Avahi test requires unprivileged user and network namespaces')
        return 77
    return subprocess.run([*isolate, sys.executable, str(Path(__file__).resolve()),
                           *sys.argv[1:], '--inside-namespace'], timeout=80).returncode


if __name__ == '__main__':
    raise SystemExit(main())
