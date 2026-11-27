#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Test the guest pasteboard with external clients on a private virtual Wayland seat."""
import argparse
import os
from pathlib import Path
import select
import signal
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--mine', required=True, type=Path)
    parser.add_argument('--probe', required=True, type=Path)
    args = parser.parse_args()
    guest = [args.mine.resolve(), 'run', args.probe.resolve()]
    with tempfile.TemporaryDirectory(prefix='mine-private-clipboard-') as directory:
        env = dict(os.environ)
        for name in ('WAYLAND_DISPLAY', 'DISPLAY', 'WAYLAND_SOCKET', 'SESSION_MANAGER',
                     'XDG_SESSION_ID', 'DBUS_SESSION_BUS_ADDRESS', 'DBUS_STARTER_ADDRESS'):
            env.pop(name, None)
        for name in ('HOME', 'XDG_RUNTIME_DIR', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME',
                     'XDG_CACHE_HOME', 'XDG_STATE_HOME'):
            env[name] = directory
        env.update(QT_QPA_PLATFORM='offscreen', QT_QPA_PLATFORMTHEME='kde',
                   QT_STYLE_OVERRIDE='Fusion', KWIN_COMPOSE='Q')
        socket = 'mine-private'
        with tempfile.TemporaryFile() as log:
            server = subprocess.Popen(['dbus-run-session', '--', 'kwin_wayland', '--virtual',
                                       '--no-lockscreen', '--socket', socket], env=env,
                                      stdout=log, stderr=log, start_new_session=True)
            try:
                for _ in range(120):
                    if (Path(directory) / socket).is_socket():
                        break
                    if server.poll() is not None:
                        raise RuntimeError('private KWin compositor exited')
                    time.sleep(.1)
                else:
                    raise TimeoutError('private Wayland socket did not appear')
                env['WAYLAND_DISPLAY'] = socket

                def read(*cmd):
                    return subprocess.run(cmd, capture_output=True, env=env, check=True,
                                          timeout=10).stdout.decode()

                with subprocess.Popen([*guest, 'write'], env=env, stdin=subprocess.PIPE,
                                      stdout=subprocess.PIPE) as writer:
                    try:
                        if not select.select([writer.stdout], [], [], 8)[0] or writer.stdout.readline() != b'ready\n':
                            raise RuntimeError('guest clipboard publisher did not become ready')
                        formats = read('wl-paste', '--list-types').splitlines()
                        assert 'text/plain;charset=utf-8' in formats and 'text/uri-list' in formats
                        assert read('wl-paste', '--type', 'text/plain;charset=utf-8', '--no-newline') == 'first\n第二行'
                        assert read('wl-paste', '--type', 'text/uri-list', '--no-newline').strip() == 'file:///tmp/Mine%20clip.mov'
                        read(*guest, 'files')
                        subprocess.run(['wl-copy', '--type', 'text/plain;charset=utf-8'],
                                       input='external\n粘贴'.encode(), env=env, stdout=log, stderr=log,
                                       check=True, timeout=10)
                        read(*guest, 'read')
                    finally:
                        writer.stdin.close()
                        try:
                            writer.wait(timeout=5)
                        except subprocess.TimeoutExpired:
                            writer.kill()
                            writer.wait()
            finally:
                if server.poll() is None:
                    os.killpg(server.pid, signal.SIGTERM)
                    try:
                        server.wait(timeout=6)
                    except subprocess.TimeoutExpired:
                        os.killpg(server.pid, signal.SIGKILL)
                        server.wait()
    print('clipboard:Mine to wl-paste text and file URIs, wl-copy to Mine UTF-8')


if __name__ == '__main__':
    main()
