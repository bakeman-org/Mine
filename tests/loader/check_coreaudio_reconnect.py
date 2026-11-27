#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- manages only its own private PipeWire process.
import argparse,json,os,selectors,shutil,subprocess,tempfile,time
from pathlib import Path

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument('mine',type=Path);parser.add_argument('runtime',type=Path);parser.add_argument('probe',type=Path)
    parser.add_argument('--config',type=Path,default=Path(__file__).with_name('pipewire.conf.in'))
    parser.add_argument('--report',type=Path)
    args=parser.parse_args()
    if not shutil.which('pipewire') or not shutil.which('pipewire-pulse') or not shutil.which('pactl'):
        print('SKIP: private PipeWire/Pulse tools unavailable');return 77
    report={'scope':'owned protocol-only server; no active AudioUnit or physical devices','events':[]}
    child=server=None;logs=[];output=[];pending=bytearray()
    with tempfile.TemporaryDirectory(prefix='mine-pulse-reconnect-') as directory:
        root=Path(directory);runtime=root/'runtime';runtime.mkdir(mode=0o700);(runtime/'pulse').mkdir(mode=0o700)
        config=root/'private.conf';socket=runtime/'pulse/native'
        config.write_text(args.config.read_text().replace('@PULSE_SOCKET@',str(socket)))
        env=dict(os.environ)
        for key in ('PIPEWIRE_REMOTE','PIPEWIRE_RUNTIME_DIR','PIPEWIRE_CONFIG_DIR','PIPEWIRE_CONFIG_PREFIX','PIPEWIRE_CONFIG_NAME','PULSE_SERVER','PULSE_RUNTIME_PATH','DBUS_SESSION_BUS_ADDRESS'):
            env.pop(key,None)
        env.update(XDG_RUNTIME_DIR=str(runtime),PIPEWIRE_RUNTIME_DIR=str(runtime),PIPEWIRE_REMOTE='mine-reconnect-core',
                   PULSE_SERVER='unix:'+str(socket),PULSE_RUNTIME_PATH=str(runtime/'pulse'),MINE_RUNTIME=str(args.runtime.resolve()))
        for key in ('HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME','XDG_STATE_HOME','XDG_DATA_HOME'):
            folder=root/key.lower();folder.mkdir();env[key]=str(folder)
        report['private_environment']={key:env[key] for key in ('XDG_RUNTIME_DIR','PIPEWIRE_RUNTIME_DIR','PIPEWIRE_REMOTE','PULSE_SERVER','MINE_RUNTIME')}
        report['config']=config.read_text()
        def wait_line(wanted,timeout=12):
            end=time.monotonic()+timeout
            while time.monotonic()<end:
                while b'\n' in pending:
                    line,_,rest=pending.partition(b'\n');pending[:]=rest
                    line=line.decode(errors='replace');output.append(line)
                    if line==wanted:return
                if child.poll() is not None:
                    data=os.read(child.stdout.fileno(),65536)
                    pending.extend(data)
                    if b'\n' in pending:continue
                    raise RuntimeError('guest exited before '+wanted+': '+str(child.returncode)+' '+repr(output))
                with selectors.DefaultSelector() as selector:
                    selector.register(child.stdout,selectors.EVENT_READ)
                    if selector.select(max(0,end-time.monotonic())):pending.extend(os.read(child.stdout.fileno(),65536))
            raise RuntimeError('timeout before '+wanted+': '+repr(output))
        def send(value):child.stdin.write((value+'\n').encode());child.stdin.flush()
        def start_server():
            nonlocal server
            log=tempfile.TemporaryFile();logs.append(log)
            server=subprocess.Popen(['pipewire','-c',str(config)],env=env,stdout=log,stderr=log)
            report['events'].append({'start_owned_server':server.pid})
            end=time.monotonic()+7
            while time.monotonic()<end:
                if server.poll() is not None:raise RuntimeError('owned server exited '+str(server.returncode))
                if socket.is_socket():
                    q=subprocess.run(['pactl','--server='+env['PULSE_SERVER'],'list','short','sinks'],env=env,capture_output=True,text=True,timeout=2)
                    if q.returncode==0 and 'mine_private_reconnect_sink' in q.stdout:
                        report['events'].append({'private_sinks':q.stdout.strip()});return
                time.sleep(.05)
            raise RuntimeError('private Pulse server/null sink not ready')
        def stop_server():
            nonlocal server
            if server is not None:
                pid=server.pid
                if server.poll() is None:
                    server.terminate()
                    try:server.wait(timeout=4)
                    except subprocess.TimeoutExpired:server.kill();server.wait(timeout=4)
                report['events'].append({'stop_owned_server':pid,'exit':server.returncode});server=None
        try:
            assert not socket.exists()
            error=tempfile.TemporaryFile();logs.append(error)
            child=subprocess.Popen([str(args.mine.resolve()),'run',str(args.probe.resolve())],env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=error)
            report['guest_pid']=child.pid
            wait_line('listener ready offline')
            report['events'].append('same guest registered while server absent')
            start_server();send('online1');wait_line('online1 callback and enumeration')
            stop_server();send('offline');wait_line('offline callback and real error')
            start_server();send('online2');wait_line('coreaudio-reconnect:offline metadata real callbacks online offline restart devices remove')
            child.wait(timeout=5)
            if child.returncode:raise RuntimeError('guest exit '+str(child.returncode))
            report['exit']=0;print(output[-1]);return 0
        except BaseException as error:
            report['error']=str(error);report['exit']=1
            print('coreaudio-reconnect fixture:',error);return 1
        finally:
            if child and child.poll() is None:
                child.terminate()
                try:child.wait(timeout=4)
                except subprocess.TimeoutExpired:child.kill();child.wait(timeout=4)
            stop_server();report['guest_exit']=child.returncode if child else None;report['guest_stdout']=output
            report['logs']=[]
            for log in logs:
                log.seek(0);report['logs'].append(log.read().decode(errors='replace'));log.close()
            if args.report:args.report.write_text(json.dumps(report,indent=2)+'\n')

if __name__=='__main__':raise SystemExit(main())
