#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- own AS2/strict-FP GPU oracle and typed rejects.
from pathlib import Path
import argparse
import ctypes as C
import json
import os
import struct
import subprocess

root=Path(__file__).resolve().parent
arg=argparse.ArgumentParser();arg.add_argument('--mode',choices=['baseline','candidate'],default='candidate')
arg.add_argument('--air',type=Path);arg.add_argument('--vk',type=Path);arg.add_argument('--fixture',type=Path,default=root/'fixtures/admission.ll');arg.add_argument('--output-dir',type=Path,default=root);config=arg.parse_args()
libs=root/'baseline' if config.mode=='baseline' else root
a=C.CDLL(str((config.air or libs/'libmine_air.so').resolve()));P=C.c_void_p;U=C.c_uint32;S=C.c_size_t
class Binding(C.Structure):_fields_=[('index',U),('buffer',P),('offset',C.c_uint64),('size',C.c_uint64)]
class Dispatch(C.Structure):_fields_=[('group',P),('groups',U*3)]
class Resource(C.Structure):_fields_=[(n,U) for n in ['argument','set','binding','kind','access','scalar','components','stride','format','reserved']]
class Stats(C.Structure):_fields_=[(n,C.c_uint64) for n in ['pipelines','hits','buffers','groups','submits','dispatches','waits','barriers']]+[('errors',U),('reserved',U)]
class DeviceInfo(C.Structure):_fields_=[('name',C.c_char*256)]+[(n,U) for n in ['vendor','device','api','driver']]
a.mine_air_parse_library.argtypes=[P,S,U,C.POINTER(P),P,S];a.mine_air_compile_kernel.argtypes=[P,C.c_char_p,P,C.POINTER(P),P,S];a.mine_air_library_destroy.argtypes=[P];a.mine_air_module_destroy.argtypes=[P]
a.mine_air_module_words.argtypes=[P,C.POINTER(S)];a.mine_air_module_words.restype=P
a.mine_air_module_resources.argtypes=[P,C.POINTER(S)];a.mine_air_module_resources.restype=C.POINTER(Resource)
source=config.fixture.read_bytes();checks=0;records=[]
sharedMerge=source.replace(b'work:\n',b'work:\n  %second = icmp ugt i32 %x, 3\n  br i1 %second, label %body, label %exit\nbody:\n')
def check(b,m):
 global checks
 assert b,m
 checks+=1
def parse(data):
 lib=P();d=C.create_string_buffer(4096);s=a.mine_air_parse_library(data,len(data),1,C.byref(lib),d,len(d));return s,lib,d.value.decode()
def compile(lib):
 m=P();d=C.create_string_buffer(4096);s=a.mine_air_compile_kernel(lib,b'own_constant_fp',None,C.byref(m),d,len(d));return s,m,d.value.decode()
def words(m):
 n=S();p=a.mine_air_module_words(m,C.byref(n));return C.string_at(p,n.value)
if config.mode=='baseline':
 for label,ir,parseExpected in [('AS2',source.replace(b' fast ',b' '),False),('fast AS1',source.replace(b'addrspace(2)',b'addrspace(1)'),True)]:
  s,lib,d=parse(ir)
  if parseExpected:
   check(s==0,d);s,m,d=compile(lib);check(s==2 and not m.value and 'fast-math' in d,d);a.mine_air_library_destroy(lib)
  else:check(s==2 and not lib.value and 'address-space1' in d,d)
  records.append({'case':label,'status':s,'diagnostic':d})
 s,lib,d=parse(sharedMerge.replace(b'addrspace(2)',b'addrspace(1)').replace(b' fast ',b' '));check(s==0,d)
 s,m,d=compile(lib);check(s==4 and not m.value and 'merge block for another header' in d,d);a.mine_air_library_destroy(lib)
 records.append({'case':'old shared merge generated invalid SPV and was validator-rejected','status':s,'diagnostic':d})
 report={'exit':0,'checks':checks,'mode':'baseline','real_old_rejections':records};(config.output_dir/'baseline-results.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2));raise SystemExit(0)

v=C.CDLL(str((config.vk or root/'libmine_vk.so').resolve()))
v.mine_vk_device_create.argtypes=[U,U,C.POINTER(P),P,S];v.mine_vk_device_destroy.argtypes=[P];v.mine_vk_device_get_stats.argtypes=[P];v.mine_vk_device_get_stats.restype=Stats
v.mine_vk_device_get_info.argtypes=[P];v.mine_vk_device_get_info.restype=DeviceInfo
v.mine_vk_buffer_create.argtypes=[P,C.c_uint64,C.POINTER(P),P,S];v.mine_vk_buffer_destroy.argtypes=[P];v.mine_vk_buffer_contents.argtypes=[P];v.mine_vk_buffer_contents.restype=P
v.mine_vk_pipeline_create.argtypes=[P,P,C.POINTER(P),P,S];v.mine_vk_pipeline_destroy.argtypes=[P]
v.mine_vk_group_create.argtypes=[P,P,S,C.POINTER(P),P,S];v.mine_vk_group_destroy.argtypes=[P];v.mine_vk_execute.argtypes=[P,P,S,P,P,S]
owned={'libraries':[],'modules':[],'buffers':[],'pipelines':[],'groups':[],'devices':[]}
def make(kind,function,*args):
 p=P();d=C.create_string_buffer(4096);s=function(*args,C.byref(p),d,len(d));check(s==0,d.value.decode());owned[kind].append(p);return p
def f32(x):return struct.unpack('<f',struct.pack('<f',x))[0]
def values(b):return struct.pack('<'+'f'*len(b),*b)
N,LIMIT=64,49
inputs=[f32((i-25)*.125) for i in range(N)];inputs[0]=struct.unpack('<f',struct.pack('<I',0x3f800001))[0]
scale=struct.unpack('<f',struct.pack('<I',0x3f7fffff))[0];offset=-1.0
expected=[f32(f32(x*scale)+offset) if i<LIMIT else -123.5 for i,x in enumerate(inputs)]
# A fused result is nonzero at index zero; the strict two-operation result is zero.
check(expected[0]==0 and f32(inputs[0]*scale+offset)!=0,'non-contraction cancellation oracle is discriminating')
try:
 vendor=int(os.environ.get('MINE_METAL_TEST_VENDOR','0'),0)
 device=make('devices',v.mine_vk_device_create,vendor,1);info=v.mine_vk_device_get_info(device);check((not vendor or info.vendor==vendor) and bool(info.name),'real required hardware GPU')
 buffers=[make('buffers',v.mine_vk_buffer_create,device,n) for n in [N*4,8,4,N*4]]
 mapped=[v.mine_vk_buffer_contents(b) for b in buffers]
 C.memmove(mapped[0],values(inputs),N*4);C.memmove(mapped[1],values([scale,offset]),8);C.memmove(mapped[2],struct.pack('<I',LIMIT),4)
 ds0=None;strictWords=None
 modes=['','nnan','ninf','nsz','arcp','contract','afn','reassoc','fast']
 for flag in modes:
  ir=source.replace(b' fast ',b' '+flag.encode()+b' ' if flag else b' ');s,lib,d=parse(ir);check(s==0,d);owned['libraries'].append(lib)
  s,module,d=compile(lib);check(s==0,d);owned['modules'].append(module);code=words(module)
  if strictWords is None:strictWords=code;(config.output_dir/'strict.spv').write_bytes(code)
  check(code==strictWords,'conservative SPV bytes change for '+flag)
  count=S();resources=a.mine_air_module_resources(module,C.byref(count));check(count.value==4,'resource count')
  for i in [1,2]:check((resources[i].set,resources[i].binding,resources[i].access,resources[i].stride)==(0,i,1,4),'AS2 preserves readonly scalar resource ABI')
  pipeline=make('pipelines',v.mine_vk_pipeline_create,device,module)
  binding=(Binding*4)(*(Binding(i,buffers[i],0,[N*4,8,4,N*4][i]) for i in range(4)))
  group=make('groups',v.mine_vk_group_create,pipeline,binding,4)
  C.memmove(mapped[3],values([-123.5]*N),N*4);dispatch=Dispatch(group,(U*3)(8,1,1));d=C.create_string_buffer(4096);s=v.mine_vk_execute(device,C.byref(dispatch),1,None,d,len(d));check(s==0,d.value.decode())
  actual=C.string_at(mapped[3],N*4);ref=values(expected)
  for i in range(N):check(actual[i*4:i*4+4]==ref[i*4:i*4+4],'GPU FP result/guard '+flag+' index '+str(i))
  check(C.string_at(mapped[0],N*4)==values(inputs) and C.string_at(mapped[1],8)==values([scale,offset]) and C.string_at(mapped[2],4)==struct.pack('<I',LIMIT),'all readonly inputs unchanged')
  records.append({'flags':flag or 'none','bitwise_values':N,'source_unchanged':True})
 stats=v.mine_vk_device_get_stats(device);check(stats.errors==0,'sync validation errors');check(stats.pipelines==1 and stats.hits==8,'strict FP flags share exact pipeline code')
 # No source write/cast, aggregate or unrelated address space is admitted.
 variants=[('AS2 writable metadata',source.replace(b'!"air.read", !"air.arg_type_name", !"float", !"air.arg_type_size"',b'!"air.write", !"air.arg_type_name", !"float", !"air.arg_type_size"',1),'air.read'),('AS2 store despite read metadata',source.replace(b'work:\n',b'work:\n  store float 1.0, ptr addrspace(2) %parameters, align 4\n'),'cannot be written'),('AS3 not constant',source.replace(b'addrspace(2)',b'addrspace(3)'),'readonly constant AS2'),('AS2 pointer escape',source.replace(b'work:\n',b'work:\n  %escape = addrspacecast ptr addrspace(2) %parameters to ptr addrspace(1)\n'),'unsupported buffer pointer use'),('AS2 struct',source.replace(b'define void @',b'%Own = type {float, float}\ndefine void @',1).replace(b'%offsetp = getelementptr float, ptr addrspace(2) %parameters, i32 1',b'%offsetp = getelementptr %Own, ptr addrspace(2) %parameters, i32 0, i32 1'),'unsupported scalar type')]
 negatives=[]
 for label,ir,fragment in variants:
  s,p,d=parse(ir);check(s==2 and not p.value and fragment in d,label+': '+d);negatives.append({'case':label,'status':s,'diagnostic':d})
 # LLVM undef may choose any value; preserve it with typed OpUndef. Poison
 # propagation remains unsupported rather than silently choosing zero.
 ir=source.replace(b'%product = fmul fast float %value, %scale',b'%product = fmul fast float undef, %scale')
 s,lib,d=parse(ir);check(s==0,d);owned['libraries'].append(lib);s,module,d=compile(lib);check(s==0,d);owned['modules'].append(module)
 for literal in [b'poison']:
  ir=source.replace(b'%product = fmul fast float %value, %scale',b'%product = fmul fast float '+literal+b', %scale')
  s,lib,d=parse(ir);check(s==0,d);owned['libraries'].append(lib);s,module,d=compile(lib);check(s==2 and not module.value and literal.decode() in d,d);negatives.append({'case':'unimplemented '+literal.decode()+' constant','status':s,'diagnostic':d})
 unsupported=source.replace(b'define void @',b'declare float @llvm.sqrt.f32(float)\ndefine void @',1).replace(b'%answer = fadd fast float %product, %offset',b'%answer = call fast float @llvm.sqrt.f32(float %product)')
 s,lib,d=parse(unsupported);check(s==0,d);owned['libraries'].append(lib);s,module,d=compile(lib);check(s==2 and not module.value and 'unsupported instruction' in d,d);negatives.append({'case':'unknown intrinsic stays unsupported despite fast flag','status':s,'diagnostic':d})
 dis=subprocess.run(['spirv-dis','--no-color',str(config.output_dir/'strict.spv')],capture_output=True,text=True,check=True).stdout
 check(dis.count('NoContraction')==2 and 'RelaxedPrecision' not in dis and 'FPFastMathMode' not in dis,'strict SPV decorations')
 report={'exit':0,'checks':checks,'gpu_vendor':info.vendor,'gpu_device':info.device,'gpu_name':info.name.decode(),'finite_inputs':True,'active_values':LIMIT,'guard_values':N-LIMIT,'flag_cases':records,'negative_cases':negatives,'NoContraction_operations':2,'fused_cancellation_distinguished':True,'stats':{n:getattr(stats,n) for n,_ in Stats._fields_},'scope':'self-authored AS2 scalar/strict FP fixture; no original shader GPU execution'}
 (config.output_dir/'admission-results.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
finally:
 for kind,function in [('groups',v.mine_vk_group_destroy),('pipelines',v.mine_vk_pipeline_destroy),('buffers',v.mine_vk_buffer_destroy),('modules',a.mine_air_module_destroy),('libraries',a.mine_air_library_destroy),('devices',v.mine_vk_device_destroy)]:
  for p in reversed(owned[kind]):function(p)
