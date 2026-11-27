#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- original-free CPU regression; no Vulkan library is loaded.
from pathlib import Path
import argparse,ctypes as C,json,subprocess,hashlib
p=argparse.ArgumentParser();p.add_argument('--air',type=Path,required=True);p.add_argument('--fixture',type=Path,required=True);p.add_argument('--output-dir',type=Path,required=True);a=p.parse_args();a.output_dir.mkdir(exist_ok=True)
P=C.c_void_p
class Options(C.Structure):_fields_=[('size',C.c_uint32),('flags',C.c_uint32),('local',C.c_uint32*3)]
class Metrics(C.Structure):_fields_=[(n,C.c_uint64)for n in ['parse_ns','lower_ns','emit_ns','validate_ns','peak_rss_kib']]+[('hit',C.c_uint32),('reserved',C.c_uint32)]
api=C.CDLL(str(a.air.resolve()));api.mine_air_parse_library.argtypes=[P,C.c_size_t,C.c_uint32,C.POINTER(P),P,C.c_size_t];api.mine_air_compile_kernel.argtypes=[P,C.c_char_p,P,C.POINTER(P),P,C.c_size_t];api.mine_air_library_destroy.argtypes=[P];api.mine_air_module_destroy.argtypes=[P];api.mine_air_module_words.argtypes=[P,C.POINTER(C.c_size_t)];api.mine_air_module_words.restype=P;api.mine_air_module_metrics.argtypes=[P];api.mine_air_module_metrics.restype=Metrics
source=a.fixture.read_bytes();checks=0;records=[];diagnostic=C.create_string_buffer(8192)
def check(value,message):
 global checks
 assert value,message
 checks+=1
def compile(data,flags=2,local=(8,1,1)):
 lib=P();status=api.mine_air_parse_library(data,len(data),1,C.byref(lib),diagnostic,len(diagnostic));check(status==0,diagnostic.value)
 try:
  options=Options(C.sizeof(Options),flags,(C.c_uint32*3)(*local));m=P();status=api.mine_air_compile_kernel(lib,b'own_loop',C.byref(options),C.byref(m),diagnostic,len(diagnostic));text=diagnostic.value.decode();words=b''
  if m.value:
   n=C.c_size_t();ptr=api.mine_air_module_words(m,C.byref(n));words=C.string_at(ptr,n.value);api.mine_air_module_destroy(m)
  return status,words,text
 finally:api.mine_air_library_destroy(lib)
variants=[]
for flags,local in [(0,(8,1,1)),(2,(8,1,1)),(2,(4,2,1))]:
 status,words,text=compile(source,flags,local);check(status==0,text);out=a.output_dir/('loop-'+str(flags)+'-'+''.join(map(str,local))+'.spv');out.write_bytes(words);r=subprocess.run(['spirv-val','--target-env','vulkan1.1',str(out)],capture_output=True,text=True);check(r.returncode==0,r.stderr)
 dis=subprocess.check_output(['spirv-dis','--no-color',str(out)],text=True);check(dis.count('OpLoopMerge')==1,'one natural loop');check('OpPhi' in dis and 'OpConvertSToF' in dis and 'NMax' in dis,'real reduction/conversion/numeric maximum instructions');check('OpCompositeConstruct %v4bool' in dis,'scalar predicate broadcast for SPIRV1.3');check('NoContraction' in dis,'strict reduction addition preserved')
 variants.append({'flags':flags,'local':local,'sha256':hashlib.sha256(words).hexdigest(),'validation_exit':r.returncode})
check(len({x['sha256']for x in variants})==3,'guard/local variants remain distinct')
# A separate latch must still branch back to a real loop, including the
# predecessor names on the carried and outgoing Phi nodes.
multi=source.replace(b'%more = icmp slt i32 %next, %count\n  br i1 %more, label %loop, label %result',b'%more = icmp slt i32 %next, %count\n  br label %other\nother:\n  br i1 %more, label %loop, label %result').replace(b'[ %next, %loop ]',b'[ %next, %other ]').replace(b'[ %sum, %loop ]',b'[ %sum, %other ]')
status,words,text=compile(multi);check(status==0,text)
out=a.output_dir/'multi-block-loop.spv';out.write_bytes(words)
validation=subprocess.run(['spirv-val','--target-env','vulkan1.1',str(out)],capture_output=True,text=True)
check(validation.returncode==0,validation.stderr)
dis=subprocess.check_output(['spirv-dis','--no-color',str(out)],text=True)
check(dis.count('OpLoopMerge')==1 and 'OpPhi' in dis,'multi-block loop carries the reduction across its latch')
bad=source.replace(b'@air.fast_fmax.v4f32',b'@air.unknown_max.v4f32');status,words,text=compile(bad);check(status==2 and not words and 'unsupported instruction' in text,text);records.append({'case':'unknown intrinsic stays unsupported','status':status,'diagnostic':text})
counts=[-5,0,1,2,3,7,12,31,4,8,16,5];oracle=[sum(range(max(0,n)))for n in counts]
check(oracle==[0,0,0,1,3,21,66,465,6,28,120,10],'independent reduction reference includes skipped, singleton and repeated iterations')
report={'exit':0,'checks':checks,'variants':variants,'negative_cases':records,'oracle':{'counts':counts,'expected_float32_values':oracle},'scope':'CPU compiler and independent expected values only; actual SPIRV execution/fence/outputs remain for Root GPU verification'}
(a.output_dir/'loop-results.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
