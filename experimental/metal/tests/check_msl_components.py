#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- authored cases + independent straight-line SPIR-V oracle.
from pathlib import Path
import ctypes as C, json, struct, subprocess, sys, tempfile
class Options(C.Structure):_fields_=[('size',C.c_uint32),('stage',C.c_uint32),('flags',C.c_uint32),('reserved',C.c_uint32)]
def api(path):
 a=C.CDLL(str(path));a.mine_msl_parse_library.argtypes=[C.c_void_p,C.c_size_t,C.POINTER(C.c_void_p),C.c_void_p,C.c_size_t];a.mine_msl_parse_library.restype=C.c_int
 a.mine_msl_compile_stage.argtypes=[C.c_void_p,C.c_char_p,C.POINTER(Options),C.POINTER(C.c_void_p),C.c_void_p,C.c_size_t];a.mine_msl_compile_stage.restype=C.c_int
 a.mine_msl_module_words.argtypes=[C.c_void_p,C.POINTER(C.c_size_t)];a.mine_msl_module_words.restype=C.POINTER(C.c_uint32)
 a.mine_msl_library_destroy.argtypes=[C.c_void_p];a.mine_msl_module_destroy.argtypes=[C.c_void_p];return a
def compile_source(a,source,entry='authored',stage=4):
 data=source.encode();src=C.create_string_buffer(data);diag=C.create_string_buffer(2048);lib=C.c_void_p();rc=a.mine_msl_parse_library(src,len(data),C.byref(lib),diag,len(diag));phase='parse';words=[]
 if rc==0:
  module=C.c_void_p();o=Options(C.sizeof(Options),stage,0,0);rc=a.mine_msl_compile_stage(lib,entry.encode(),C.byref(o),C.byref(module),diag,len(diag));phase='lower'
  if rc==0:
   n=C.c_size_t();p=a.mine_msl_module_words(module,C.byref(n));words=list(p[:n.value])
  a.mine_msl_module_destroy(module)
 a.mine_msl_library_destroy(lib);return rc,diag.value.decode(),words,phase
def f32(v):return struct.unpack('<f',struct.pack('<f',v))[0]
def componentwise(a,b,fn):
 if isinstance(a,list):return [componentwise(x,y,fn)for x,y in zip(a,b)]
 return f32(fn(a,b))
def evaluate(words,inputs=None,buffers=None):
 """Tests use only emitted SPIR-V semantics, not the MSL AST or variable names.
 Unknown opcodes fail; this is deliberately not a general SPIR-V interpreter."""
 inputs=inputs or {};buffers=buffers or {};types={};values={};memory={};ptrs={};decor={};output=[];instructions=[];i=5
 while i<len(words):
  count=words[i]>>16;op=words[i]&65535;assert count and i+count<=len(words);instructions.append((op,words[i+1:i+count]));i+=count
 for op,a in instructions:
  if op==71:decor.setdefault(a[0],{})[a[1]]=a[2:]
 for op,a in instructions:
  if op in [19,21,22,23,24,30,32,33]:types[a[0]]=(op,a[1:]);continue
  if op==43:
   values[a[1]]=struct.unpack('<f',struct.pack('<I',a[2]))[0]if types[a[0]][0]==22 else a[2];continue
  if op==46:
   opT,p=types[a[0]];values[a[1]]=0.0 if opT==22 else [0.0]*p[1];continue
  if op==59:
   ident,storage=a[1],a[2];ptrs[ident]=(ident,[]);d=decor.get(ident,{})
   if storage==1:memory[ident]=inputs[d[30][0]]
   elif storage==2:memory[ident]=buffers[(d[34][0],d[33][0])]
   elif storage==3:memory[ident]=None;output.append(ident)
   else:raise AssertionError('unexpected storage')
   continue
  if op==65:root,path=ptrs[a[2]];ptrs[a[1]]=(root,path+[int(values[x])for x in a[3:]]);continue
  if op==61:
   root,path=ptrs[a[2]];value=memory[root]
   for n in path:value=value[n]
   values[a[1]]=value;continue
  if op==62:root,path=ptrs[a[0]];assert not path;memory[root]=values[a[1]];continue
  if op==79:
   vector=values[a[2]]+values[a[3]];values[a[1]]=[vector[x]for x in a[4:]];continue
  if op==80:values[a[1]]=[values[x]for x in a[2:]];continue
  if op==81:
   v=values[a[2]]
   for n in a[3:]:v=v[n]
   values[a[1]]=v;continue
  if op==82:
   assert len(a)==5;v=list(values[a[3]]);v[a[4]]=values[a[2]];values[a[1]]=v;continue
  if op==127:
   v=values[a[2]];values[a[1]]=[-x for x in v]if isinstance(v,list)else -v;continue
  if op in [129,131,133]:
   fn={129:lambda x,y:x+y,131:lambda x,y:x-y,133:lambda x,y:x*y}[op];values[a[1]]=componentwise(values[a[2]],values[a[3]],fn);continue
  if op==142:values[a[1]]=[f32(x*values[a[3]])for x in values[a[2]]];continue
  if op==145:
   matrix,vector=values[a[2]],values[a[3]];result=[]
   for row in range(4):
    products=[f32(matrix[col][row]*vector[col])for col in range(4)];value=products[0]
    for product in products[1:]:value=f32(value+product)
    result.append(value)
   values[a[1]]=result;continue
  if op in [17,14,15,16,54,56,71,72,248,253]:continue
  raise AssertionError('unexpected SPIR-V opcode '+str(op))
 result={}
 for ident in output:
  decoration=decor[ident]
  key={0:'position',1:'point_size'}[decoration[11][0]] if 11 in decoration else decoration[30][0]
  result[key]=memory[ident]
 return result
fragment_prefix='struct Output {float4 pixel [[color(0)]];}; fragment Output authored(){Output out={};'
def frag(body):return fragment_prefix+body+'return out;}'
positive=[
 ('constructor-read',frag('out.pixel=float4(1,2,3,4).wzyx;'),[4,3,2,1]),
 ('read-repeat',frag('float4 v=float4(1,2,3,4);out.pixel=v.xxxy;'),[1,1,1,2]),
 ('local-same-source-swap',frag('float4 v=float4(1,2,3,4);v.xy=v.yx;out.pixel=v;'),[2,1,3,4]),
 ('rgba-same-source-swap',frag('float4 v=float4(1,2,3,4);v.rgba=v.bgra;out.pixel=v;'),[3,2,1,4]),
 ('partial-preserve',frag('float4 v=float4(1,2,3,4);v.yzw=v.xyz;out.pixel=v;'),[1,1,2,3]),
 ('scalar-lane-write',frag('float4 v=float4(1,2,3,4);v.z=9;out.pixel=v;'),[1,2,9,4]),
 ('struct-alias',frag('out.pixel=float4(1,2,3,4);out.pixel.xy=out.pixel.yx;'),[2,1,3,4]),
 ('struct-rgba-partial',frag('out.pixel=float4(1,2,3,4);out.pixel.gb=float2(8,7);'),[1,8,7,4]),
 ('two-vector-widths',frag('float2 a=float2(1,2);float3 b=float3(3,4,5);a.yx=b.xz;out.pixel=float4(a,b.zy);'),[5,3,5,4]),
 ('chained-read',frag('float4 v=float4(1,2,3,4);out.pixel=v.wzyx.rgba;'),[4,3,2,1]),
 ('repeat-from-struct',frag('out.pixel=float4(1,2,3,4);out.pixel=out.pixel.wwww;'),[4,4,4,4]),
 ('rvalue-arithmetic',frag('float4 v=float4(1,2,3,4);out.pixel=(v+float4(10)).yzwx;'),[12,13,14,11]),
]
negative=[
 ('duplicate-xy',frag('float4 v=float4(1);v.xx=float2(2);out.pixel=v;')),
 ('duplicate-rgba',frag('out.pixel.rr=float2(2);')),
 ('mixed-component-family',frag('float4 v=float4(1);out.pixel=v.xgzw;')),
 ('out-of-width',frag('float2 v=float2(1);out.pixel=float4(v.z);')),
 ('scalar-base',frag('float v=1;out.pixel=float4(v.x);')),
 ('unknown-selection',frag('float4 v=float4(1);out.pixel=v.hello;')),
 ('arity-mismatch',frag('float4 v=float4(1);v.xyz=float2(2);out.pixel=v;')),
 ('chain-write-outside-slice',frag('float4 v=float4(1);v.xy.yx=float2(2);out.pixel=v;')),
 ('temporary-not-lvalue',frag('float4(1).x=2;out.pixel=float4(1);')),
 ('input-not-writable','struct I{float4 c [[user(locn0)]];};struct O{float4 c [[color(0)]];};fragment O authored(I in [[stage_in]]){O out={};in.c.x=2;return out;}'),
 ('constant-buffer-not-writable','struct B{float4 c;};struct O{float4 c [[color(0)]];};fragment O authored(constant B& b [[buffer(0)]]){O out={};b.c.x=2;return out;}'),
]
def run(library,validator):
 a=api(library);rows=[];success=0
 for name,source,expected in positive:
  rc,diagnostic,words,phase=compile_source(a,source);row=dict(name=name,status=rc,diagnostic=diagnostic,phase=phase)
  if rc==0:
   with tempfile.NamedTemporaryFile(suffix='.spv')as f:
    f.write(struct.pack('<%dI'%len(words),*words));f.flush();p=subprocess.run([validator,'--target-env','vulkan1.0',f.name],capture_output=True,text=True);assert p.returncode==0,p.stderr
   got=evaluate(words)[0];assert got==expected,(name,got,expected);row.update(actual=got,expected=expected,external_validator_exit=0);success+=1
  rows.append(row)
  assert rc==0,(name,diagnostic)
 for name,source in negative:
  rc,diagnostic,words,phase=compile_source(a,source);rows.append(dict(name=name,negative=True,status=rc,diagnostic=diagnostic,phase=phase));assert rc!=0 and diagnostic,(name,'bad source accepted')
 # Exact actual-needed structure/vector lane pattern, with Metal position Y contract.
 src='struct I{float4 p [[attribute(0)]];float order [[attribute(7)]];};struct O{float4 p [[position]];};vertex O authored(I input [[stage_in]]){O result={};result.p=input.p;result.p.z=input.order*result.p.w;return result;}'
 rc,diagnostic,words,phase=compile_source(a,src,'authored',0)
 assert rc==0,diagnostic;got=evaluate(words,{0:[2,3,.2,4],7:.125});assert got=={'position':[2,-3,.5,4],'point_size':1.0},got;rows.append(dict(name='position-component-contract',status=0,actual=got['position']))
 result=dict(library=str(library),positive_cases=len(positive)+1,positive_passes=success+(rc==0),negative_cases=len(negative),records=rows)
 output=Path.cwd()/'msl-component-results.json'
 output.write_text(json.dumps(result,indent=2)+'\n');print(json.dumps({k:v for k,v in result.items()if k!='records'},indent=2))
if __name__=='__main__':
 if len(sys.argv) not in (2,3):raise SystemExit('usage: check_msl_components.py LIBRARY [SPIRV_VAL]')
 run(Path(sys.argv[1]).resolve(),sys.argv[2] if len(sys.argv)==3 else 'spirv-val')
