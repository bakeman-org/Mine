#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- true-half source/ABI/validation checks, no GPU libraries loaded.
from pathlib import Path
import argparse,ctypes as C,json,subprocess,hashlib
p=argparse.ArgumentParser();p.add_argument('--air',type=Path,required=True);p.add_argument('--fixtures',type=Path,required=True);p.add_argument('--output-dir',type=Path,required=True);a=p.parse_args();P=C.c_void_p
class Options(C.Structure):_fields_=[('size',C.c_uint32),('flags',C.c_uint32),('local',C.c_uint32*3)]
class Resource(C.Structure):_fields_=[(n,C.c_uint32)for n in ['argument','set','binding','kind','access','scalar','components','stride','format','reserved']]
api=C.CDLL(str(a.air.resolve()));api.mine_air_parse_library.argtypes=[P,C.c_size_t,C.c_uint32,C.POINTER(P),P,C.c_size_t];api.mine_air_compile_kernel.argtypes=[P,C.c_char_p,P,C.POINTER(P),P,C.c_size_t];api.mine_air_library_destroy.argtypes=[P];api.mine_air_module_destroy.argtypes=[P];api.mine_air_module_requirements.argtypes=[P];api.mine_air_module_requirements.restype=C.c_uint32;api.mine_air_module_words.argtypes=[P,C.POINTER(C.c_size_t)];api.mine_air_module_words.restype=P;api.mine_air_module_resources.argtypes=[P,C.POINTER(C.c_size_t)];api.mine_air_module_resources.restype=C.POINTER(Resource)
checks=0;variants=[];diagnostics=[];diag=C.create_string_buffer(8192)
def check(value,message):
 global checks
 assert value,message
 checks+=1
def compile(source,name,flags,local):
 library=P();status=api.mine_air_parse_library(source,len(source),1,C.byref(library),diag,len(diag))
 if status:return status,None,diag.value.decode()
 try:
  module=P();options=Options(C.sizeof(Options),flags,(C.c_uint32*3)(*local));status=api.mine_air_compile_kernel(library,name.encode(),C.byref(options),C.byref(module),diag,len(diag));return status,module,diag.value.decode()
 finally:api.mine_air_library_destroy(library)
for fixture,name in [('half.ll','own_half'),('half-image.ll','own_half_image')]:
 source=(a.fixtures/fixture).read_bytes()
 for flags,local in [(0,(8,1,1)),(2,(8,1,1)),(2,(4,2,1))]:
  status,module,text=compile(source,name,flags,local);check(status==0,text)
  try:
   check(api.mine_air_module_requirements(module)==1,'strict actual half requirement');n=C.c_size_t();ptr=api.mine_air_module_words(module,C.byref(n));words=C.string_at(ptr,n.value);r=subprocess.run(['spirv-val','--target-env','vulkan1.1','-'],input=words,capture_output=True);check(r.returncode==0,r.stderr.decode());dis=subprocess.check_output(['spirv-dis','--no-color','-'],input=words).decode();check('OpTypeFloat 16' in dis and 'OpCapability Float16' in dis,'real half type/capability');check('DenormPreserve 16' in dis and 'RoundingModeRTE 16' in dis and 'SignedZeroInfNanPreserve 16' in dis,'strict half controls');check('DenormPreserve 32' in dis and 'RoundingModeRTE 32' in dis,'mixed conversion controls')
   count=C.c_size_t();rs=api.mine_air_module_resources(module,C.byref(count));resources=[{n:getattr(rs[i],n)for n,_ in Resource._fields_}for i in range(count.value)]
   if fixture=='half-image.ll':check(all(x['scalar']==3 and x['format']==2 and x['stride']==0 and x['components']==4 for x in resources),'true half image reflection');check('Rgba16f' in dis and 'OpFConvert' in dis,'storage image sampled32 -> true half bridge')
   else:check(dis.count('NoContraction')==3 and 'OpFConvert' in dis and 'mine.strict_half_divide_rte' in dis and 'OpUDiv' in dis and 'OpFDiv' not in dis,'half arithmetic keeps actual operation rounding')
   variants.append({'fixture':fixture,'flags':flags,'local':local,'spv_sha256':hashlib.sha256(words).hexdigest(),'validation_exit':r.returncode,'resources':resources})
  finally:api.mine_air_module_destroy(module)
source=(a.fixtures/'half-image.ll').read_bytes();bad=source.replace(b'<4 x half> %fixed,<4 x half> zeroinitializer',b'<4 x half> %shuffle,<4 x half> zeroinitializer');status,module,text=compile(bad,'own_half_image',2,(8,1,1));check(status==2 and not module.value and 'observable poison shuffle' in text,text);diagnostics.append({'case':'observable poison remains rejected','status':status,'diagnostic':text})
source=b'''target triple = "air64-apple-macosx15.0.0"
define void @half_buffer(ptr addrspace(1) %a,ptr addrspace(1) %b,<3 x i32> %gid){
 %v = load half,ptr addrspace(1) %a,align 2
 store half %v,ptr addrspace(1) %b,align 2
 ret void
}
!air.kernel = !{!0}
!0 = !{ptr @half_buffer,!1,!2}
!1 = !{}
!2 = !{!3,!4,!5}
!3 = !{i32 0,!"air.buffer",!"air.location_index",i32 0,i32 1,!"air.read"}
!4 = !{i32 1,!"air.buffer",!"air.location_index",i32 1,i32 1,!"air.write"}
!5 = !{i32 2,!"air.thread_position_in_grid"}
''';status,module,text=compile(source,'half_buffer',2,(8,1,1));check(status==2 and module is None and 'storage16bit' in text,text);diagnostics.append({'case':'half SSBO is not faked by f32 stride','status':status,'diagnostic':text})
a.output_dir.mkdir(exist_ok=True);report={'exit':0,'checks':checks,'variants':variants,'negative_cases':diagnostics,'scope':'CPU compiler/external SPIRV validation only; actual advertised hardware properties and arithmetic execution remain GPU acceptance'};(a.output_dir/'half-compiler-results.json').write_text(json.dumps(report,indent=2)+'\n');print('half compiler checks',checks,'pass')
