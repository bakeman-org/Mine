#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Run under dbus-run-session to verify a guest status item without touching the desktop tray."""
import argparse
import array
import base64
import json
import os
from pathlib import Path
import socket
import struct
import subprocess
import tempfile
import time

import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

WATCHER = 'org.kde.StatusNotifierWatcher'
ITEM = 'org.kde.StatusNotifierItem'
MENU = 'com.canonical.dbusmenu'


class Watcher(dbus.service.Object):
    def __init__(self, bus):
        self.name = dbus.service.BusName(WATCHER, bus=bus, do_not_queue=True)
        super().__init__(self.name, '/StatusNotifierWatcher')
        self.item = None

    @dbus.service.method(WATCHER, in_signature='s', sender_keyword='sender')
    def RegisterStatusNotifierItem(self, value, sender=None):
        self.item = (sender, str(value)) if value.startswith('/') else (str(value), '/StatusNotifierItem')

    @dbus.service.method(dbus.PROPERTIES_IFACE, in_signature='ss', out_signature='v')
    def Get(self, interface, key):
        return self.GetAll(interface)[key]

    @dbus.service.method(dbus.PROPERTIES_IFACE, in_signature='s', out_signature='a{sv}')
    def GetAll(self, interface):
        return {'IsStatusNotifierHostRegistered': dbus.Boolean(True), 'ProtocolVersion': dbus.Int32(0),
                'RegisteredStatusNotifierItems': dbus.Array([], signature='s')}


class Appearance(dbus.service.Object):
    def __init__(self, bus):
        self.name = dbus.service.BusName('org.freedesktop.portal.Desktop', bus=bus, do_not_queue=True)
        super().__init__(self.name, '/org/freedesktop/portal/desktop')
        self.read = False

    @dbus.service.method('org.freedesktop.portal.Settings', in_signature='ss', out_signature='v')
    def Read(self, namespace, key):
        assert namespace == 'org.freedesktop.appearance' and key == 'color-scheme'
        self.read = True
        return dbus.UInt32(1, variant_level=1)  # Host dark scheme, independent of guest HOME.


def check_helper_token(bus, watcher, helper, env):
    """Exercise real SNI token delivery, including a token larger than 4 KiB."""
    peer, child = socket.socketpair(socket.AF_UNIX, socket.SOCK_SEQPACKET)
    watcher.item = None
    with subprocess.Popen([helper], stdin=child, stdout=subprocess.DEVNULL,
                          stderr=subprocess.PIPE, env=env) as process:
        child.close()
        try:
            fd = os.memfd_create('mine-status-token-test')
            try:
                pixels = base64.b64encode(bytes([0, 0, 255, 255]) * 16).decode()
                os.write(fd, json.dumps(dict(title='Mine token probe', enabled=True, hasMenu=False,
                                             side=4, icon=pixels, template=True, menu=[])).encode())
                peer.sendmsg([b'S'], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array('i', [fd]))])
            finally:
                os.close(fd)
            deadline = time.monotonic() + 5
            while time.monotonic() < deadline and process.poll() is None:
                context = GLib.MainContext.default()
                while context.pending():
                    context.iteration(False)
                if watcher.item:
                    name, path = watcher.item
                    obj = bus.get_object(name, path)
                    props = dbus.Interface(obj, dbus.PROPERTIES_IFACE).GetAll(ITEM)
                    pixmaps = props.get('IconPixmap', [])
                    foreground = bytes(pixmaps[0][2])[1:4] if pixmaps else b''
                    if props.get('Title') == 'Mine token probe' and sum(foreground) > 500:
                        break
                time.sleep(.005)
            else:
                raise RuntimeError('token probe helper did not export a readable dark-scheme template icon')
            item = dbus.Interface(obj, ITEM)
            token = 'mine-private-token:' + 'x' * 8192 + ':测试'
            item.ProvideXdgActivationToken(token)
            item.Activate(dbus.Int32(0), dbus.Int32(0))
            peer.settimeout(3)
            packet = peer.recv(128 * 1024)
            action, length, token_length = struct.unpack_from('=qII', packet)
            assert action == 0 and length == len(packet) and token_length == len(packet) - 16
            assert packet[16:] == token.encode('utf-8'), 'activation token changed or was truncated'
            peer.shutdown(socket.SHUT_RDWR)
            process.communicate(timeout=3)
            assert process.returncode == 0
        finally:
            peer.close()
            if process.poll() is None:
                process.kill()
                process.wait()
    watcher.item = None


def fixture(mine, probe):
    DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    watcher = Watcher(bus)
    appearance = Appearance(bus)
    with tempfile.TemporaryDirectory(prefix='mine-status-') as home:
        env = dict(os.environ, HOME=home, XDG_DATA_HOME=home, XDG_CACHE_HOME=home,
                   XDG_CONFIG_HOME=home, XDG_RUNTIME_DIR=home, QT_QPA_PLATFORM='offscreen',
                   QT_QPA_PLATFORMTHEME='', QT_STYLE_OVERRIDE='Fusion')
        env.pop('DISPLAY', None)
        env.pop('WAYLAND_DISPLAY', None)
        check_helper_token(bus, watcher, mine.parent / 'mine-status-item', env)
        assert appearance.read, 'helper did not consult the host color scheme'
        with subprocess.Popen([mine, 'run', probe, 'desktop'], env=env, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, text=True) as guest:
            try:
                limit = time.monotonic() + 10
                while time.monotonic() < limit and guest.poll() is None:
                    context = GLib.MainContext.default()
                    while context.pending():
                        context.iteration(False)
                    if watcher.item:
                        name, path = watcher.item
                        obj = bus.get_object(name, path)
                        props = dbus.Interface(obj, dbus.PROPERTIES_IFACE).GetAll(ITEM)
                        if props.get('Title') == 'Mine tray probe' and props.get('IconPixmap'):
                            break
                    time.sleep(.025)
                else:
                    raise RuntimeError('guest status item did not export its title and icon')
                pixmaps = props['IconPixmap']
                assert any(int(w) > 0 and bytes(pixels).count(255) >= int(w)*int(h) for w,h,pixels in pixmaps)
                assert any(any(p[i] > 200 and p[i+1] > 200 and p[i+2] < 40 and p[i+3] < 40
                               for i in range(0, len(p), 4))
                           for p in (bytes(row[2]) for row in pixmaps)), 'non-template icon lost its authored red'
                item = dbus.Interface(obj, ITEM)
                latencies = []

                def wait_title(title, start):
                    deadline = time.monotonic() + 3
                    while time.monotonic() < deadline and guest.poll() is None:
                        context = GLib.MainContext.default()
                        while context.pending():
                            context.iteration(False)
                        current = dbus.Interface(obj, dbus.PROPERTIES_IFACE).GetAll(ITEM)
                        if current.get('Title') == title:
                            latencies.append(time.monotonic() - start)
                            return current
                        time.sleep(.005)
                    raise RuntimeError('status event did not reach guest: ' + title)

                assert not props['ItemIsMenu']
                start = time.monotonic()
                item.Activate(dbus.Int32(0), dbus.Int32(0))
                props = wait_title('Mine tray activated', start)
                assert props['ItemIsMenu']
                menu = dbus.Interface(bus.get_object(name, props['Menu']), MENU)
                _, root = menu.GetLayout(0, -1, dbus.Array([], signature='s'))
                command = next(row for row in root[2] if row[1].get('label') == 'Open media')
                quit_command = next(row for row in root[2] if row[1].get('label') == 'Quit probe')
                start = time.monotonic()
                item.ContextMenu(dbus.Int32(0), dbus.Int32(0))
                wait_title('Mine tray context', start)
                start = time.monotonic()
                menu.Event(command[0], 'clicked', dbus.String(''), dbus.UInt32(0))
                wait_title('Mine tray opened', start)
                start = time.monotonic()
                menu.Event(quit_command[0], 'clicked', dbus.String(''), dbus.UInt32(0))
                out, err = guest.communicate(timeout=5)
                assert guest.returncode == 0 and 'status:item visibility' in out, (out, err)
                assert not bus.name_has_owner(name), 'helper survived item removal and guest exit'
                # Events wake the main loop directly, independently of the
                # 200 ms timer used to discover arbitrary button/menu edits.
                assert max(latencies) < .16, latencies
            finally:
                if guest.poll() is None:
                    guest.kill()
                    guest.wait()
    print('status:private watcher icon, Activate, ContextMenu, menu actions, quit; main-thread wake seconds',
          ','.join(f'{seconds:.4f}' for seconds in latencies))


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('--mine', type=Path, required=True)
    parser.add_argument('--probe', type=Path, required=True)
    parser.add_argument('--private-bus', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.private_bus:
        fixture(args.mine.resolve(), args.probe.resolve())
    else:
        import sys
        subprocess.run(['dbus-run-session', '--', sys.executable, __file__, *sys.argv[1:], '--private-bus'], check=True)
