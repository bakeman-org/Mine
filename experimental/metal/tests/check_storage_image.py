#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- own non-square image algorithm and CPU oracle.
from pathlib import Path
import ctypes as C
import hashlib
import json
import os
import struct
import argparse

ROOT=Path(__file__).resolve().parent
args=argparse.ArgumentParser()
args.add_argument('--air',type=Path,default=ROOT/'libmine_air.so')
args.add_argument('--vk',type=Path,default=ROOT/'libmine_vk.so')
args.add_argument('--fixture',type=Path,default=ROOT/'fixtures/storage.ll')
args.add_argument('--output-dir',type=Path,default=ROOT)
config=args.parse_args()
a=C.CDLL(str(config.air.resolve()));v=C.CDLL(str(config.vk.resolve()));P=C.c_void_p;U=C.c_uint32;S=C.c_size_t
class Options(C.Structure):_fields_=[('size',U),('flags',U),('local',U*3)]
class Resource(C.Structure):_fields_=[(n,U) for n in ['argument','set','binding','kind','access','scalar','components','stride','format','reserved']]
class BufferBinding(C.Structure):_fields_=[('binding',U),('buffer',P),('offset',C.c_uint64),('size',C.c_uint64)]
class ImageBinding(C.Structure):_fields_=[('binding',U),('image',P)]
class Dispatch(C.Structure):_fields_=[('group',P),('groups',U*3)]
class DeviceInfo(C.Structure):_fields_=[('name',C.c_char*256)]+[(n,U) for n in ['vendor','device','api','driver']]
class Stats(C.Structure):_fields_=[(n,C.c_uint64) for n in ['pipelines','pipeline_hits','buffers','groups','submits','dispatches','waits','barriers']]+[('errors',U),('reserved',U)]
a.mine_air_parse_library.argtypes=[P,S,U,C.POINTER(P),P,S]
a.mine_air_compile_kernel.argtypes=[P,C.c_char_p,P,C.POINTER(P),P,S]
a.mine_air_library_destroy.argtypes=[P];a.mine_air_module_destroy.argtypes=[P]
a.mine_air_module_words.argtypes=[P,C.POINTER(S)];a.mine_air_module_words.restype=P
a.mine_air_module_resources.argtypes=[P,C.POINTER(S)];a.mine_air_module_resources.restype=C.POINTER(Resource)
a.mine_air_module_bindings.argtypes=[P,C.POINTER(S)];a.mine_air_module_bindings.restype=P
v.mine_vk_device_create.argtypes=[U,U,C.POINTER(P),P,S];v.mine_vk_device_destroy.argtypes=[P]
v.mine_vk_device_get_info.argtypes=[P];v.mine_vk_device_get_info.restype=DeviceInfo
v.mine_vk_device_get_stats.argtypes=[P];v.mine_vk_device_get_stats.restype=Stats
v.mine_vk_image_create.argtypes=[P,U,U,U,C.POINTER(P),P,S];v.mine_vk_image_destroy.argtypes=[P]
v.mine_vk_image_write.argtypes=[P,P,S,P,S];v.mine_vk_image_read.argtypes=[P,P,S,P,S]
v.mine_vk_buffer_create.argtypes=[P,C.c_uint64,C.POINTER(P),P,S];v.mine_vk_buffer_destroy.argtypes=[P]
v.mine_vk_buffer_contents.argtypes=[P];v.mine_vk_buffer_contents.restype=P
v.mine_vk_pipeline_create.argtypes=[P,P,C.POINTER(P),P,S];v.mine_vk_pipeline_destroy.argtypes=[P]
v.mine_vk_group_create.argtypes=[P,P,S,C.POINTER(P),P,S]
v.mine_vk_group_create_resources.argtypes=[P,P,S,P,S,C.POINTER(P),P,S];v.mine_vk_group_destroy.argtypes=[P]
v.mine_vk_execute.argtypes=[P,P,S,P,P,S]
checks=0;negatives=[];resources={};owned={'libraries':[],'modules':[],'devices':[],'images':[],'buffers':[],'pipelines':[],'groups':[]}
def check(b,m):
 global checks
 assert b,m
 checks+=1
def call(f,*args):
 d=C.create_string_buffer(4096);s=f(*args,d,len(d));check(s==0,d.value.decode());return s
def make(kind,f,*args):
 out=P();call(f,*args,C.byref(out));owned[kind].append(out);return out
def destroy(kind,p):
 if not p.value:return
 f={'libraries':a.mine_air_library_destroy,'modules':a.mine_air_module_destroy,'devices':v.mine_vk_device_destroy,'images':v.mine_vk_image_destroy,'buffers':v.mine_vk_buffer_destroy,'pipelines':v.mine_vk_pipeline_destroy,'groups':v.mine_vk_group_destroy}[kind]
 f(p);p.value=None
def parse(ir):
 return make('libraries',a.mine_air_parse_library,ir,len(ir),1)
def compile(lib):
 options=Options(C.sizeof(Options),0,(U*3)(8,4,1));return make('modules',a.mine_air_compile_kernel,lib,b'own_storage_transform',C.byref(options))
def rejected(label,f,*args,expected=1,fragment=None):
 d=C.create_string_buffer(4096);s=f(*args,d,len(d));text=d.value.decode();check(s==expected and (not fragment or fragment in text),label+': '+str(s)+' '+text);negatives.append({'case':label,'status':s,'diagnostic':text})
def packed(values):return struct.pack('<'+'f'*len(values),*values)
def f32(x):return struct.unpack('<f',struct.pack('<f',x))[0]
W,H=23,13;LW,LH=19,11;count=W*H*4
source=[]
for y in range(H):
 for x in range(W):source.extend([x*.25,y*.5,(x+y)*.125,1.0])
sentinel=[-99.0-i*.25 for i in range(count)]
def transformed(values,initial):
 out=list(initial)
 for y in range(LH):
  for x in range(LW):
   for c in range(4):
    i=(y*W+x)*4+c;scaled=f32(values[i]*[.5,1.25,-2,1][c]);shifted=f32(scaled+[2,-3,.5,.25][c]);out[i]=f32(shifted+.75)
 return out
def upload(image,values):
 b=packed(values);call(v.mine_vk_image_write,image,b,len(b))
def download(image):
 b=C.create_string_buffer(count*4);call(v.mine_vk_image_read,image,b,len(b));return b.raw
def pixels(actual,expected,label):
 ref=packed(expected)
 for i in range(count):check(actual[i*4:i*4+4]==ref[i*4:i*4+4],label+' float index '+str(i))
def group(pipeline,buffers,images):
 bs=(BufferBinding*2)(BufferBinding(1,buffers[1],0,4),BufferBinding(0,buffers[0],0,8))
 im=(ImageBinding*2)(ImageBinding(1,images[1]),ImageBinding(0,images[0]))
 return make('groups',v.mine_vk_group_create_resources,pipeline,bs,2,im,2)
def execute(device,groups):
 ds=(Dispatch*len(groups))(*(Dispatch(g,(U*3)(3,4,1)) for g in groups));call(v.mine_vk_execute,device,ds,len(groups),None)
try:
 check(C.sizeof(Resource)==40,'resource ABI size');ir=config.fixture.read_bytes();lib=parse(ir);module=compile(lib)
 wordsize=S();wordptr=a.mine_air_module_words(module,C.byref(wordsize));strictCode=C.string_at(wordptr,wordsize.value)
 n=S();rr=a.mine_air_module_resources(module,C.byref(n));check(n.value==4,'two images plus two buffers');resources=[{name:getattr(rr[i],name) for name,_ in Resource._fields_} for i in range(n.value)]
 check([(r['set'],r['binding'],r['kind']) for r in resources]==[(1,0,2),(1,1,2),(0,0,1),(0,1,1)],'independent buffer0/texture0 namespaces')
 n=S();a.mine_air_module_bindings(module,C.byref(n));check(n.value==2,'legacy getter remains buffers only')
 vendor=int(os.environ.get('MINE_METAL_TEST_VENDOR','0'),0)
 device=make('devices',v.mine_vk_device_create,vendor,1);info=v.mine_vk_device_get_info(device);check((not vendor or info.vendor==vendor) and bool(info.name),'actual required hardware GPU')
 pipeline=make('pipelines',v.mine_vk_pipeline_create,device,module);other=make('pipelines',v.mine_vk_pipeline_create,device,module)
 check(v.mine_vk_device_get_stats(device).pipeline_hits==1,'exact image pipeline cache hit')
 destroy('libraries',lib);destroy('modules',module)
 images=[make('images',v.mine_vk_image_create,device,W,H,1) for _ in range(4)]
 bad=P();rejected('unsupported format',v.mine_vk_image_create,device,W,H,999,C.byref(bad),expected=2)
 check(not bad.value,'unsupported image has no success handle')
 rejected('short packed upload',v.mine_vk_image_write,images[0],packed(source),count*4-4)
 rejected('oversize dimensions',v.mine_vk_image_create,device,0xffffffff,H,1,C.byref(bad))
 upload(images[0],source);upload(images[1],sentinel);upload(images[2],sentinel);upload(images[3],source)
 buffers=[make('buffers',v.mine_vk_buffer_create,device,8),make('buffers',v.mine_vk_buffer_create,device,4)]
 C.memmove(v.mine_vk_buffer_contents(buffers[0]),struct.pack('<II',LW,LH),8);C.memmove(v.mine_vk_buffer_contents(buffers[1]),struct.pack('<f',.75),4)
 ab=group(pipeline,buffers,[images[0],images[1]]);bc=group(pipeline,buffers,[images[1],images[2]]);ca=group(pipeline,buffers,[images[2],images[0]]);db=group(pipeline,buffers,[images[3],images[1]])
 bs=(BufferBinding*2)(BufferBinding(0,buffers[0],0,8),BufferBinding(1,buffers[1],0,4))
 rejected('legacy group cannot omit images',v.mine_vk_group_create,pipeline,bs,2,C.byref(bad))
 duplicate=(ImageBinding*2)(ImageBinding(0,images[0]),ImageBinding(0,images[1]));rejected('duplicate texture binding',v.mine_vk_group_create_resources,pipeline,bs,2,duplicate,2,C.byref(bad))
 execute(device,[ab]);first=transformed(source,sentinel);pixels(download(images[1]),first,'first non-square transform/guards');pixels(download(images[0]),source,'input unchanged')
 upload(images[0],source);upload(images[1],sentinel);upload(images[2],sentinel)
 before=v.mine_vk_device_get_stats(device);execute(device,[ab,bc,ab,ab,ca]);after=v.mine_vk_device_get_stats(device)
 check(after.barriers-before.barriers==4,'RAW/WAR/WAW image dependencies');second=transformed(first,sentinel);third=transformed(second,source)
 pixels(download(images[0]),third,'batch third pass');pixels(download(images[1]),first,'batch first pass');pixels(download(images[2]),second,'batch second pass')
 # Group retains image, scalar buffers and Code after their public handles close.
 destroy('images',images[3]);destroy('buffers',buffers[0]);destroy('buffers',buffers[1]);destroy('pipelines',pipeline);destroy('pipelines',other)
 execute(device,[db]);pixels(download(images[1]),first,'retained image/parameter/pipeline lifetime')
 stats=v.mine_vk_device_get_stats(device);check(stats.errors==0,'synchronization validation errors')
 # Typed compiler rejection, using only own LLVM fixture variants.
 variants=[('sample metadata',ir.replace(b'!"air.read", !"air.arg_type_name", !"texture2d<float, read>"',b'!"air.sample", !"air.arg_type_name", !"texture2d<float, sample>"'),False,'sampled'),('half texture',ir.replace(b'texture2d<float, read>',b'texture2d<half, read>'),False,'air.texture'),('array texture',ir.replace(b'texture2d<float, read>',b'texture2d_array<float, read>'),False,'air.texture'),('read legacy marker zero',ir.replace(b'%source, <2 x i32> %gid, i32 0, i32 1)',b'%source, <2 x i32> %gid, i32 0, i32 0)'),True,'marker'),('nonzero first control',ir.replace(b'%source, <2 x i32> %gid, i32 0, i32 1)',b'%source, <2 x i32> %gid, i32 1, i32 1)'),True,'marker')]
 for label,variant,parsed,fragment in variants:
  failedLib=P();d=C.create_string_buffer(4096);status=a.mine_air_parse_library(variant,len(variant),1,C.byref(failedLib),d,len(d))
  if parsed:
   check(status==0,label+' parses');owned['libraries'].append(failedLib);o=Options(C.sizeof(Options),0,(U*3)(8,4,1));failedModule=P();rejected(label,a.mine_air_compile_kernel,failedLib,b'own_storage_transform',C.byref(o),C.byref(failedModule),expected=2,fragment=fragment);check(not failedModule.value,label+' has no success module')
  else:check(status==2 and not failedLib.value and fragment in d.value.decode(),label+' '+d.value.decode());negatives.append({'case':label,'status':status,'diagnostic':d.value.decode()})
 # Fast texture reads preserve the exact strict storage-image code and its validated semantics.
 fastIR=ir.replace(b'%color = call <4 x float>',b'%color = call fast <4 x float>');fastLib=P();d=C.create_string_buffer(4096)
 status=a.mine_air_parse_library(fastIR,len(fastIR),1,C.byref(fastLib),d,len(d));check(status==0,d.value.decode());owned['libraries'].append(fastLib)
 fastModule=P();o=Options(C.sizeof(Options),0,(U*3)(8,4,1));status=a.mine_air_compile_kernel(fastLib,b'own_storage_transform',C.byref(o),C.byref(fastModule),d,len(d));check(status==0,d.value.decode());owned['modules'].append(fastModule)
 wordsize=S();wordptr=a.mine_air_module_words(fastModule,C.byref(wordsize));check(C.string_at(wordptr,wordsize.value)==strictCode,'fast texture read preserves strict SPV')
 report={'exit':0,'checks':checks,'device':info.name.decode(),'vendor':info.vendor,'device_id':info.device,'image_dimensions':[W,H],'active_rectangle':[LW,LH],'guard_pixels':W*H-LW*LH,'resources':resources,'stats':{name:getattr(stats,name) for name,_ in Stats._fields_},'negative_cases':negatives,'fast_texture_read_matches_strict_code':True,'scope':'own RGBA32F compute fixture, packed staging copies; no sampler/half/nonzero control/graphics/zero-copy claim'}
 (config.output_dir/'texture-results.json').write_text(json.dumps(report,indent=2)+'\n');print(json.dumps(report,indent=2))
finally:
 for kind in ['groups','pipelines','images','buffers','modules','libraries','devices']:
  for handle in reversed(owned[kind]):destroy(kind,handle)
