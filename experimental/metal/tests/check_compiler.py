#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- own semantic and ABI regression fixtures.
import ctypes as C
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import time

ROOT = Path(sys.argv[2]).resolve()
api = C.CDLL(str(Path(sys.argv[1]).resolve()))
P = C.c_void_p
class Options(C.Structure):
    _fields_ = [('struct_size', C.c_uint32), ('flags', C.c_uint32), ('local', C.c_uint32 * 3)]
class Metrics(C.Structure):
    _fields_ = [(n, C.c_uint64) for n in ['parse_ns','lower_ns','emit_ns','validate_ns','peak_rss_kib']] + [('cache_hit',C.c_uint32),('reserved',C.c_uint32)]
class Binding(C.Structure):
    _fields_ = [(n,C.c_uint32) for n in ['argument_index','descriptor_set','binding','access','scalar_kind','stride']]
api.mine_air_parse_library.argtypes = [P,C.c_size_t,C.c_uint32,C.POINTER(P),P,C.c_size_t]
api.mine_air_compile_kernel.argtypes = [P,C.c_char_p,P,C.POINTER(P),P,C.c_size_t]
api.mine_air_library_destroy.argtypes = [P]
api.mine_air_module_destroy.argtypes = [P]
api.mine_air_library_kernel_count.argtypes = [P]
api.mine_air_library_kernel_count.restype = C.c_size_t
api.mine_air_library_kernel_name.argtypes = [P,C.c_size_t]
api.mine_air_library_kernel_name.restype = C.c_char_p
api.mine_air_module_words.argtypes = [P,C.POINTER(C.c_size_t)]
api.mine_air_module_words.restype = C.POINTER(C.c_uint32)
api.mine_air_module_bindings.argtypes = [P,C.POINTER(C.c_size_t)]
api.mine_air_module_bindings.restype = C.POINTER(Binding)
api.mine_air_module_local_size.argtypes = [P]
api.mine_air_module_local_size.restype = C.POINTER(C.c_uint32)
api.mine_air_library_metrics.argtypes = [P]
api.mine_air_library_metrics.restype = Metrics
api.mine_air_module_metrics.argtypes = [P]
api.mine_air_module_metrics.restype = Metrics
checks = 0
diagnostics = []
def check(condition, reason):
    global checks
    assert condition, reason
    checks += 1
def metrics(value):
    return {n:getattr(value,n) for n,_ in value._fields_}
def parse(data, encoding=0):
    p=P(); d=C.create_string_buffer(4096)
    status=api.mine_air_parse_library(data,len(data),encoding,C.byref(p),d,len(d))
    return status,p,d.value.decode()
def compile(p, entry=b'own_compute', options=None):
    m=P(); d=C.create_string_buffer(4096)
    status=api.mine_air_compile_kernel(p,entry,C.byref(options) if options else None,C.byref(m),d,len(d))
    return status,m,d.value.decode()
def words(module):
    n=C.c_size_t(); p=api.mine_air_module_words(module,C.byref(n))
    return C.string_at(p,n.value)

source=(ROOT/'fixtures/compute.ll').read_bytes()
t=time.perf_counter_ns();status,lib,d=parse(source,1);parse_wall=time.perf_counter_ns()-t
check(status==0,d)
check(api.mine_air_library_kernel_count(lib)==1,'kernel count')
check(api.mine_air_library_kernel_name(lib,0)==b'own_compute','kernel name')
check(api.mine_air_library_kernel_name(lib,1) is None,'kernel index bounds')
status,module,d=compile(lib);check(status==0,d)
baseline=words(module);check(baseline[:4]==b'\x03\x02\x23\x07','binary SPIRV magic')
check(len(baseline)%4==0,'byte count, not word count')
(ROOT/'compute.spv').write_bytes(baseline)
n=C.c_size_t(); bs=api.mine_air_module_bindings(module,C.byref(n))
check(n.value==5,'buffer count')
for i in range(5):
    check((bs[i].argument_index,bs[i].descriptor_set,bs[i].binding,bs[i].scalar_kind,bs[i].stride)==(i,0,i,2 if i in (2,3) else 1,4),'AIR binding metadata')
    check(bs[i].access==(2 if i in (1,3) else 1),'read/write metadata')
check(list(api.mine_air_module_local_size(module)[:3])==[8,1,1],'default local size')
first_metrics=metrics(api.mine_air_module_metrics(module))
t=time.perf_counter_ns();status,cached,d=compile(lib);cache_wall=time.perf_counter_ns()-t
check(status==0 and api.mine_air_module_metrics(cached).cache_hit==1,'cached compile')
check(words(cached)==baseline,'cached contents')
warm=Options(C.sizeof(Options),1,(C.c_uint32*3)(8,1,1))
t=time.perf_counter_ns();status,uncached,d=compile(lib,options=warm);warm_wall=time.perf_counter_ns()-t
check(status==0 and api.mine_air_module_metrics(uncached).cache_hit==0,d)
check(words(uncached)==baseline,'reused IR deterministic lowering')
warm_metrics=metrics(api.mine_air_module_metrics(uncached))
for guard in (0, 2):
    # A first guarded compile populates a separate template.
    initial = Options(C.sizeof(Options), guard, (C.c_uint32*3)(8,1,1))
    status,base,d = compile(lib, options=initial);check(status==0,d)
    check(api.mine_air_module_metrics(base).cache_hit == int(not guard), 'separate guard template')
    local = Options(C.sizeof(Options), guard, (C.c_uint32*3)(16,2,3))
    status,other,d = compile(lib, options=local);check(status==0,d)
    variant = api.mine_air_module_metrics(other)
    check(variant.cache_hit and not variant.lower_ns and not variant.validate_ns, 'workgroup template reused')
    check(list(api.mine_air_module_local_size(other)[:3]) == [16,2,3] and words(other) != words(base),
          'specialization preserves the requested local size')
    local.flags |= 1
    status,full,d = compile(lib, options=local);check(status==0,d)
    check(words(other) == words(full), 'workgroup specialization matches full lowering')
    for value in (base,other,full): api.mine_air_module_destroy(value)
# Specializing after an equal-axis template must update the size read by the
# kernel independently on each axis.
group_source=(Path(__file__).resolve().parents[1]/'fixtures/workgroup_size.ll').read_bytes()
status,group_lib,d=parse(group_source,1);check(status==0,d)
for guard in (0,2):
    def group_variant(local,flags):
        options=Options(C.sizeof(Options),flags,(C.c_uint32*3)(*local))
        status,result,diagnostic=compile(group_lib,b'group_shape',options)
        check(status==0,diagnostic)
        return result
    template=group_variant((1,1,1),guard)
    for shape in [(4,3,2),(2,4,3)]:
        variant=group_variant(shape,guard)
        direct=group_variant(shape,guard|1)
        check(api.mine_air_module_metrics(variant).cache_hit,'group-size variant cache hit')
        check(words(variant)==words(direct),'all workgroup-size literals agree with a fresh lowering')
        subprocess.run(['spirv-val','--target-env','vulkan1.1','-'],input=words(variant),check=True)
        api.mine_air_module_destroy(direct)
        api.mine_air_module_destroy(variant)
    api.mine_air_module_destroy(template)
api.mine_air_library_destroy(group_lib)

pair_source=b'''target datalayout = "e-p:64:64-p1:64:64-p2:64:64-v64:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"
define void @pair(ptr addrspace(2) %in, ptr addrspace(1) %out) {
  %xy=load <2 x float>, ptr addrspace(2) %in, align 8
  %y=extractelement <2 x float> %xy, i32 1
  store float %y, ptr addrspace(1) %out
  ret void
}
!air.kernel=!{!0}
!0=!{ptr @pair,!1,!2}
!1=!{}
!2=!{!3,!4}
!3=!{i32 0,!"air.buffer",!"air.location_index",i32 0,i32 1,!"air.read",!"air.buffer_size",i32 8,!"air.arg_type_size",i32 8,!"air.arg_type_align_size",i32 8}
!4=!{i32 1,!"air.buffer",!"air.location_index",i32 1,i32 1,!"air.write"}
'''
status,pair_lib,d=parse(pair_source,1);check(status==0,d)
status,pair,d=compile(pair_lib,b'pair');check(status==0,d)
pair_bindings=api.mine_air_module_bindings(pair,C.byref(n))
check(pair_bindings[0].stride==8,'float2 constant buffer array stride')
api.mine_air_module_destroy(pair);api.mine_air_library_destroy(pair_lib)
for property in (b'air.buffer_size',b'air.arg_type_size',b'air.arg_type_align_size'):
    invalid=pair_source.replace(property+b'",i32 8',property+b'",i32 4')
    status,result,d=parse(invalid,1)
    check(status==2 and not result.value,'float2 rejects undersized or underaligned declarations')

dynamic_source=(Path(__file__).resolve().parents[1]/'fixtures/dynamic_group.ll').read_bytes()
status,dynamic_lib,d=parse(dynamic_source,1);check(status==0,d)
status,dynamic,d=compile(dynamic_lib,b'shared_exchange');check(status==0,d)
api.mine_air_module_dynamic_threadgroup_mask.argtypes=[P]
api.mine_air_module_dynamic_threadgroup_mask.restype=C.c_uint32
api.mine_air_module_workgroup_bytes.argtypes=[P]
api.mine_air_module_workgroup_bytes.restype=C.c_uint32
api.mine_air_module_size_threadgroup.argtypes=[P,P,C.POINTER(P),P,C.c_size_t]
check(api.mine_air_module_dynamic_threadgroup_mask(dynamic)==1,'threadgroup slot is independent of buffer slot zero')
for length in (0,15,64,256):
    lengths=(C.c_uint32*31)(length)
    result=P();message=C.create_string_buffer(256)
    status=api.mine_air_module_size_threadgroup(dynamic,lengths,C.byref(result),message,len(message))
    if length%16 or not length:
        check(status==1 and not result.value,'reject invalid active threadgroup memory length')
    else:
        check(status==0,message.value)
        check(api.mine_air_module_workgroup_bytes(result)==length,'dispatch-time memory allocation size')
        check(api.mine_air_module_dynamic_threadgroup_mask(result)==0,'sized module is independent of the template')
        subprocess.run(['spirv-val','--target-env','vulkan1.1','-'],input=words(result),check=True)
        api.mine_air_module_destroy(result)
check(api.mine_air_module_workgroup_bytes(dynamic)==0,'sizing does not mutate the template')
api.mine_air_module_destroy(dynamic);api.mine_air_library_destroy(dynamic_lib)
wrong=dynamic_source.replace(b'!"air.arg_type_size",i32 16',b'!"air.arg_type_size",i32 12')
status,result,d=parse(wrong,1)
check(status==2 and not result.value and 'element metadata' in d,'float3 shared elements retain their 16-byte stride')
for entry, options, expected in [
    (b'no_such_entry', None, 3),
    (b'own_compute', Options(0, 0, (C.c_uint32*3)(8,1,1)), 1),
    (b'own_compute', Options(C.sizeof(Options), 0, (C.c_uint32*3)(0,1,1)), 1),
    (b'own_compute', Options(C.sizeof(Options), 1 << 31, (C.c_uint32*3)(8,1,1)), 1),
]:
    status,p,d=compile(lib,entry,options);check(status==expected and not p.value,d)
library_metrics=metrics(api.mine_air_library_metrics(lib))
api.mine_air_library_destroy(lib)
check(words(module)==baseline and words(cached)==baseline,'modules outlive parsed library')
for p in (module,cached,uncached):api.mine_air_module_destroy(p)
subprocess.run(['llvm-as',str(ROOT/'fixtures/compute.ll'),'-o',str(ROOT/'fixtures/compute.bc')],check=True)
status,lib,d=parse((ROOT/'fixtures/compute.bc').read_bytes(),2);check(status==0,d)
status,p,d=compile(lib);check(status==0 and words(p)==baseline,'bitcode IR semantics match text')
api.mine_air_module_destroy(p);api.mine_air_library_destroy(lib)
matrix = source.replace(
    b'%n = load i32, ptr addrspace(1) %limit',
    b'%cell = getelementptr inbounds [3 x [3 x i32]], ptr addrspace(1) %limit, i64 0, i64 2, i64 1\n'
    b'  %n = load i32, ptr addrspace(1) %cell'
).replace(b'!"air.arg_name", !"limit"',
          b'!"air.buffer_size", i32 36, !"air.arg_type_size", i32 12, !"air.arg_name", !"limit"')
status,lib,d=parse(matrix);check(status==0,d)
status,p,d=compile(lib);check(status==0,d)
bs=api.mine_air_module_bindings(p,C.byref(n))
check(bs[4].stride==36,'root GEP addresses a 36-byte array of three 12-byte elements')
api.mine_air_module_destroy(p);api.mine_air_library_destroy(lib)
for mismatch in (matrix.replace(b'i32 36, !"air.arg_type_size"',b'i32 32, !"air.arg_type_size"'),
                 matrix.replace(b'!"air.arg_type_size", i32 12',b'!"air.arg_type_size", i32 16')):
    status,lib,d=parse(mismatch);check(status==2 and 'record size' in d and not lib.value,d)
variants=[
 ('udiv',source.replace(b'%plus = add i32 %a, 13',b'%plus = udiv i32 %a, 13'),2,'unsupported binary opcode'),
 ('call',source.replace(b'define void @',b'declare float @llvm.sqrt.f32(float)\ndefine void @',1).replace(b'%half = fmul float %f, 5.000000e-01',b'%half = call float @llvm.sqrt.f32(float %f)'),2,'unsupported instruction'),
 ('cycle',source.replace(b'label %work, label %exit',b'label %work, label %spin').replace(b'work:\n',b'spin:\n  br label %spin\nwork:\n'),2,'loops/backedges'),
 ('atomic',source.replace(b'%n = load i32, ptr addrspace(1) %limit, align 4',b'%n = load atomic i32, ptr addrspace(1) %limit monotonic, align 4'),2,'atomic'),
]
# Fast-math grants optimization permission; the conservative result stays strict.
status,fastlib,d=parse(source.replace(b'%half = fmul float',b'%half = fmul fast float'));check(status==0,d)
status,fastmodule,d=compile(fastlib);check(status==0 and words(fastmodule)==baseline,'fast flags preserve strict binary lowering')
api.mine_air_module_destroy(fastmodule);api.mine_air_library_destroy(fastlib)
for label,ir,expected,fragment in variants:
    status,lib,d=parse(ir);check(status==0,label+': '+d)
    status,p,d=compile(lib);check(status==expected and fragment in d,label+': '+d)
    diagnostics.append({'case':label,'status':status,'diagnostic':d});api.mine_air_library_destroy(lib)
for label,ir,expected,fragment in [
 ('not-air',source.replace(b'air64-apple-',b'x86_64-linux-'),1,'AIR64'),
 ('texture',source.replace(b'!"air.buffer"',b'!"air.texture"',1),2,'air.texture'),
 ('grid-attribute',source.replace(b'!\"air.arg_type_name\", !\"uint3\"',b'!\"air.unsupported_grid_attribute\", !\"uint3\"'),2,'grid-position metadata'),
 ('return-metadata',source.replace(b'!1 = !{}',b'!1 = !{i32 1}'),2,'return metadata'),
 ('missing-metadata',source.replace(b'!air.kernel',b'!author.kernel'),1,'air.kernel'),
 ('bad-ir',b'define broken',1,'error'),
 ('empty',b'',1,'invalid parse'),
 ('wrong-encoding',source,1,'encoding'),
]:
    status,lib,d=parse(ir,2 if label=='wrong-encoding' else 0);check(status==expected and fragment.lower() in d.lower(),label+': '+d);check(not lib.value,label+' returned failed library');diagnostics.append({'case':label,'status':status,'diagnostic':d})
renamed=source.replace(b'own_compute',b'fixture_arbitrary_42').replace(b'%a, 13',b'%a, 19')
(ROOT/'fixtures/renamed.ll').write_bytes(renamed)
status,lib,d=parse(renamed);check(status==0,d)
status,p,d=compile(lib,b'fixture_arbitrary_42');check(status==0 and words(p)!=baseline,'entry/constant not special-cased');api.mine_air_module_destroy(p);api.mine_air_library_destroy(lib)
body=source[source.index(b'define void @'):source.index(b'\n}',source.index(b'define void @'))+2]
second=body.replace(b'own_compute',b'library_second_kernel').replace(b'%a, 13',b'%a, 23')
multi=source.replace(b'!air.kernel = !{!0}',b'!air.kernel = !{!0, !20}').replace(b'!air.kernel',second+b'\n\n!air.kernel',1)+b'\n!20 = !{ptr @library_second_kernel, !1, !2}\n'
status,lib,d=parse(multi);check(status==0,d);check(api.mine_air_library_kernel_count(lib)==2,'one reusable library with two kernels')
status,first,d=compile(lib);check(status==0,d)
status,second,d=compile(lib,b'library_second_kernel');check(status==0 and words(second)!=words(first),'entry choice changes real kernel body')
api.mine_air_module_destroy(first);api.mine_air_module_destroy(second);api.mine_air_library_destroy(lib)
validated=subprocess.run(['spirv-val','--target-env','vulkan1.1',str(ROOT/'compute.spv')],capture_output=True,text=True);check(validated.returncode==0,validated.stderr)
report={'exit':0,'checks':checks,'spv_sha256':hashlib.sha256(baseline).hexdigest(),'spv_words':len(baseline)//4,'phases':{'cold_parse_wall_ns':parse_wall,'cold_compile':first_metrics,'warm_no_cache_wall_ns':warm_wall,'warm_no_cache':warm_metrics,'cache_lookup_wall_ns':cache_wall,'library':library_metrics},'negative_cases':diagnostics,'note':'Single measured cold first call, same-library warm lowering, cache lookup; peak RSS is cumulative process high-water KiB, not per-kernel allocation. No statistics claim.'}
(ROOT/'compiler-results.json').write_text(json.dumps(report,indent=2)+'\n')
print(json.dumps(report,indent=2))
