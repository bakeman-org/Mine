#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile


def main(peer, mine, runtime, guest):
    with tempfile.TemporaryDirectory(prefix='mine-presentation-') as temporary:
        env = dict(os.environ, XDG_RUNTIME_DIR=temporary, WAYLAND_DISPLAY='mine-configure',
                   MINE_GPU_UI='0', MINE_ISOLATED_UI='1')
        env.pop('WAYLAND_SOCKET', None)
        with (Path(temporary) / 'peer.log').open('w+') as log:
            server = subprocess.Popen([peer, 'presentation'], env=env, stdout=subprocess.PIPE,
                                      stderr=log, text=True)
            try:
                if not select.select([server.stdout], [], [], 5)[0] or server.stdout.readline().strip() != 'ready':
                    raise RuntimeError('Wayland peer did not start')
                subprocess.run([mine, 'run', '--runtime', runtime, guest, 'presentation'],
                               env=env, check=True, timeout=15)
                output = server.communicate(timeout=5)[0]
                print(output, end='')
                if server.returncode:
                    raise RuntimeError(f'Wayland peer exited with {server.returncode}')
            finally:
                if server.poll() is None:
                    server.terminate()
                    server.wait(timeout=5)
                log.seek(0)
                print(log.read(), end='', file=sys.stderr)


if __name__ == '__main__':
    main(*sys.argv[1:])
