#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- own SSA/PHI GPU oracle, no external shader bodies.
from pathlib import Path
import argparse
import ctypes as C
import hashlib
import json
import os
import struct

args=argparse.ArgumentParser()
args.add_argument('--air',type=Path,required=True);args.add_argument('--vk',type=Path)
args.add_argument('--fixture',type=Path,required=True);args.add_argument('--output-dir',type=Path,required=True)
args.add_argument('--baseline',action='store_true');cfg=args.parse_args();cfg.output_dir.mkdir(parents=True,exist_ok=True)
P=C.c_void_p;U=C.c_uint32;S=C.c_size_t
class Options(C.Structure):_fields_=[('size',U),('flags',U),('local',U*3)]
class Metrics(C.Structure):_fields_=[(n,C.c_uint64) for n in ['parse','lower','emit','validate','rss']]+[('hit',U),('reserved',U)]
class Binding(C.Structure):_fields_=[('index',U),('buffer',P),('offset',C.c_uint64),('size',C.c_uint64)]
class Dispatch(C.Structure):_fields_=[('group',P),('groups',U*3)]
class Stats(C.Structure):_fields_=[(n,C.c_uint64) for n in ['pipelines','hits','buffers','groups','submits','dispatches','waits','barriers']]+[('errors',U),('reserved',U)]
class DeviceInfo(C.Structure):_fields_=[('name',C.c_char*256)]+[(n,U) for n in ['vendor','device','api','driver']]
a=C.CDLL(str(cfg.air.resolve()))
a.mine_air_parse_library.argtypes=[P,S,U,C.POINTER(P),P,S];a.mine_air_compile_kernel.argtypes=[P,C.c_char_p,P,C.POINTER(P),P,S];a.mine_air_library_destroy.argtypes=[P];a.mine_air_module_destroy.argtypes=[P]
a.mine_air_library_kernel_count.argtypes=[P];a.mine_air_library_kernel_count.restype=S
a.mine_air_library_kernel_name.argtypes=[P,S];a.mine_air_library_kernel_name.restype=C.c_char_p
a.mine_air_module_words.argtypes=[P,C.POINTER(S)];a.mine_air_module_words.restype=P
a.mine_air_module_local_size.argtypes=[P];a.mine_air_module_local_size.restype=C.POINTER(U)
a.mine_air_module_metrics.argtypes=[P];a.mine_air_module_metrics.restype=Metrics
checks=0;owned={'libraries':[],'modules':[],'devices':[],'buffers':[],'pipelines':[],'groups':[]}
def check(ok,why):
 global checks
 assert ok,why
 checks+=1
def parse(ir):
 lib=P();diag=C.create_string_buffer(4096);status=a.mine_air_parse_library(ir,len(ir),1,C.byref(lib),diag,len(diag));check(status==0,diag.value.decode());owned['libraries'].append(lib);return lib
def names(lib):return [a.mine_air_library_kernel_name(lib,i).decode() for i in range(a.mine_air_library_kernel_count(lib))]
def compile(lib,name,local=8,flags=0):
 m=P();diag=C.create_string_buffer(4096);opt=Options(C.sizeof(Options),flags,(U*3)(local,1,1));status=a.mine_air_compile_kernel(lib,name.encode(),C.byref(opt),C.byref(m),diag,len(diag))
 if m.value:owned['modules'].append(m)
 return status,m,diag.value.decode()
def good(lib,name,local=8,flags=0):
 status,m,diag=compile(lib,name,local,flags);check(status==0,diag);return m
def code(module):
 size=S();p=a.mine_air_module_words(module,C.byref(size));return C.string_at(p,size.value)
def ops(binary):
 w=struct.unpack('<'+'I'*(len(binary)//4),binary);i=5;result=[]
 while i<len(w):
  count=w[i]>>16;check(count>0 and i+count<=len(w),'valid SPV instruction word span');result.append((w[i]&65535,w[i+1:i+count]));i+=count
 return result
ir=cfg.fixture.read_bytes();cases=['own_tree3','own_ladder4','own_fork4'];lib=parse(ir);check(names(lib)==cases+['own_plain'],'all original entries and order')
if cfg.baseline:
 records=[]
 for name in cases:
  status,m,diag=compile(lib,name);check(status==4 and not m.value and 'merge block for another header' in diag,name+': '+diag);records.append({'entry':name,'status':status,'diagnostic':diag})
 for lib in owned['libraries']:a.mine_air_library_destroy(lib)
 report={'checks':checks,'exit':0,'old_validator_rejections':records,'scope':'actual old AS2/fast compiler on authored shared-merge LLVM; not a mocked validator'}
 (cfg.output_dir/'cfg-baseline.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2));raise SystemExit(0)

v=C.CDLL(str(cfg.vk.resolve()));v.mine_vk_device_create.argtypes=[U,U,C.POINTER(P),P,S];v.mine_vk_device_destroy.argtypes=[P];v.mine_vk_device_get_stats.argtypes=[P];v.mine_vk_device_get_stats.restype=Stats
v.mine_vk_device_get_info.argtypes=[P];v.mine_vk_device_get_info.restype=DeviceInfo
v.mine_vk_buffer_create.argtypes=[P,C.c_uint64,C.POINTER(P),P,S];v.mine_vk_buffer_destroy.argtypes=[P];v.mine_vk_buffer_contents.argtypes=[P];v.mine_vk_buffer_contents.restype=P
v.mine_vk_pipeline_create.argtypes=[P,P,C.POINTER(P),P,S];v.mine_vk_pipeline_destroy.argtypes=[P]
v.mine_vk_group_create.argtypes=[P,P,S,C.POINTER(P),P,S];v.mine_vk_group_destroy.argtypes=[P];v.mine_vk_execute.argtypes=[P,P,S,P,P,S]
def make(kind,function,*args):
 p=P();diag=C.create_string_buffer(4096);status=function(*args,C.byref(p),diag,len(diag));check(status==0,diag.value.decode());owned[kind].append(p);return p
N,LIMIT=128,97
inputValues=[(i-64)*.125 for i in range(N)];inputBytes=struct.pack('<'+'f'*N,*inputValues);limitBytes=struct.pack('<I',LIMIT)
intSentinel=0xdeadbeef;floatSentinel=-987.25;records=[]
def leaf(name,x):
 if name=='own_tree3':return (1 if x&2 else 2) if x&1 else 0
 if name=='own_ladder4':return ((2 if x&4 else 3) if x&2 else 1) if x&1 else 0
 if name=='own_fork4':return (0 if x&2 else 1) if x&1 else (2 if x&4 else 3)
 raise AssertionError(name)
try:
 before=code(good(lib,'own_plain',flags=1));check(a.mine_air_module_metrics(owned['modules'][-1]).hit==0,'plain explicit no-cache')
 vendor=int(os.environ.get('MINE_METAL_TEST_VENDOR','0'),0);dev=make('devices',v.mine_vk_device_create,vendor,1);info=v.mine_vk_device_get_info(dev);check(not vendor or info.vendor==vendor,'actual required hardware')
 buffers=[make('buffers',v.mine_vk_buffer_create,dev,size) for size in [N*4,4,N*4,N*4]];mapped=[v.mine_vk_buffer_contents(b) for b in buffers]
 C.memmove(mapped[0],inputBytes,len(inputBytes));C.memmove(mapped[1],limitBytes,4)
 for name in cases:
  canonical=None
  for local in [8,16]:
   module=good(lib,name,local);check(a.mine_air_module_metrics(module).hit==0,'new local-size code miss')
   binary=code(module);instructions=ops(binary);merges=[operands[0] for op,operands in instructions if op==247]
   check(len(merges)==len(set(merges)),'distinct SPV selection merge per header')
   phiCount=sum(op==245 for op,_ in instructions);check(phiCount>=4,'inner synthesized PHI plus outer integer/float PHI')
   if local==8:canonical=binary
   check([a.mine_air_module_local_size(module)[i] for i in range(3)]==[local,1,1],'compiled local size unchanged by CFG normalization')
   cached=good(lib,name,local);check(a.mine_air_module_metrics(cached).hit==1 and code(cached)==binary,'validated immutable cached module')
   rebuilt=good(lib,name,local,flags=1);check(a.mine_air_module_metrics(rebuilt).hit==0 and code(rebuilt)==binary,'repeat fresh normalization byte stable')
   pipeline=make('pipelines',v.mine_vk_pipeline_create,dev,module);bindings=(Binding*4)(*(Binding(i,buffers[i],0,[N*4,4,N*4,N*4][i]) for i in range(4)));group=make('groups',v.mine_vk_group_create,pipeline,bindings,4)
   C.memmove(mapped[2],struct.pack('<'+'I'*N,*([intSentinel]*N)),N*4);C.memmove(mapped[3],struct.pack('<'+'f'*N,*([floatSentinel]*N)),N*4)
   dispatch=Dispatch(group,(U*3)(N//local,1,1));diag=C.create_string_buffer(4096);status=v.mine_vk_execute(dev,C.byref(dispatch),1,None,diag,len(diag));check(status==0,diag.value.decode())
   actualI=C.string_at(mapped[2],N*4);actualF=C.string_at(mapped[3],N*4);counts=[0]*(3 if name=='own_tree3' else 4)
   for x in range(N):
    k=leaf(name,x) if x<LIMIT else None
    if k is not None:counts[k]+=1
    ei=x+(k+1)*101 if k is not None else intSentinel;ef=inputValues[x]+(k+1)*2 if k is not None else floatSentinel
    check(actualI[4*x:4*x+4]==struct.pack('<I',ei),name+' integer PHI/guard '+str(x));check(actualF[4*x:4*x+4]==struct.pack('<f',ef),name+' float PHI/guard '+str(x))
   check(min(counts)>0,'all PHI inputs exercised');check(C.string_at(mapped[0],N*4)==inputBytes and C.string_at(mapped[1],4)==limitBytes,'input and AS2 limit unchanged')
   records.append({'entry':name,'local_size':local,'active':LIMIT,'guard':N-LIMIT,'branch_counts':counts,'integer_float_bitwise_values':N*2,'selection_headers':len(merges),'unique_merges':len(set(merges)),'phi_count':phiCount,'spv_sha256':hashlib.sha256(binary).hexdigest(),'phase_ns_single_sample':{field:getattr(a.mine_air_module_metrics(module),field) for field in ['parse','lower','emit','validate']}})
  fresh=parse(ir);check(code(good(fresh,name))==canonical,'fresh library deterministic code')
  check(names(lib)==cases+['own_plain'],'normalization left source library entry graph intact')
 after=code(good(lib,'own_plain',flags=1));check(after==before,'unrelated original kernel unchanged after every normalization')
 # Retained module remains valid after original parsed library is explicitly destroyed.
 retained=good(lib,'own_tree3');retainedBytes=code(retained);a.mine_air_library_destroy(lib);owned['libraries'].remove(lib);check(code(retained)==retainedBytes,'module outlives library')
 stats=v.mine_vk_device_get_stats(dev);check(stats.errors==0,'synchronization validation errors')
 report={'exit':0,'checks':checks,'gpu_vendor':info.vendor,'gpu_device':info.device,'gpu_name':info.name.decode(),'records':records,'stats':{n:getattr(stats,n) for n,_ in Stats._fields_},'library_immutable_and_modules_owned':True,'scope':'self-authored acyclic nested/shared-merge integer+float PHIs; no original app shader GPU execution'}
 (cfg.output_dir/'cfg-results.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
finally:
 for kind,function in [('groups',v.mine_vk_group_destroy),('pipelines',v.mine_vk_pipeline_destroy),('buffers',v.mine_vk_buffer_destroy),('modules',a.mine_air_module_destroy),('libraries',a.mine_air_library_destroy),('devices',v.mine_vk_device_destroy)]:
  for p in reversed(owned[kind]):function(p)
