#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Verify current namespace IPv4 snapshots; never mutate the parent network."""
import argparse,errno,fcntl,json,os,struct,subprocess,sys,tempfile
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
for name in ['mine','runtime','probe']:p.add_argument('--'+name,type=Path,required=True)
p.add_argument('--output',type=Path)
p.add_argument('--child',action='store_true');p.add_argument('--parent-netns');a=p.parse_args()
a.mine=a.mine.resolve(strict=True);a.runtime=a.runtime.resolve(strict=True);a.probe=a.probe.resolve(strict=True);a.output=a.output.resolve() if a.output else Path(tempfile.mkdtemp(prefix='mine-sc-results-'))/'evidence'
if not a.child:
 a.output.mkdir(parents=True,exist_ok=False)
 command=['unshare','-Urn',sys.executable,str(Path(__file__).resolve()),'--child','--parent-netns',os.readlink('/proc/self/ns/net')]
 for key in ['mine','runtime','probe','output']:command+=['--'+key,str(getattr(a,key))]
 run=subprocess.run(command,capture_output=True,text=True,timeout=45)
 (a.output/'namespace.out').write_text(run.stdout);(a.output/'namespace.err').write_text(run.stderr)
 result={'command':command,'exit':run.returncode,'parent_network':os.readlink('/proc/self/ns/net')}
 (a.output/'parent-result.json').write_text(json.dumps(result,indent=2)+'\n')
 print(json.dumps(result))
 if run.returncode: sys.stderr.write(run.stderr)
 raise SystemExit(run.returncode)
current=os.readlink('/proc/self/ns/net')
if not a.parent_netns or a.parent_netns==current:raise RuntimeError('Refuse all setup outside a distinct owned network namespace')
report={'parent_network':a.parent_netns,'child_network':current,'cases':[],'setup':[]}
def setup(*args):
 command=['ip',*args];run=subprocess.run(command,capture_output=True,text=True,check=True);report['setup'].append(command)
def open_tap(name):
 fd=os.open('/dev/net/tun',os.O_RDWR|os.O_CLOEXEC)
 try:
  # TUNSETIFF and IFF_TAP | IFF_NO_PI. An open queue gives this private link carrier.
  fcntl.ioctl(fd,0x400454ca,struct.pack('16sH22x',name.encode('ascii'),0x1002))
 except OSError:
  os.close(fd)
  raise
 report['setup'].append(['tap',name])
 return fd
setup('link','set','lo','up')
owned_taps=[]
for interface,address in [('mine0','192.0.2.1/24'),('mine1','198.51.100.1/24')]:
 try:
  setup('link','add',interface,'type','dummy')
 except subprocess.CalledProcessError as error:
  if 'Unknown device type' not in error.stderr: raise
  try:
   owned_taps.append(open_tap(interface))
  except OSError as tap_error:
   if tap_error.errno not in (errno.ENOENT,errno.EACCES,errno.EPERM,errno.ENODEV,errno.ENOTTY,errno.EOPNOTSUPP): raise
   print(f'The isolated namespace cannot create dummy or TAP interfaces ({tap_error.strerror})', file=sys.stderr)
   raise SystemExit(77)
 setup('addr','add',address,'dev',interface);setup('link','set',interface,'up')
env=dict(os.environ,LC_ALL='C')
for key in ['HOME','XDG_CONFIG_HOME','XDG_DATA_HOME','XDG_CACHE_HOME','XDG_STATE_HOME']:
 directory=a.output/key.lower();directory.mkdir();env[key]=str(directory)
cases=[('no_default',None,'-','-'),('direct_default',('route','add','default','dev','mine0','metric','100'),'mine0','-'),('gateway_default',('route','replace','default','via','192.0.2.2','dev','mine0','metric','100'),'mine0','192.0.2.2'),('lower_metric_other_interface',('route','add','default','dev','mine1','metric','5'),'mine1','-'),('route_removed_fallback',('route','del','default','dev','mine1','metric','5'),'mine0','192.0.2.2')]
for label,change,interface,router in cases:
 if change:setup(*change)
 command=[str(a.mine),'run','--runtime',str(a.runtime),str(a.probe),interface,router]
 run=subprocess.run(command,capture_output=True,text=True,env=env,timeout=8)
 report['cases'].append({'case':label,'command':command,'exit':run.returncode,'stdout':run.stdout,'stderr':run.stderr,'routes':Path('/proc/net/route').read_text()})
report['test_exit']=int(any(case['exit']for case in report['cases']))
for fd in owned_taps: os.close(fd)
(a.output/'result.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps({'test_exit':report['test_exit'],'cases':len(report['cases']),'namespace':current}));raise SystemExit(report['test_exit'])
