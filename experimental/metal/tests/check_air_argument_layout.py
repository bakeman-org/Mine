#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- individually addressable slots of a mixed argument buffer.
import ctypes as C
import sys

class Info(C.Structure):
    _fields_ = [(n, C.c_uint32) for n in ('encoded_length', 'alignment')]

class Member(C.Structure):
    _fields_ = [(n, C.c_uint32) for n in ('index', 'kind', 'offset', 'array_length', 'stride',
                                            'data_type', 'access', 'pointee_size')]

ir = b'''
target datalayout = "e-p:64:64-p1:64:64-p2:64:64"
target triple = "air64-apple-macosx15.0.0"
define void @layout_kernel(ptr addrspace(2) %arguments) { ret void }
!air.kernel = !{!0}
!0 = !{ptr @layout_kernel, !1, !2}
!1 = !{}
!2 = !{!3}
!3 = !{i32 0, !"air.indirect_buffer", !"air.location_index", i32 2, i32 1, !"air.read",
       !"air.arg_type_size", i32 48, !"air.arg_type_align_size", i32 8, !"air.struct_type_info", !4}
!4 = !{i32 0, i32 8, i32 0, !"uint", !"pixels", !"air.indirect_argument", !5,
       i32 8, i32 8, i32 2, !"texture2d<float, sample>", !"images", !"air.indirect_argument", !6,
       i32 24, i32 8, i32 0, !"sampler", !"filter", !"air.indirect_argument", !7,
       i32 32, i32 4, i32 3, !"float", !"weights", !"air.indirect_argument", !8}
!5 = !{i32 0, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write",
       !"air.arg_type_size", i32 4, !"air.buffer_size", i32 16}
!6 = !{i32 1, !"air.texture", !"air.location_index", i32 3, i32 2, !"air.sample"}
!7 = !{i32 2, !"air.sampler", !"air.location_index", i32 7, i32 1}
!8 = !{i32 3, !"air.indirect_constant", !"air.location_index", i32 10, i32 3}
'''
ptr = C.POINTER
fn = C.CDLL(sys.argv[1]).mine_air_argument_buffer_layout
fn.argtypes = [C.c_void_p, C.c_size_t, C.c_char_p, C.c_uint32, ptr(Info),ptr(Member),
               C.c_size_t,ptr(C.c_size_t),C.c_char_p,C.c_size_t]
def query(data, slot, members=None):
    info, count, message = Info(), C.c_size_t(), C.create_string_buffer(512)
    status = fn(data, len(data), b'layout_kernel', slot, C.byref(info), members,
                len(members) if members is not None else 0, C.byref(count), message, len(message))
    return status, info, count.value, message.value.decode()

status, info, count, diagnostic = query(ir, 2)
assert (status, count, info.encoded_length, info.alignment) == (0, 4, 48, 8), diagnostic
members = (Member * count)()
assert query(ir, 2, members)[0] == 0
assert [tuple(getattr(m,k) for k,_ in m._fields_) for m in members] == [
    (1,1,0,1,8,60,3,4), (3,2,8,2,8,58,1,0), (7,3,24,1,8,59,1,0), (10,4,32,3,4,3,1,0)
]
small = (Member * 1)()
small[0].offset = 123
assert query(ir,2,small)[0:3:2] == (1,4) and small[0].offset == 123
assert query(ir,1)[0] == 3
for src,replacement,reason,status in [
    (b'i32 7, i32 1}',b'i32 4, i32 1}', 'overlapping Metal IDs',1),
    (b'i32 32, i32 4, i32 3',b'i32 40, i32 4, i32 3','out-of-bounds',1),
    (b'!"air.sampler"',b'!"air.indirect_buffer"','unsupported AIR argument buffer member',2)
]:
    result = query(ir.replace(src,replacement),2)
    assert result[0] == status and reason in result[3], result
print('AIR mixed argument-buffer layout passed')

# Pipeline reflection keeps the original Metal interface when the kernel is lowered.
class Stage(C.Structure):
    _fields_ = [('bytes',C.c_char_p), ('size',C.c_size_t), ('entry',C.c_char_p), ('identity',C.c_void_p)]

class Argument(C.Structure):
    _fields_ = [(n,C.c_uint32) for n in ('kind','index','data_type','size','alignment','active','members')] + [('name',C.c_char*256)]

class Field(C.Structure):
    _fields_ = [(n,C.c_uint32) for n in ('data_type','offset','array_length','stride')] + [('name',C.c_char*256)]

api=C.CDLL(sys.argv[1])
create=api.mine_air_kernel_reflection_create
create.argtypes=[ptr(Stage),ptr(C.c_void_p),C.c_char_p,C.c_size_t]
get=api.mine_air_kernel_reflection_get
get.argtypes=[C.c_void_p,C.c_size_t,ptr(C.c_size_t),ptr(Argument),ptr(Field),C.c_size_t]
destroy=api.mine_air_kernel_reflection_destroy
destroy.argtypes=[C.c_void_p]; destroy.restype=None

def reflect(source):
    stage=Stage(source,len(source),b'layout_kernel',None)
    handle=C.c_void_p()
    diagnostic=C.create_string_buffer(512)
    status=create(C.byref(stage),C.byref(handle),diagnostic,len(diagnostic))
    return status,handle,diagnostic.value

status,handle,message=reflect(ir)
assert status==2 and not handle and b'declared binding, name and type' in message
declared_ir=ir.replace(b'!"air.struct_type_info", !4',
                       b'!"air.arg_name", !"resources", !"air.arg_type_name", !"ResourceTable", !"air.struct_type_info", !4')
status,handle,message=reflect(declared_ir)
assert status==0 and handle, message
try:
    n=C.c_size_t()
    assert not get(handle,0,C.byref(n),None,None,0) and n.value==1
    argument=Argument()
    assert not get(handle,0,C.byref(n),C.byref(argument),None,0) and n.value==4
    assert (argument.name,argument.index,argument.data_type,argument.size,argument.alignment)==(b'resources',2,1,48,8)
    fields=(Field*n.value)()
    assert not get(handle,0,C.byref(n),C.byref(argument),fields,len(fields))
    assert [(f.name,f.data_type,f.offset,f.array_length,f.stride) for f in fields]==[
        (b'pixels',60,0,0,0),(b'images',58,8,2,8),(b'filter',59,24,0,0),(b'weights',3,32,3,4)]
finally:
    destroy(handle)
