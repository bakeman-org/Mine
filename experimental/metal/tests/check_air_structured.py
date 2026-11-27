#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- authored graphics structured-uniform regression.
import argparse,ctypes as C,hashlib,json,subprocess
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--air',type=Path,required=True);p.add_argument('--fixture',type=Path,required=True);p.add_argument('--packed-fixture',type=Path);p.add_argument('--device-fixture',type=Path);p.add_argument('--write-fixture',type=Path);p.add_argument('--output-dir',type=Path,required=True);a=p.parse_args()
P=C.c_void_p;U=C.c_uint32;Z=C.c_size_t;S=C.c_char_p
class Input(C.Structure):_fields_=[('bytes',P),('size',Z),('entry',S),('identity',P)]
class Resource(C.Structure):_fields_=[(k,U)for k in ('kind','slot','member','type','byte_offset','byte_size','descriptor_set','reserved')]
class Stage(C.Structure):_fields_=[('words',C.POINTER(U)),('word_count',Z),('resources',C.POINTER(Resource)),('resource_count',Z),('entry',S)]
api=C.CDLL(str(a.air.resolve()));api.mine_air_render_compile_pair.argtypes=[C.POINTER(Input),C.POINTER(Input),C.POINTER(P),S,Z];api.mine_air_render_pair_stage.argtypes=[P,U,C.POINTER(Stage)];api.mine_air_render_pair_destroy.argtypes=[P]
source=a.fixture.read_bytes();checks=0;variants=[]
def check(value,message):
 global checks
 assert value,message
 checks+=1
def compile_pair(text, entries=(b'fixture_vertex', b'fixture_fragment')):
 blob=C.create_string_buffer(text);v=Input(C.cast(blob,P),len(text),entries[0],None);f=Input(C.cast(blob,P),len(text),entries[1],None);pair=P();d=C.create_string_buffer(4096);status=api.mine_air_render_compile_pair(C.byref(v),C.byref(f),C.byref(pair),d,len(d));return status,pair,d.value.decode()
status,pair,diagnostic=compile_pair(source);check(status==0,diagnostic)
try:
 stages=[]
 for stage_index in (0,4):
  out=Stage();check(api.mine_air_render_pair_stage(pair,stage_index,C.byref(out))==0,'stage reflection')
  words=C.string_at(out.words,out.word_count*4)
  validation=subprocess.run(['spirv-val','--target-env','vulkan1.1','-'],input=words,capture_output=True)
  check(validation.returncode==0,validation.stderr.decode())
  dis=subprocess.check_output(['spirv-dis','--no-color','-'],input=words).decode()
  resources=[{k:getattr(out.resources[i],k)for k,_ in Resource._fields_}for i in range(out.resource_count)]
  stages.append({'stage':stage_index,'resources':resources,'spirv_sha256':hashlib.sha256(words).hexdigest()})
  if stage_index==0:
   check(any(r['kind']==6 and r['slot']==0 and r['byte_size']==16 for r in resources),'pulled vertex record binding')
   check(any(r['kind']==3 and r['slot']==1 and r['byte_size']==8 for r in resources),'uint2 constant buffer binding')
  else:
   check(any(r['kind']==3 and r['slot']==3 and r['byte_size']==112 and r['descriptor_set']==1 for r in resources),'structured uniform reflected with its natural size')
   check('OpBitFieldUExtract' in dis and 'OpCapability Int8' not in dis,'byte flag is extracted from a uniform word')
   check('OpFRem' in dis,'fmod keeps the dividend sign')
   check('OpConvertFToS' in dis,'float to signed integer conversion')
   check(dis.count('OpAccessChain')>=6,'structured field access chains')
finally:api.mine_air_render_pair_destroy(pair)
# Structured records also resolve when Metal omits air.buffer_size entirely.
no_size=source.replace(b'!"air.buffer_size", i32 112, ',b'')
check(no_size!=source,'sizeless mutation applied')
status,pair,diagnostic=compile_pair(no_size)
try:
 check(status==0,diagnostic)
 stage=Stage();check(api.mine_air_render_pair_stage(pair,4,C.byref(stage))==0,'sizeless reflection')
 check(any(r['kind']==3 and r['slot']==3 and r['byte_size']==112 for r in [{k:getattr(stage.resources[i],k)for k,_ in Resource._fields_}for i in range(stage.resource_count)]),'sizeless structured uniform keeps its declared size')
finally:
 if pair.value:api.mine_air_render_pair_destroy(pair)
for label,changed,wanted in [
 ('constant buffer write without readonly',source.replace(b'addrspace(2) readonly %extent', b'addrspace(2) %extent')
     .replace(b'addrspace(2) %extent) {', b'addrspace(2) %extent) {\n store i32 0, ptr addrspace(2) %extent, align 4'),
     'store requires a matching local allocation'),
 ('declared size mismatch',source.replace(b'!"air.arg_type_size", i32 112',b'!"air.arg_type_size", i32 128').replace(b'!"air.buffer_size", i32 112',b'!"air.buffer_size", i32 128'),'differs from its declared record'),
 ('buffer arithmetic',source.replace(b'i64 0, i32 0\n %v0',b'i64 1, i32 0\n %v0'),'structured uniform pointer arithmetic'),
 ('unsupported load type',source.replace(b'%v0 = load float, ptr addrspace(2) %p0, align 16',
     b'%wide = load double, ptr addrspace(2) %p0, align 16\n %v0 = fptrunc double %wide to float'),
     'requires float, half or i32'),
 ('whole record load',source.replace(b'%p3 = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 3\n %v3 = load <4 x float>, ptr addrspace(2) %p3, align 16',b'%v3 = load %Params, ptr addrspace(2) %params, align 16\n %v3x = extractvalue %Params %v3, 3\n %v3y = fadd <4 x float> %v3x, zeroinitializer').replace(b'%sum = fadd <4 x float> %absed, %v3',b'%sum = fadd <4 x float> %absed, %v3y'),'load disagrees with its field type'),
]:
 check(changed!=source,label+' mutation applied')
 status,pair,diagnostic=compile_pair(changed)
 if pair.value:api.mine_air_render_pair_destroy(pair)
 check(status==2 and not pair.value and wanted in diagnostic,label+': '+str(status)+' '+diagnostic)
 variants.append({'case':label,'status':status,'diagnostic':diagnostic})
if a.packed_fixture:
 status, pair, diagnostic = compile_pair(a.packed_fixture.read_bytes(), (b'packed_vertex', b'packed_fragment'))
 check(status == 0, diagnostic)
 try:
  for stage_index, expected_builtin in ((0, 'PointSize'), (4, 'PointCoord')):
   stage = Stage()
   check(api.mine_air_render_pair_stage(pair, stage_index, C.byref(stage)) == 0, 'packed stage reflection')
   words = C.string_at(stage.words, stage.word_count * 4)
   validation = subprocess.run(['spirv-val', '--target-env', 'vulkan1.1', '-'],
                               input=words, capture_output=True)
   check(validation.returncode == 0, validation.stderr.decode())
   disassembly = subprocess.check_output(['spirv-dis', '--no-color', '-'], input=words).decode()
   check('BuiltIn ' + expected_builtin in disassembly, 'point rasterization builtin')
   if stage_index == 4:
    check(any(r.kind == 3 and r.slot == 2 and r.byte_size == 11 and r.reserved == 1
              for r in stage.resources[:stage.resource_count]), 'only the backend rounds the last word')
    check(all(op in disassembly for op in ('OpSwitch', 'OpPhi', 'OpBitFieldSExtract', 'OpBitwiseOr'))
          and 'OpFunctionCall' not in disassembly
          and 'OpCapability Int16' not in disassembly, 'packed and signed loads within a structured, inlined switch')
 finally:
  api.mine_air_render_pair_destroy(pair)
if a.device_fixture:
 fixture=a.device_fixture.read_bytes()
 entries=(b'device_buffer_vertex',b'device_buffer_fragment')
 status,pair,diagnostic=compile_pair(fixture,entries)
 check(status==0,diagnostic)
 try:
  for stage_index, descriptor_set, byte_size in ((0,0,4),(4,1,5)):
   stage=Stage()
   check(api.mine_air_render_pair_stage(pair,stage_index,C.byref(stage))==0,'device buffer stage')
   check(any(r.kind==11 and r.slot==0 and r.descriptor_set==descriptor_set and r.byte_size==byte_size
             for r in stage.resources[:stage.resource_count]),'device buffer minimum range and stage')
   words=C.string_at(stage.words,stage.word_count*4)
   validation=subprocess.run(['spirv-val','--target-env','vulkan1.1','-'],input=words,capture_output=True)
   check(validation.returncode==0,validation.stderr.decode())
   dis=subprocess.check_output(['spirv-dis','--no-color','-'],input=words).decode()
   check(all(op in dis for op in ('ArrayStride 4','NonWritable','PushConstant','OpTypeRuntimeArray')),
         'device buffer uses an offsettable read-only word array')
   if stage_index==4:
    check('OpBitcast %v2half' in dis and 'OpCapability StorageBuffer16BitAccess' not in dis,
          'packed binary16 storage is decoded from words')
 finally:
  api.mine_air_render_pair_destroy(pair)
 write_mark=fixture.replace(b'!"air.read", !"air.address_space", i32 1',
                            b'!"air.write", !"air.address_space", i32 1',1)
 status,pair,diagnostic=compile_pair(write_mark,entries)
 if pair.value:api.mine_air_render_pair_destroy(pair)
 check(status==2 and not pair.value and 'reads a write-only' in diagnostic,'read through a write-only device binding is rejected')
if a.write_fixture:
 fixture=a.write_fixture.read_bytes()
 entries=(b'storage_write_vertex',b'storage_write_fragment')
 status,pair,diagnostic=compile_pair(fixture,entries)
 check(status==0,diagnostic)
 try:
  for stage_index, slots in ((0,{0}),(4,{0,1})):
   stage=Stage()
   check(api.mine_air_render_pair_stage(pair,stage_index,C.byref(stage))==0,'writable device stage')
   check({r.slot for r in stage.resources[:stage.resource_count] if r.kind==11 and r.reserved&2}==slots,
         'device writes are reflected per stage and slot')
   words=C.string_at(stage.words,stage.word_count*4)
   validation=subprocess.run(['spirv-val','--target-env','vulkan1.1','-'],input=words,capture_output=True)
   check(validation.returncode==0,validation.stderr.decode())
   dis=subprocess.check_output(['spirv-dis','--no-color','-'],input=words).decode()
   expected=('OpStore','OpAtomicIAdd') if stage_index==0 else (
       'OpAtomicIAdd','OpAtomicCompareExchange','OpLoopMerge','BuiltIn HelperInvocation')
   check(all(op in dis for op in expected) and 'NonWritable' not in dis,'valid writable storage instructions')
 finally:
  api.mine_air_render_pair_destroy(pair)
 read_mark=fixture.replace(b'!"air.read_write", !"air.address_space", i32 1',
                           b'!"air.read", !"air.address_space", i32 1',1)
 status,pair,diagnostic=compile_pair(read_mark,entries)
 if pair.value:api.mine_air_render_pair_destroy(pair)
 check(status==2 and not pair.value and 'writes a read-only' in diagnostic,'store through a read-only device binding is rejected')
a.output_dir.mkdir(parents=True,exist_ok=True)
report={'checks':checks,'fixture_sha256':hashlib.sha256(source).hexdigest(),'stages':stages,'negative_cases':variants}
(a.output_dir/'air-graphics-structured-results.json').write_text(json.dumps(report,indent=2)+'\n')
print('AIR structured uniform checks',checks,'pass')
