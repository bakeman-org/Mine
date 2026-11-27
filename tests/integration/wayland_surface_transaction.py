#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Check child-buffer publication in an owned virtual KWin, never the user desktop.

python3 tests/integration/wayland_surface_transaction.py --build build --output NEW_DIR [--gpu]
Requires kwin_wayland, dbus-run-session, Pillow and NumPy. Deliberately separate
from headless CTest; failures are errors, not simulated compositor successes.
"""
import argparse
import json
import os
from pathlib import Path
import select
import signal
import subprocess
import sys
import tempfile
import time


def compositor_child():
    runtime = Path(os.environ['XDG_RUNTIME_DIR'])
    (runtime / 'bus-address').write_text(os.environ['DBUS_SESSION_BUS_ADDRESS'])
    os.execvp('kwin_wayland', ['kwin_wayland', '--virtual', '--no-lockscreen',
              '--no-global-shortcuts', '--no-kactivities', '--width', '640',
              '--height', '480', '--socket', 'mine-ui-test'])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--build', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--gpu', action='store_true')
    args = parser.parse_args()
    from PIL import Image
    import numpy as np
    build = args.build.resolve(strict=True)
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=False)
    probe = build / 'bin/mine-wayland-surface-transaction'
    capture = build / 'bin/mine-wayland-capture'
    if not probe.is_file() or not capture.is_file():
        raise RuntimeError('Build both surface-transaction and capture targets first')
    result = {'probe': str(probe), 'gpu_parent': args.gpu, 'stages': []}
    actor = server = None
    status = 1
    with tempfile.TemporaryDirectory(prefix='mine-surface-transaction-') as temporary:
        runtime = Path(temporary)
        env = dict(os.environ)
        for key in ['WAYLAND_DISPLAY', 'WAYLAND_SOCKET', 'DISPLAY', 'XAUTHORITY',
                    'DBUS_SESSION_BUS_ADDRESS', 'DBUS_STARTER_ADDRESS',
                    'DBUS_STARTER_BUS_TYPE', 'SESSION_MANAGER', 'XDG_SESSION_ID']:
            env.pop(key, None)
        for key in ['HOME', 'XDG_RUNTIME_DIR', 'XDG_CONFIG_HOME', 'XDG_DATA_HOME',
                    'XDG_CACHE_HOME', 'XDG_STATE_HOME']:
            folder = runtime if key == 'XDG_RUNTIME_DIR' else runtime / key.lower()
            folder.mkdir(mode=0o700, exist_ok=True)
            env[key] = str(folder)
        env.update(QT_QPA_PLATFORM='offscreen', QT_QPA_PLATFORMTHEME='kde',
                   QT_STYLE_OVERRIDE='Fusion', KWIN_COMPOSE='O2',
                   KWIN_SCREENSHOT_NO_PERMISSION_CHECKS='1', MINE_ISOLATED_UI='1')
        with (output / 'kwin.log').open('w') as kwin_log, (output / 'native.err').open('w') as error:
            try:
                command = ['dbus-run-session', '--', sys.executable,
                           str(Path(__file__).resolve()), '--compositor-child']
                server = subprocess.Popen(command, env=env, stdout=kwin_log,
                                          stderr=kwin_log, start_new_session=True)
                deadline = time.monotonic() + 20
                while not (runtime / 'mine-ui-test').is_socket():
                    if server.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError('Owned compositor did not create its socket')
                    time.sleep(.05)
                env['DBUS_SESSION_BUS_ADDRESS'] = (runtime / 'bus-address').read_text()
                env['WAYLAND_DISPLAY'] = 'mine-ui-test'
                actor = subprocess.Popen([str(probe)] + (['gpu'] if args.gpu else []),
                          env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=error, text=True)

                def receive():
                    if not select.select([actor.stdout], [], [], 10)[0]:
                        raise TimeoutError('Native stage acknowledgement')
                    return json.loads(actor.stdout.readline())

                def stage(label, reply, expected):
                    time.sleep(.15)
                    start = time.monotonic_ns()
                    path = output / (label + '.png')
                    shot = subprocess.run([str(capture), str(path)], env=env,
                            capture_output=True, text=True, check=True, timeout=15)
                    pixels = np.asarray(Image.open(path).convert('RGB'))
                    red = int(np.all(pixels == [255, 0, 0], axis=2).sum())
                    result['stages'].append({'stage': label, 'native': reply,
                        'capture_begin_ns': start, 'capture_end_ns': time.monotonic_ns(),
                        'path': str(path), 'metadata': json.loads(shot.stdout),
                        'red_pixels': red, 'expected_red': expected, 'ok': red == expected})

                stage('attached', receive(), 16000)
                steps = [('pending', 16000 if args.gpu else 0), ('publish', 0),
                         ('redraw', 4000), ('scale-pending', 4000 if args.gpu else 0),
                         ('scale-publish', 0), ('redraw2', 4000), ('pending-detach', 0),
                         ('publish', 0), ('detach', 0), ('detach', 0), ('flush', 0)]
                counts = {}
                for command, expected in steps:
                    actor.stdin.write(command + '\n')
                    actor.stdin.flush()
                    counts[command] = counts.get(command, 0) + 1
                    stage(command + '-' + str(counts[command]), receive(), expected)
                actor.stdin.write('quit\n')
                actor.stdin.flush()
                result['native_exit'] = actor.wait(timeout=10)
                status = 0 if result['native_exit'] == 0 and all(row['ok'] for row in result['stages']) else 1
            except BaseException as failure:
                result['error'] = repr(failure)
            finally:
                result['cleanup_terminated_actor'] = actor is not None and actor.poll() is None
                if actor is not None and actor.poll() is None:
                    actor.terminate()
                    actor.wait(timeout=5)
                if server is not None and server.poll() is None:
                    os.killpg(server.pid, signal.SIGTERM)
                    try:
                        server.wait(timeout=5)
                    except subprocess.TimeoutExpired:
                        os.killpg(server.pid, signal.SIGKILL)
                        server.wait()
                result['server_exit'] = server.poll() if server else None
    result['test_exit'] = status
    (output / 'result.json').write_text(json.dumps(result, indent=2) + '\n')
    print(json.dumps({'output': str(output), 'test_exit': status,
                      'native_exit': result.get('native_exit'), 'error': result.get('error')}))
    return status


if __name__ == '__main__':
    if sys.argv[1:] == ['--compositor-child']:
        compositor_child()
    else:
        raise SystemExit(main())
