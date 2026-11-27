#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
import argparse,json,os,select,subprocess,tempfile
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--binary',type=Path,required=True);p.add_argument('--peer',type=Path,default=Path(__file__).resolve().parent/'peer');p.add_argument('--output',type=Path);a=p.parse_args();base=Path(__file__).resolve().parent;out=(a.output or Path(tempfile.mkdtemp(prefix='mine-configure-results-'))/'evidence').resolve();out.mkdir(parents=True,exist_ok=False)
with tempfile.TemporaryDirectory(prefix='mine-configure-')as folder:
 env=dict(os.environ,XDG_RUNTIME_DIR=folder,WAYLAND_DISPLAY='mine-configure')
 with(out/'peer.err').open('w')as err:
  server=subprocess.Popen([a.peer.resolve()],env=env,stdout=subprocess.PIPE,stderr=err,text=True)
  try:
   if not select.select([server.stdout],[],[],5)[0]or server.stdout.readline().strip()!='ready':raise RuntimeError('peer ready')
   with(out/'native.out').open('w')as stdout,(out/'native.err').open('w')as stderr:run=subprocess.run([a.binary.resolve()],env=dict(env,WAYLAND_DEBUG='client'),stdout=stdout,stderr=stderr,timeout=15)
   tail=server.communicate(timeout=5)[0];(out/'peer.out').write_text('ready\n'+tail);rows=[json.loads(line)for line in(out/'native.out').read_text().splitlines()];report={'output':str(out),'binary':str(a.binary.resolve()),'client_exit':run.returncode,'peer_exit':server.returncode,'summary':rows[-1],'failures':[x for x in rows if x.get('ok')is False]};(out/'result.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
  finally:
   if server.poll()is None:server.terminate();server.wait(timeout=5)
raise SystemExit(run.returncode or server.returncode)
