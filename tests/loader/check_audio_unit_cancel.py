#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- one owned protocol-only server, no user-session audio changes.
import argparse,array,json,math,os,re,selectors,shutil,signal,subprocess,sys,tempfile,time
from pathlib import Path
CONFIG = """# SPDX-License-Identifier: MIT -- authored private protocol-only test server.
context.properties = {
    core.daemon = true
    core.name = mine-reconnect-core
    support.dbus = false
    mem.allow-mlock = false
}
context.spa-libs = {
    audio.convert.* = audioconvert/libspa-audioconvert
    audio.adapt = audioconvert/libspa-audioconvert
    support.* = support/libspa-support
}
context.modules = [
    { name = libpipewire-module-protocol-native }
    { name = libpipewire-module-metadata }
    { name = libpipewire-module-spa-node-factory }
    { name = libpipewire-module-client-node }
    { name = libpipewire-module-access }
    { name = libpipewire-module-adapter }
    { name = libpipewire-module-link-factory }
    { name = libpipewire-module-protocol-pulse }
]
context.objects = [
    { factory = metadata args = { metadata.name = default } }
    { factory = spa-node-factory args = {
        factory.name = support.node.driver
        node.name = Mine-Private-Dummy-Driver
        priority.driver = 20000
    } }
    { factory = adapter args = {
        factory.name = support.null-audio-sink
        node.name = mine_private_reconnect_sink
        node.description = "Mine private reconnect sink"
        media.class = "Audio/Sink"
        audio.channels = 2
        audio.position = [ FL FR ]
        adapter.auto-port-config = { mode = dsp monitor = true position = preserve }
    } }
]
pulse.properties = {
    server.address = [ "unix:@PULSE_SOCKET@" ]
}
pulse.cmd = [ ]

stream.properties = { adapter.auto-port-config = { mode = dsp } }
"""
class Unobservable(Exception):pass
def waits(launcher):
    pids=[launcher];result=[];denied=False
    for pid in pids:
        try:pids.extend(int(v) for v in Path('/proc',str(pid),'task',str(pid),'children').read_text().split() if int(v) not in pids)
        except OSError:pass
    for pid in pids:
        try:tasks=list(Path('/proc',str(pid),'task').iterdir())
        except OSError:continue
        for task in tasks:
            try:
                number=(task/'syscall').read_text().split()[0];channel=(task/'wchan').read_text().strip()
                result.append({'pid':pid,'tid':int(task.name),'syscall':number,'wchan':channel})
            except PermissionError:denied=True
    return result,denied
def main():
    a=argparse.ArgumentParser();a.add_argument('mine',type=Path);a.add_argument('runtime',type=Path);a.add_argument('probe',type=Path);a.add_argument('--report',type=Path);args=a.parse_args()
    if sys.platform!='linux' or any(not shutil.which(v) for v in ('pipewire','pipewire-pulse','pactl','parec','pw-link')):
        print('SKIP: private Pulse/PipeWire test dependencies unavailable');return 77
    report={'scope':'real PCM then paused owned server; one Stop, joined callbacks quiet and Dispose0','stop_limit_ms':1000};children=[];logs=[];server=guest=capture=None;paused=False;pending=bytearray();exit_code=1
    with tempfile.TemporaryDirectory(prefix='mine-audio-cancel-') as directory:
        root=Path(directory);runtime=root/'runtime';runtime.mkdir(mode=0o700);(runtime/'pulse').mkdir(mode=0o700);socket=runtime/'pulse/native';config=root/'private.conf';config.write_text(CONFIG.replace('@PULSE_SOCKET@',str(socket)))
        env=dict(os.environ)
        for name in ('DBUS_SESSION_BUS_ADDRESS','PIPEWIRE_CONFIG_DIR','PIPEWIRE_CONFIG_PREFIX','PIPEWIRE_CONFIG_NAME','PIPEWIRE_REMOTE','PIPEWIRE_RUNTIME_DIR','PULSE_SERVER','PULSE_SINK','PULSE_SOURCE','PULSE_RUNTIME_PATH'):env.pop(name,None)
        for name in ('HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME','XDG_STATE_HOME','XDG_DATA_HOME'):
            path=root/name.lower();path.mkdir();env[name]=str(path)
        env.update(XDG_RUNTIME_DIR=str(runtime),PIPEWIRE_RUNTIME_DIR=str(runtime),PIPEWIRE_REMOTE='mine-reconnect-core',PULSE_SERVER='unix:'+str(socket),PULSE_RUNTIME_PATH=str(runtime/'pulse'),PULSE_SINK='mine_private_reconnect_sink',MINE_RUNTIME=str(args.runtime.resolve()))
        report['private_environment']={k:env[k] for k in ('PULSE_SERVER','PIPEWIRE_REMOTE','XDG_RUNTIME_DIR','MINE_RUNTIME')}
        def run(arguments):return subprocess.run(arguments,env=env,capture_output=True,text=True,timeout=2)
        def spawn(arguments,label,**kwargs):
            log=tempfile.TemporaryFile();logs.append((label,log));p=subprocess.Popen(arguments,env=env,stderr=log,**kwargs);children.append(p);return p
        def stop(p):
            if p is not None and p.poll() is None:
                p.terminate()
                try:p.wait(timeout=3)
                except subprocess.TimeoutExpired:p.kill();p.wait(timeout=3)
        def phase(wanted):
            end=time.monotonic()+5
            while time.monotonic()<end:
                while b'\n'in pending:
                    raw,_,rest=pending.partition(b'\n');pending[:]=rest;row=json.loads(raw);report.setdefault('guest_phases',[]).append(row)
                    if row['phase']==wanted:return row
                if guest.poll() is not None:
                    pending.extend(os.read(guest.stdout.fileno(),65536))
                    if b'\n'in pending:continue
                    raise RuntimeError('guest exited before '+wanted)
                with selectors.DefaultSelector() as selector:
                    selector.register(guest.stdout,selectors.EVENT_READ)
                    if selector.select(max(0,end-time.monotonic())):pending.extend(os.read(guest.stdout.fileno(),65536))
            raise RuntimeError('guest timeout '+wanted)
        def command(text,wanted):guest.stdin.write((text+'\n').encode());guest.stdin.flush();return phase(wanted)
        try:
            server=spawn(['pipewire','-c',str(config)],'server',stdout=subprocess.DEVNULL);report['owned_server_pid']=server.pid;end=time.monotonic()+6
            while time.monotonic()<end:
                if server.poll() is not None:raise RuntimeError('private server exited')
                if socket.is_socket():
                    found=run(['pactl','--server='+env['PULSE_SERVER'],'list','short','sinks'])
                    if not found.returncode and 'mine_private_reconnect_sink'in found.stdout:break
                time.sleep(.05)
            else:raise RuntimeError('private null sink not ready')
            pcm=root/'monitor.f32';capture=spawn(['parec','--server='+env['PULSE_SERVER'],'--device=mine_private_reconnect_sink.monitor','--latency-msec=10','--process-time-msec=10','--format=float32le','--rate=32000','--channels=2','--raw'],'capture',stdout=pcm.open('wb'))
            guest=spawn([str(args.mine.resolve()),'run',str(args.probe.resolve())],'guest',stdin=subprocess.PIPE,stdout=subprocess.PIPE);report['guest_launcher_pid']=guest.pid;phase('starting');linked=set();end=time.monotonic()+3
            while time.monotonic()<end:
                outputs=run(['pw-link','--remote=mine-reconnect-core','--output']).stdout.splitlines();inputs=run(['pw-link','--remote=mine-reconnect-core','--input']).stdout.splitlines();pairs=[]
                for channel in ('FL','FR'):
                    target='mine_private_reconnect_sink:playback_'+channel;source='mine_private_reconnect_sink:monitor_'+channel
                    pairs.extend((v,target) for v in outputs if v.endswith('_'+channel) and not v.startswith('mine_private_reconnect_sink:') and target in inputs)
                    pairs.extend((source,v) for v in inputs if v.endswith('_'+channel) and not v.startswith('mine_private_reconnect_sink:') and source in outputs)
                for pair in pairs:
                    if pair not in linked:
                        q=run(['pw-link','--remote=mine-reconnect-core',*pair])
                        if q.returncode:raise RuntimeError('private link failed '+q.stderr)
                        linked.add(pair)
                if len(pairs)==4:break
                time.sleep(.025)
            phase('ready');time.sleep(.6);command('sample','sample');paused_at=time.monotonic();os.kill(server.pid,signal.SIGSTOP);paused=True
            time.sleep(.1);sample1=command('sample','sample');first,denied1=waits(guest.pid);time.sleep(.05);sample2=command('sample','sample');second,denied2=waits(guest.pid)
            report.update(wait_sample1=first,wait_sample2=second,callbacks_while_paused=[sample1['callbacks'],sample2['callbacks']],paused_sampling_ms=(time.monotonic()-paused_at)*1000)
            poll=lambda rows:{(v['pid'],v['tid']) for v in rows if v['syscall'] in ('7','271','232','281','441') and 'poll' in v['wchan']}
            if not (poll(first)&poll(second)):
                if denied1 or denied2:raise Unobservable('owned render poll state denied by proc permissions')
                raise RuntimeError('render thread was not observed in two real poll waits')
            if report['paused_sampling_ms']>400:raise RuntimeError('pause sampling exceeded controlled400ms window')
            if sample1['callbacks']!=sample2['callbacks']:raise RuntimeError('render callbacks did not settle in paused poll')
            raw=pcm.read_bytes();samples=array.array('f');samples.frombytes(raw[:len(raw)//4*4]);report['PCM']={'bytes':len(raw),'nonzero':sum(abs(v)>.00001 for v in samples),'finite':all(math.isfinite(v) for v in samples)}
            if not report['PCM']['finite'] or report['PCM']['nonzero']<16000:raise RuntimeError('initial private PCM missing')
            complete=command('stop','complete');guest.wait(timeout=3);report['completion']=complete;report['guest_exit']=guest.returncode
            if guest.returncode or complete['dispose'] or complete['callbacks_at_join']!=complete['callbacks_after_quiet']:raise RuntimeError('guest Stop/join/quiet/Dispose failed')
            if complete['stop_ms']>=1000:raise RuntimeError('Stop waited for backend timeout: %.3fms'%complete['stop_ms'])
            exit_code=0;print('audio-unit-cancel:private PCM paused-server real poll Stop<1000ms joined quiet Dispose0')
        except Unobservable as e:report['skip']=str(e);exit_code=77;print('SKIP:',e)
        except Exception as e:report['error']=str(e);print('audio-unit-cancel:',e,file=sys.stderr)
        finally:
            if paused and server is not None and server.poll() is None:os.kill(server.pid,signal.SIGCONT);report['resumed_owned_server']=server.pid;paused=False
            for child in reversed(children):stop(child)
            report['owned_child_exits']={str(p.pid):p.returncode for p in children};report['logs']={}
            for label,log in logs:log.seek(0);report['logs'][label]=log.read().decode(errors='replace');log.close()
    report['exit']=exit_code
    if args.report:args.report.write_text(json.dumps(report,indent=2)+'\n')
    return exit_code
if __name__=='__main__':raise SystemExit(main())
