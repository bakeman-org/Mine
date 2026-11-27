#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- authored graphics resource/default/half regression.
import argparse,ctypes as C,hashlib,json,subprocess
from pathlib import Path
p=argparse.ArgumentParser();p.add_argument('--air',type=Path,required=True);p.add_argument('--fixture',type=Path,required=True);p.add_argument('--vertex-resources',type=Path);p.add_argument('--sample-size',type=Path);p.add_argument('--output-dir',type=Path,required=True);a=p.parse_args()
P=C.c_void_p;U=C.c_uint32;Z=C.c_size_t;S=C.c_char_p
class Input(C.Structure):_fields_=[('bytes',P),('size',Z),('entry',S),('identity',P)]
class Resource(C.Structure):_fields_=[(k,U)for k in ('kind','slot','member','type','byte_offset','byte_size','descriptor_set','reserved')]
class Stage(C.Structure):_fields_=[('words',C.POINTER(U)),('word_count',Z),('resources',C.POINTER(Resource)),('resource_count',Z),('entry',S)]
class Constant(C.Structure):
 _fields_=[('struct_size',U),('abi_version',U),('data_type',U),('index',U),('flags',U),('byte_count',U),('reserved',U*2),('name',C.c_char*256),('value',C.c_uint8*64)]
api=C.CDLL(str(a.air.resolve()));api.mine_air_render_compile_pair.argtypes=[C.POINTER(Input),C.POINTER(Input),C.POINTER(P),S,Z];api.mine_air_render_pair_stage.argtypes=[P,U,C.POINTER(Stage)];api.mine_air_render_pair_destroy.argtypes=[P]
api.mine_air_render_specialize.argtypes=[C.POINTER(Input),C.POINTER(Constant),Z,C.POINTER(P),S,Z];api.mine_air_render_specialization_input.argtypes=[P,C.POINTER(Input)];api.mine_air_render_specialization_destroy.argtypes=[P]
source=a.fixture.read_bytes();checks=0;variants=[]
def check(value,message):
 global checks
 assert value,message
 checks+=1
def compile(source, fragment_source=None, fragment_identity=None, entries=(b'fixture_vertex', b'fixture_fragment')):
 if fragment_source is None:
  fragment_source=source
 vertex_bytes=C.create_string_buffer(source)
 fragment_bytes=C.create_string_buffer(fragment_source)
 v=Input(C.cast(vertex_bytes,P),len(source),entries[0],None)
 f=Input(C.cast(fragment_bytes,P),len(fragment_source),entries[1],fragment_identity)
 pair=P()
 d=C.create_string_buffer(4096)
 status=api.mine_air_render_compile_pair(C.byref(v),C.byref(f),C.byref(pair),d,len(d))
 return status,pair,d.value.decode()
status,pair,diagnostic=compile(source);check(status==0,diagnostic)
try:
 stages=[]
 for stage in (0,4):
  out=Stage();check(api.mine_air_render_pair_stage(pair,stage,C.byref(out))==0,'stage reflection');words=C.string_at(out.words,out.word_count*4);validation=subprocess.run(['spirv-val','--target-env','vulkan1.1','-'],input=words,capture_output=True);check(validation.returncode==0,validation.stderr.decode());dis=subprocess.check_output(['spirv-dis','--no-color','-'],input=words).decode();resources=[{k:getattr(out.resources[i],k)for k,_ in Resource._fields_}for i in range(out.resource_count)];stages.append({'stage':stage,'resources':resources,'spirv_sha256':hashlib.sha256(words).hexdigest()})
  if stage==0:
   check(any(r['kind']==6 and r['slot']==0 and r['descriptor_set']==0 for r in resources),'vertex record storage binding')
   check(any(r['kind']==3 and r['slot']==1 and r['byte_size']==8 and r['descriptor_set']==0 for r in resources),'uint2 constant has its distinct binding and size')
   check('OpTypeVector %uint 2' in dis and 'OpConvertUToF' in dis,'native uint2 and unsigned conversion')
  else:
   check(not any(r['kind']==3 for r in resources),'absent optional constant buffer is not required')
   check(any(r['kind']==7 and r['slot']==0 for r in resources),'sampled half texture reflected')
   check('OpTypeFloat 16' in dis and 'OpCapability Float16' in dis and 'mine.sample_to_half_rte' in dis and 'OpFConvert' in dis,'actual binary16 sample boundary and widening')
   check('OpBranchConditional' not in dis,'default presence branch is folded before resource reflection')
   fragment_words=C.cast(out.words,P).value
 status,compatible,diagnostic=compile(source+b'\n; distinct vertex payload\n',source)
 check(status==0,diagnostic)
 try:
  shared=Stage()
  check(api.mine_air_render_pair_stage(compatible,4,C.byref(shared))==0,'compatible fragment stage')
  check(C.cast(shared.words,P).value==fragment_words,'compatible vertex interfaces share fragment SPIR-V')
 finally:api.mine_air_render_pair_destroy(compatible)
 incompatible=source.replace(b'!"generated(own_uv)"',b'!"generated(other_uv)"',1)
 status,unmatched,diagnostic=compile(incompatible,source)
 check(status==2 and not unmatched.value and 'varying semantics or types differ' in diagnostic,
       'different vertex interfaces must link their varyings: '+diagnostic)
 # The input metadata can repeat a HASH tag even when the AIR payload changed.
 tag=(C.c_uint8*32)(*range(32))
 status,tagged,diagnostic=compile(source,source,C.cast(tag,P))
 check(status==0,diagnostic)
 api.mine_air_render_pair_destroy(tagged)
 wrong_fragment=source.replace(b'!"generated(own_uv)"',b'!"generated(other_uv)"')
 status,unmatched,diagnostic=compile(source,wrong_fragment,C.cast(tag,P))
 check(status==2 and not unmatched.value and 'varying semantics or types differ' in diagnostic,
       'same metallib HASH must not reuse different fragment code: '+diagnostic)
finally:api.mine_air_render_pair_destroy(pair)

if a.vertex_resources:
 status, pair, diagnostic = compile(a.vertex_resources.read_bytes(),
                                    entries=(b'vertex_resources', b'fragment_resources'))
 check(status == 0, diagnostic)
 try:
  for stage, descriptor_set, sample_opcode in (
      (0, 0, 'OpImageSampleExplicitLod'), (4, 1, 'OpImageSampleImplicitLod'),
  ):
   out = Stage()
   check(api.mine_air_render_pair_stage(pair, stage, C.byref(out)) == 0, 'stage resource reflection')
   resources = {(r.kind, r.slot, r.descriptor_set, r.byte_size)
                for r in out.resources[:out.resource_count] if r.kind in (6, 7, 8)}
   expected = {(7, 3, descriptor_set, 0), (8, 4, descriptor_set, 0)}
   if stage == 0:
    expected.update({(6, 1, 0, 8), (6, 2, 0, 8)})
   check(resources == expected, 'independent vertex storage and stage-specific sampled bindings')
   words = C.string_at(out.words, out.word_count*4)
   validation = subprocess.run(['spirv-val', '--target-env', 'vulkan1.1', '-'],
                               input=words, capture_output=True)
   check(validation.returncode == 0, validation.stderr.decode())
   disassembly = subprocess.check_output(['spirv-dis', '--no-color', '-'], input=words).decode()
   check(sample_opcode in disassembly, 'sampling emitted for the correct shader stage')
 finally:
  api.mine_air_render_pair_destroy(pair)

if a.sample_size:
 status, pair, diagnostic = compile(a.sample_size.read_bytes(), entries=(b'size_vertex', b'size_fragment'))
 check(status == 0, diagnostic)
 try:
  out = Stage()
  check(api.mine_air_render_pair_stage(pair, 4, C.byref(out)) == 0, 'texture query stage')
  words = C.string_at(out.words, out.word_count*4)
  validation = subprocess.run(['spirv-val', '--target-env', 'vulkan1.1', '-'], input=words, capture_output=True)
  check(validation.returncode == 0, validation.stderr.decode())
  dis = subprocess.check_output(['spirv-dis', '--no-color', '-'], input=words).decode()
  check(dis.count('OpImageQuerySizeLod') == 2 and 'OpImageSampleImplicitLod' in dis,
        'floating-point color/status sampling and two mip extent queries')
 finally:
  api.mine_air_render_pair_destroy(pair)

 # Two short-circuit tests share destinations that neither right-hand
 # condition dominates. All arms feed one result at the final join.
 branching = a.sample_size.read_bytes().replace(b'  %level = select i1 %left, i32 2, i32 1', b"""  br i1 %left, label %first, label %test1
first:
  br label %join
test1:
  %y = extractelement <2 x float> %uv, i32 1
  %low = fcmp olt float %y, 0.25
  br i1 %low, label %second, label %test2
test2:
  %near = fcmp olt float %x, 0.625
  br i1 %near, label %second, label %test3
second:
  br label %join
test3:
  %high = fcmp ogt float %y, 0.75
  br i1 %high, label %third, label %test4
test4:
  %edge = fcmp ogt float %x, 0.875
  br i1 %edge, label %third, label %join
third:
  br label %join
join:
  %level = phi i32 [2, %first], [1, %second], [0, %third], [2, %test4]""")
 status, pair, diagnostic = compile(branching, entries=(b'size_vertex', b'size_fragment'))
 check(status == 0, diagnostic)
 api.mine_air_render_pair_destroy(pair)

 # This shader intentionally imports a normal helper from another AIR revision.
 # A declaration with no call must not pull in the corresponding definition.
 fixture = a.sample_size.read_bytes()
 consumer = fixture.replace(b'declare i32 @air.get_width', b'declare float @scale(float)\ndeclare float @unused(float)\ndeclare i32 @air.get_width')
 consumer = consumer.replace(b'fmul float %wf, 0.0625', b'call float @scale(float %wf)')
 target = b'\n'.join(line for line in fixture.splitlines() if line.startswith(b'target '))
 provider = target.replace(b'air64-', b'air64_v27-') + b"""
define float @scale(float %x) {
  %result = fmul float %x, 0.0625
  ret float %result
}
define float @unused(float %x) { ret float %x }
"""
 class LinkInput(C.Structure):
  _fields_=[('bytes',P),('size',Z)]
 api.mine_air_render_link.argtypes = [C.POINTER(Input), C.POINTER(LinkInput), Z, C.POINTER(P), S, Z]
 cs = C.create_string_buffer(consumer)
 in_stage = Input(C.cast(cs,P),len(consumer),b'size_fragment',None)
 diagnostic = C.create_string_buffer(1024)
 for candidate, ok in ((provider,True), (provider.replace(b'@scale(float %x)',b'@scale(i32 %n)').replace(
     b'%result = fmul float %x', b'%x = sitofp i32 %n to float\n  %result = fmul float %x'), False)):
  ps = C.create_string_buffer(candidate)
  lib = LinkInput(C.cast(ps,P),len(candidate))
  out = P()
  status = api.mine_air_render_link(C.byref(in_stage),C.byref(lib),1,C.byref(out),diagnostic,len(diagnostic))
  if not ok:
   check(status != 0 and not out and b'signature mismatch' in diagnostic.value, 'invalid linked signature')
   continue
  check(status == 0, diagnostic.value.decode())
  try:
   view = Input()
   check(api.mine_air_render_specialization_input(out,C.byref(view)) == 0, 'linked stage view')
   data = C.string_at(view.bytes, view.size)
   ir = subprocess.check_output(['llvm-dis','-o','-','-'],input=data)
   check(b'define internal float @scale(' in ir and b'@unused(' not in ir, 'only referenced helper is linked')
   status, linked_pair, diagnostic_text = compile(fixture, data, entries=(b'size_vertex', b'size_fragment'))
   check(status == 0, diagnostic_text)
   api.mine_air_render_pair_destroy(linked_pair)
  finally:
   api.mine_air_render_specialization_destroy(out)

fragment_start = source.index(b'define <4 x float> @fixture_fragment')
fragment_end = source.index(b'!air.version', fragment_start)
fragment_half = b'''
declare half @air.tanh.f16(half)
declare half @air.fmin.f16(half, half)
declare <4 x half> @air.pow.v4f16(<4 x half>, <4 x half>)
declare float @air.convert.f.f32.u.i1(i1)
define <4 x half> @fixture_fragment(<2 x float> %uv, ptr addrspace(1) readonly %image,
                                  ptr addrspace(2) readonly %sampler, ptr addrspace(2) readonly %optional) {
  %x = extractelement <2 x float> %uv, i32 0
  %h = fptrunc float %x to half
  %t = call half @air.tanh.f16(half %h)
  %bounded = call half @air.fmin.f16(half %t, half 1.0)
  %positive = fcmp ogt half %bounded, 0.0
  %mask = call float @air.convert.f.f32.u.i1(i1 %positive)
  %f = fpext half %bounded to float
  %product = fmul float %f, %mask
  %channel = fptrunc float %product to half
  %color = insertelement <4 x half> zeroinitializer, half %channel, i32 0
  %powered = call <4 x half> @air.pow.v4f16(<4 x half> %color, <4 x half> splat (half 2.0))
  ret <4 x half> %powered
}
'''
half_source = source[:fragment_start] + fragment_half + source[fragment_end:]
half_source = half_source.replace(
    b'!14 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}',
    b'!14 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"half4"}',
)
status, half_pair, diagnostic = compile(source, half_source)
check(status == 0, diagnostic)
try:
 stage = Stage()
 check(api.mine_air_render_pair_stage(half_pair, 4, C.byref(stage)) == 0, 'half render target stage')
 words = C.string_at(stage.words, stage.word_count * 4)
 validation = subprocess.run(['spirv-val', '--target-env', 'vulkan1.1', '-'],
                             input=words, capture_output=True)
 check(validation.returncode == 0, validation.stderr.decode())
 disassembly = subprocess.check_output(['spirv-dis', '--no-color', '-'], input=words).decode()
 check(all(instruction in disassembly for instruction in (
     'Tanh ', 'NMin ', 'Pow ', 'OpSelect %float', 'OpFConvert %half', 'OpFConvert %float',
 )), 'half math and floating/boolean conversions were not emitted')
 check('OpTypePointer Output %v4float' in disassembly and
       'OpFConvert %v4float' in disassembly and
       'StorageInputOutput16' not in disassembly, 'half output did not widen at the attachment')
finally:
 api.mine_air_render_pair_destroy(half_pair)

for label,changed,wanted in [
 ('uint2 load alignment',source.replace(b'%extent, align 8',b'%extent, align 4'),'uniform load type or alignment'),
 ('observable poison constant',source.replace(b'i32 0, i32 1, i32 6, i32 7>',b'i32 4, i32 1, i32 6, i32 7>'),'observable AIR graphics poison constant lane'),
 ('unresolved presence',source.replace(b'section "air.static_init"',b'section "not_an_air_initializer"'),'initializer registration'),
 ('observable sample status',source.replace(b'ret <4 x float> %output',b'%status = extractvalue { <4 x half>, i8 } %sample, 1\n %status32 = zext i8 %status to i32\n %status_float = uitofp i32 %status32 to float\n %with_status = insertelement <4 x float> %output, float %status_float, i32 3\n ret <4 x float> %with_status'),'sparse sample status is unsupported'),
]:
 check(changed!=source,label+' mutation applied');status,pair,diagnostic=compile(changed);check(status==2 and not pair.value and wanted in diagnostic,label+': '+str(status)+' '+diagnostic);variants.append({'case':label,'status':status,'diagnostic':diagnostic})
def constant(value,index=0,name=None,data_type=53):
 result=Constant();result.struct_size=C.sizeof(Constant);result.abi_version=1;result.data_type=data_type;result.index=index;result.byte_count=1 if data_type==53 else 4;result.value[0]=value
 if name is not None:result.flags=1;result.name=name.encode()
 return result
def specialize(data,values):
 blob=C.create_string_buffer(data);input=Input(C.cast(blob,P),len(data),b'fixture_fragment',None);records=(Constant*len(values))(*values);out=P();diagnostic=C.create_string_buffer(4096);status=api.mine_air_render_specialize(C.byref(input),records,len(records),C.byref(out),diagnostic,len(diagnostic));return status,out,diagnostic.value.decode()

status, first, diagnostic = specialize(source, [constant(2, index=77, data_type=29), constant(1)])
check(status == 0, diagnostic)
try:
 status, repeated, diagnostic = specialize(
     source, [constant(0), constant(1), constant(2, index=77, data_type=29)],
 )
 check(status == 0, diagnostic)
 try:
  first_ir, repeated_ir = Input(), Input()
  check(api.mine_air_render_specialization_input(first, C.byref(first_ir)) == 0 and
        api.mine_air_render_specialization_input(repeated, C.byref(repeated_ir)) == 0,
        'read retained specializations')
  check(first_ir.bytes == repeated_ir.bytes and first_ir.size == repeated_ir.size,
        'equivalent effective constant records share specialized bitcode')
 finally:
  api.mine_air_render_specialization_destroy(repeated)
finally:
 api.mine_air_render_specialization_destroy(first)

specializations=[]
for label,values,present in [
 ('absent',[],False),('false by index',[constant(0)],False),('true by index',[constant(1)],True),
 ('true by name',[constant(1,name='optional_value')],True),
 ('index wins over name',[constant(0),constant(1,name='optional_value')],False),
 ('unrelated values ignored',[constant(1,index=77,data_type=29),constant(1,name='unrelated')],False),
]:
 status,specialization,diagnostic=specialize(source,values);check(status==0,label+': '+diagnostic)
 try:
  resolved=Input();check(api.mine_air_render_specialization_input(specialization,C.byref(resolved))==0,'specialized input')
  bitcode=C.string_at(resolved.bytes,resolved.size);identity=hashlib.sha256(bitcode).hexdigest()
  blob=C.create_string_buffer(source);vertex=Input(C.cast(blob,P),len(source),b'fixture_vertex',None);pair=P();d=C.create_string_buffer(4096);status=api.mine_air_render_compile_pair(C.byref(vertex),C.byref(resolved),C.byref(pair),d,len(d));check(status==0,label+': '+d.value.decode())
  try:
   stage=Stage();check(api.mine_air_render_pair_stage(pair,4,C.byref(stage))==0,'specialized reflection');resources=[stage.resources[i]for i in range(stage.resource_count)];check(any(r.kind==3 and r.slot==3 and r.byte_size==16 for r in resources)==present,label+' conditional descriptor')
   words=C.string_at(stage.words,stage.word_count*4);validation=subprocess.run(['spirv-val','--target-env','vulkan1.1','-'],input=words,capture_output=True);check(validation.returncode==0,validation.stderr.decode());specializations.append({'case':label,'bitcode_sha256':identity,'spirv_sha256':hashlib.sha256(words).hexdigest(),'optional_buffer':present})
  finally:api.mine_air_render_pair_destroy(pair)
 finally:api.mine_air_render_specialization_destroy(specialization)
identities={case['case']:case['bitcode_sha256']for case in specializations};check(identities['true by index']==identities['true by name'],'equivalent values share bitcode identity');check(identities['true by index']!=identities['false by index'],'true/false cannot share the render cache key')
bad_version=constant(1);bad_version.abi_version=2
bad_size=constant(1);bad_size.byte_count=2
required=source.replace(b'%condition = and i1 %has_value, %enabled',b'%condition = or i1 false, %enabled')
for label,data,values,wanted in [
 ('matching type mismatch',source,[constant(1,data_type=29)],'type or size does not match'),
 ('record version',source,[bad_version],'invalid typed AIR'),
 ('record size',source,[bad_size],'invalid typed AIR'),
 ('missing required value',required,[],'required AIR function constant has no value'),
]:
 status,specialization,diagnostic=specialize(data,values);check(status==1 and not specialization.value and wanted in diagnostic,label+': '+str(status)+' '+diagnostic);variants.append({'case':label,'status':status,'diagnostic':diagnostic})
a.output_dir.mkdir(parents=True,exist_ok=True);report={'checks':checks,'fixture_sha256':hashlib.sha256(source).hexdigest(),'stages':stages,'specializations':specializations,'negative_cases':variants};(a.output_dir/'air-graphics-compiler-results.json').write_text(json.dumps(report,indent=2)+'\n');print('AIR graphics checks',checks,'pass')
