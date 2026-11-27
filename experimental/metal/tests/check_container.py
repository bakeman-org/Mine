#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- own container/selection/lifetime regression probe.
import ctypes as C
import hashlib
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
from fixture_builder import pack,tag,fields

# This probe asserts per-container AIR reuse. The validated SPIR-V disk cache
# is a separate cross-process feature; leaving it enabled would make the
# counters depend on whatever earlier runs stored on this host.
os.environ["MINE_AIR_DISK_CACHE"] = "0"

ROOT=Path(sys.argv[3]).resolve()
AIR=ROOT
fixture=ROOT/'fixtures';fixture.mkdir(exist_ok=True)
api=C.CDLL(str(Path(sys.argv[1]).resolve()));air=C.CDLL(str(Path(sys.argv[2]).resolve()));P=C.c_void_p
class Entry(C.Structure):
    _fields_=[('name',C.c_char_p),('kind',C.c_uint32),('wrapper_version',C.c_uint32)]+[(x,C.c_uint64) for x in ['air_offset','air_size','bitcode_offset','bitcode_size','public_offset','private_offset']]+[('has_hash',C.c_uint32),('reserved',C.c_uint32),('hash',C.c_uint8*32)]
class Metrics(C.Structure):
    _fields_=[(x,C.c_uint64) for x in ['container_parse_ns','air_parse_ns','air_parse_attempts','prepared_libraries','prepare_cache_hits','compile_calls']]
api.mine_metallib_parse_library.argtypes=[P,C.c_size_t,C.POINTER(P),P,C.c_size_t]
api.mine_metallib_library_destroy.argtypes=[P]
api.mine_metallib_entry_count.argtypes=[P];api.mine_metallib_entry_count.restype=C.c_size_t
api.mine_metallib_is_dynamic.argtypes=[P]
api.mine_metallib_install_name.argtypes=[P];api.mine_metallib_install_name.restype=C.c_char_p
api.mine_metallib_dependency_count.argtypes=[P];api.mine_metallib_dependency_count.restype=C.c_size_t
api.mine_metallib_dependency_name.argtypes=[P,C.c_size_t];api.mine_metallib_dependency_name.restype=C.c_char_p
api.mine_metallib_get_entry.argtypes=[P,C.c_size_t,C.POINTER(Entry)]
api.mine_metallib_entry_air.argtypes=[P,C.c_size_t,C.POINTER(C.c_size_t)];api.mine_metallib_entry_air.restype=P
api.mine_metallib_prepare_entry.argtypes=[P,C.c_size_t,P,C.c_size_t]
api.mine_metallib_compile_kernel.argtypes=[P,C.c_char_p,P,C.POINTER(P),P,C.c_size_t]
api.mine_metallib_library_metrics.argtypes=[P];api.mine_metallib_library_metrics.restype=Metrics
air.mine_air_module_destroy.argtypes=[P]
air.mine_air_module_words.argtypes=[P,C.POINTER(C.c_size_t)];air.mine_air_module_words.restype=P
checks=0;diagnostics=[]
def check(condition,message):
    global checks
    assert condition,message
    checks+=1
def parse(data):
    lib=P();d=C.create_string_buffer(4096);s=api.mine_metallib_parse_library(data,len(data),C.byref(lib),d,len(d));return s,lib,d.value.decode()
def prepare(lib,index):
    d=C.create_string_buffer(4096);s=api.mine_metallib_prepare_entry(lib,index,d,len(d));return s,d.value.decode()
def compile(lib,name):
    p=P();d=C.create_string_buffer(4096);s=api.mine_metallib_compile_kernel(lib,name.encode(),None,C.byref(p),d,len(d));return s,p,d.value.decode()
def words(module):
    n=C.c_size_t();p=air.mine_air_module_words(module,C.byref(n));return C.string_at(p,n.value)

first=(AIR/'fixtures/compute.bc').read_bytes();source=(AIR/'fixtures/compute.ll').read_bytes()
names = ['@loader_path/lighting.metallib', '@executable_path/common.metallib']
for install in (None, '@loader_path/effects.metallib'):
    data = pack([('filter', 3 if install else 1, first)], install_name=install, dependencies=names)
    status, lib, message = parse(data)
    check(status == 0, message)
    check(api.mine_metallib_is_dynamic(lib) == bool(install), 'library kind')
    check(api.mine_metallib_install_name(lib) == (install or '').encode(), 'install name')
    check(api.mine_metallib_dependency_count(lib) == len(names), 'declared dynamic library count')
    check([api.mine_metallib_dependency_name(lib, i).decode() for i in range(len(names))] == names, 'dependency order')
    check(api.mine_metallib_dependency_name(lib, len(names)) is None, 'dependency index beyond end')
    api.mine_metallib_library_destroy(lib)
secondSource=source.replace(b'own_compute',b'fixture_arbitrary_42').replace(b'%a, 13',b'%a, 19')
(fixture/'second.ll').write_bytes(secondSource)
subprocess.run([sys.argv[4],str(fixture/'second.ll'),'-o',str(fixture/'second.bc')],check=True)
second=(fixture/'second.bc').read_bytes()
positive=pack([('own_compute',2,first),('fixture_arbitrary_42',2,second)],True,tag('OWNX',b'author-metadata'))
(fixture/'compute.metallib').write_bytes(positive)
status,lib,d=parse(positive);check(status==0,d);check(api.mine_metallib_entry_count(lib)==2,'entry count')
for i,name in enumerate([b'own_compute',b'fixture_arbitrary_42']):
    entry=Entry();check(api.mine_metallib_get_entry(lib,i,C.byref(entry))==0,'entry getter');check(entry.name==name and entry.kind==2 and entry.wrapper_version==0,'name and TYPE');check(entry.has_hash==1 and entry.reserved==0,'hash and reserved');n=C.c_size_t();p=api.mine_metallib_entry_air(lib,i,C.byref(n));blob=C.string_at(p,n.value);check(n.value==entry.air_size and bytes(entry.hash)==hashlib.sha256(blob).digest(),'exact wrapper borrowed span');check(positive[entry.bitcode_offset:entry.bitcode_offset+4]==b'BC\xc0\xde','raw payload span')
status,d=prepare(lib,0);check(status==0,d)
status,one,d=compile(lib,'own_compute');check(status==0,d)
status,two,d=compile(lib,'own_compute');check(status==0 and words(one)==words(two),d)
status,changed,d=compile(lib,'fixture_arbitrary_42');check(status==0 and words(one)!=words(changed),d)
metrics=api.mine_metallib_library_metrics(lib)
# First compile reuses the explicit prepare; the second one is served by the
# global identity/SPIR-V cache, so no second prepare cache hit is expected.
check((metrics.air_parse_attempts,metrics.prepared_libraries,metrics.prepare_cache_hits,metrics.compile_calls)==(2,2,1,3),'AIR reused instead of per-pipeline parse')
expected=words(one);api.mine_metallib_library_destroy(lib);check(words(one)==expected,'module survives container and AIR destruction')
for m in [one,two,changed]:air.mine_air_module_destroy(m)
# One AIR module can contain several exported kernel records: cache by span.
body=source[source.index(b'define void @'):source.index(b'\n}',source.index(b'define void @'))+2]
otherBody=body.replace(b'own_compute',b'library_second_kernel').replace(b'%a, 13',b'%a, 23')
multi=source.replace(b'!air.kernel = !{!0}',b'!air.kernel = !{!0, !20}').replace(b'!air.kernel',otherBody+b'\n\n!air.kernel',1)+b'\n!20 = !{ptr @library_second_kernel, !1, !2}\n'
(fixture/'multi.ll').write_bytes(multi);subprocess.run([sys.argv[4],str(fixture/'multi.ll'),'-o',str(fixture/'multi.bc')],check=True)
shared=(fixture/'multi.bc').read_bytes();aliased=pack([('own_compute',2,shared),('library_second_kernel',2,shared)])
status,lib,d=parse(aliased);check(status==0,d)
for name in ['own_compute','library_second_kernel']:
    status,m,d=compile(lib,name);check(status==0,d);air.mine_air_module_destroy(m)
m=api.mine_metallib_library_metrics(lib);check((m.air_parse_attempts,m.prepared_libraries,m.prepare_cache_hits)==(1,1,1),'two entries share one parsed LLVM module');api.mine_metallib_library_destroy(lib)
offset,length=struct.unpack_from('<II',first,8);raw=first[offset:offset+length]
status,lib,d=parse(pack([('own_compute',2,raw)]));check(status==0,d);e=Entry();api.mine_metallib_get_entry(lib,0,C.byref(e));check(e.wrapper_version==0xffffffff,'raw BC sentinel');status,p,d=compile(lib,'own_compute');check(status==0,d);air.mine_air_module_destroy(p);api.mine_metallib_library_destroy(lib)
status,lib,d=parse(pack([]));check(status==0 and api.mine_metallib_entry_count(lib)==0,'empty container');status,p,d=compile(lib,'absent');check(status==3 and not p.value,d);api.mine_metallib_library_destroy(lib)
for kind in [0,1,255]:
    status,lib,d=parse(pack([('stage_only',kind,first)]));check(status==0,d);status,p,d=compile(lib,'stage_only');check(status==2 and not p.value and 'non-compute TYPE' in d,d);api.mine_metallib_library_destroy(lib)

single=pack([('own_compute',2,first)]);start,end,tags=fields(single);airOffset=struct.unpack_from('<Q',single,72)[0]
def patch(offset,value):
    out=bytearray(single);out[offset:offset+len(value)]=value;return bytes(out)
unaligned=bytearray(single);struct.pack_into('<II',unaligned,airOffset+8,21,length-4)
cases=[
 ('header-truncated',single[:87],1,'header'),
 ('magic',patch(0,b'NOPE'),1,'magic'),
 ('major',patch(6,struct.pack('<H',9)),2,'major version'),
 ('file-size',patch(16,struct.pack('<Q',len(single)-1)),1,'file size'),
 ('section-overflow',patch(80,struct.pack('<Q',0xffffffffffffffff)),1,'outside file'),
 ('section-overlap',patch(56,single[40:48]),1,'overlapping sections'),
 ('count',patch(88,struct.pack('<I',0)),1,'count'),
 ('record-length',patch(start,struct.pack('<I',0xffffffff)),1,'record length'),
 ('tag-length',patch(tags['NAME'][0]-2,struct.pack('<H',65535)),1,'tag value'),
 ('name-interior-null',patch(tags['NAME'][0]+2,b'\0'),1,'NAME'),
 ('duplicate-name',pack([('own_compute',2,first)],extra_tags=tag('NAME',b'another\0')),1,'duplicate function tag NAME'),
 ('duplicate-export',pack([('same',2,first),('same',2,first)]),2,'duplicate function name'),
 ('relative-overflow',patch(tags['OFFT'][0]+16,struct.pack('<Q',0xffffffffffffffff)),1,'relative offset'),
 ('MDSZ-overflow',patch(tags['MDSZ'][0],struct.pack('<Q',0xffffffffffffffff)),1,'MDSZ'),
 ('wrapper-version',patch(airOffset+4,struct.pack('<I',1)),2,'wrapper version'),
 ('wrapper-offset-header',patch(airOffset+8,struct.pack('<I',4)),1,'wrapper payload span'),
 ('wrapper-length',patch(airOffset+12,struct.pack('<I',0xffffffff)),1,'wrapper payload span'),
 ('wrapper-alignment',bytes(unaligned),1,'word aligned'),
 ('wrapper-signature',patch(airOffset+offset,b'BAD!'),1,'raw bitcode magic'),
 ('unknown-AIR',patch(airOffset,b'NONE'),2,'not raw or wrapped'),
]
for label,data,expected,fragment in cases:
    status,lib,d=parse(data);check(status==expected and not lib.value and fragment in d,label+': '+str(status)+' '+d);diagnostics.append({'case':label,'status':status,'diagnostic':d})
# Wrapper structurally valid but LLVM payload invalid: extraction succeeds, AIR fails.
damaged=bytearray(first);damaged[offset+4:offset+12]=b'BADBYTES';status,lib,d=parse(pack([('own_compute',2,bytes(damaged))]));check(status==0,d)
status,d=prepare(lib,0);check(status!=0 and ('AIR' in d or 'bitcode' in d),d);status2,d2=prepare(lib,0);m=api.mine_metallib_library_metrics(lib);check(status2==status and d2==d and m.air_parse_attempts==1 and m.prepare_cache_hits==1,'deterministic AIR failure cached');api.mine_metallib_library_destroy(lib)
report={'exit':0,'checks':checks,'metadata_reuse':{x:getattr(metrics,x) for x,_ in metrics._fields_},'negative_cases':diagnostics,'fixture_origin':'own MIT LLVM fixtures and independently written MTLB encoder; no Apple/app shader bytes'}
(ROOT/'container-results.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
