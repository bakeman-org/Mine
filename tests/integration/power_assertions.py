#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify real D-Bus cookies, activity calls and inhibitor FD lifetime on a private bus."""
import argparse
import os
from pathlib import Path
import select
import subprocess
import sys
import time
import dbus
import dbus.service
from dbus.mainloop.glib import DBusGMainLoop
from gi.repository import GLib

class ScreenSaver(dbus.service.Object):
    def __init__(self,bus):
        self.name=dbus.service.BusName('org.freedesktop.ScreenSaver',bus=bus,do_not_queue=True)
        super().__init__(self.name,'/org/freedesktop/ScreenSaver')
        self.held={};self.released=[];self.activity=0
    @dbus.service.method('org.freedesktop.ScreenSaver',in_signature='ss',out_signature='u')
    def Inhibit(self,application,reason):
        assert str(application)=='Mine macOS application' and str(reason)=='Mine probe display'
        self.held[17]=str(reason);return dbus.UInt32(17)
    @dbus.service.method('org.freedesktop.ScreenSaver',in_signature='u',out_signature='')
    def UnInhibit(self,cookie):
        self.released.append(int(cookie));del self.held[int(cookie)]
    @dbus.service.method('org.freedesktop.ScreenSaver',in_signature='',out_signature='')
    def SimulateUserActivity(self):
        self.activity+=1

class Login(dbus.service.Object):
    def __init__(self,bus):
        self.name=dbus.service.BusName('org.freedesktop.login1',bus=bus,do_not_queue=True)
        super().__init__(self.name,'/org/freedesktop/login1');self.pipes={}
    @dbus.service.method('org.freedesktop.login1.Manager',in_signature='ssss',out_signature='h')
    def Inhibit(self,what,who,why,mode):
        what=str(what)
        assert what in ('idle','sleep') and str(who)=='Mine macOS application'
        assert str(why)=='Mine probe '+what and str(mode)=='block'
        read,write=os.pipe2(os.O_CLOEXEC|os.O_NONBLOCK);self.pipes[what]=read
        result=dbus.types.UnixFd(write);os.close(write);return result

def fixture(mine,probe):
    DBusGMainLoop(set_as_default=True);bus=dbus.SessionBus()
    screen,login=ScreenSaver(bus),Login(bus)
    env=dict(os.environ,DBUS_SYSTEM_BUS_ADDRESS=os.environ['DBUS_SESSION_BUS_ADDRESS'])
    with subprocess.Popen([mine,'run',probe,'fixture'],env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE) as p:
        output=[];held=released=False;deadline=time.monotonic()+15
        try:
            while time.monotonic()<deadline and p.poll() is None:
                context=GLib.MainContext.default()
                while context.pending():context.iteration(False)
                if select.select([p.stdout],[],[],.01)[0]:
                    line=p.stdout.readline().decode();output.append(line)
                    if line=='power:held\n':
                        assert screen.held=={17:'Mine probe display'} and screen.activity==2
                        assert set(login.pipes)=={'idle','sleep'}
                        for fd in login.pipes.values():
                            try:os.read(fd,1)
                            except BlockingIOError:pass
                            else:raise AssertionError('inhibitor closed before release')
                        held=True;p.stdin.write(b'1');p.stdin.flush()
                    elif line=='power:released\n':
                        assert held and not screen.held and screen.released==[17]
                        for fd in login.pipes.values():assert os.read(fd,1)==b''
                        released=True;p.stdin.write(b'2');p.stdin.flush()
            if p.poll() is None:raise RuntimeError('power probe timed out')
            out,err=p.communicate(timeout=2);output.append(out.decode())
            assert p.returncode==0 and held and released, (output,err.decode())
        finally:
            if p.poll() is None:p.kill();p.wait()
            for fd in login.pipes.values():os.close(fd)
    bus.release_name('org.freedesktop.ScreenSaver');bus.release_name('org.freedesktop.login1')
    absent=subprocess.run([mine,'run',probe,'unavailable'],env=env,capture_output=True,text=True,timeout=8)
    assert absent.returncode==0 and 'power:unavailable' in absent.stdout, (absent.stdout,absent.stderr)
    print('power:private bus cookies activity pulses live inhibitor descriptors release and absent-service errors passed')

if __name__=='__main__':
    parser=argparse.ArgumentParser();parser.add_argument('--mine',type=Path,required=True);parser.add_argument('--probe',type=Path,required=True)
    parser.add_argument('--private-bus',action='store_true',help=argparse.SUPPRESS);args=parser.parse_args()
    if args.private_bus:fixture(args.mine.resolve(),args.probe.resolve())
    else:subprocess.run(['dbus-run-session','--',sys.executable,__file__,*sys.argv[1:],'--private-bus'],check=True)
