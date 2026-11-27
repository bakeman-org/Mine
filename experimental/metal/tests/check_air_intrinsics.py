#!/usr/bin/env python3
# SPDX-License-Identifier: MIT -- independent numeric oracle and guarded GPU data.
import argparse
import ctypes as C
import json
import math
import os
from pathlib import Path
import struct

parser = argparse.ArgumentParser()
parser.add_argument('--air', type=Path, required=True)
parser.add_argument('--vk', type=Path)
parser.add_argument('--fixture', type=Path, required=True)
parser.add_argument('--output-dir', type=Path, required=True)
parser.add_argument('--cpu-only', action='store_true')
args = parser.parse_args()
P, U, S, Q = C.c_void_p, C.c_uint32, C.c_size_t, C.c_uint64
air = C.CDLL(str(args.air.resolve()))

def signature(lib, name, parameters, result=C.c_int):
    f = getattr(lib, name)
    f.argtypes, f.restype = parameters, result
    return f

parse = signature(air, 'mine_air_parse_library', [P, S, U, C.POINTER(P), P, S])
compile_kernel = signature(air, 'mine_air_compile_kernel', [P, C.c_char_p, P, C.POINTER(P), P, S])
destroy_library = signature(air, 'mine_air_library_destroy', [P], None)
destroy_module = signature(air, 'mine_air_module_destroy', [P], None)
checks = 0
owned = []

def check(condition, reason):
    global checks
    assert condition, reason
    checks += 1

def make(f, *values):
    out, diagnostic = P(), C.create_string_buffer(4096)
    status = f(*values, C.byref(out), diagnostic, len(diagnostic))
    check(status == 0 and out.value, diagnostic.value.decode())
    return out

def compile_ir(source):
    library = make(parse, source, len(source), 1)
    try:
        return make(compile_kernel, library, b'own_intrinsics', None)
    finally:
        destroy_library(library)

source = args.fixture.read_bytes()
module = compile_ir(source)
owned.append((destroy_module, module))
# LLVM poison in an insertelement base is lowered as "all unobserved lanes",
# which is a valid refinement; the poison shuffle-vector mask below stays
# rejected because a poison lane there changes an observed component.
poison_source = source.replace(b'<4 x float> undef', b'<4 x float> poison')
poison_module = compile_ir(poison_source)
owned.append((destroy_module, poison_module))
trig_module = compile_ir(source.replace(b'air.fast_fabs.f32', b'air.fast_sin.f32'))
owned.append((destroy_module, trig_module))
negative_cases = [
    ('wrong math arity', source.replace(b'@air.fast_fmod.f32(float, float)', b'@air.fast_fmod.f32(float, float, float)').replace(b'@air.fast_fmod.f32(float %f, float -3.250000e+00)', b'@air.fast_fmod.f32(float %f, float -3.250000e+00, float 1.0)'), 'argument count'),
    ('wrong math type', source.replace(b'@air.fast_fabs.f32(float)', b'@air.fast_fabs.f32(i32)').replace(b'@air.fast_fabs.f32(float %f)', b'@air.fast_fabs.f32(i32 %a)'), 'operand/result type'),
    ('wrong conversion type', source.replace(b'@air.convert.f.f32.u.i32(i32)', b'@air.convert.f.f32.u.i32(double)').replace(b'@air.convert.f.f32.u.i32(i32 %a)', b'@air.convert.f.f32.u.i32(double 1.0)'), 'conversion requires'),
    ('observable poison vector store', source.replace(b'call <4 x i32> @air.convert.s.v4i32.f.v4f32(<4 x float> %v3)', b'call <4 x i32> @air.convert.s.v4i32.f.v4f32(<4 x float> poison)'), 'poison'),
    ('poison shuffle remains unsupported', source.replace(b'<i32 2, i32 0, i32 1, i32 3>', b'<i32 poison, i32 0, i32 1, i32 3>'), 'poison shuffle'),
    ('unknown math remains unsupported', source.replace(b'air.fast_fabs.f32', b'air.unknown_math.f32'), 'unsupported instruction'),
]
negatives = []
for name, ir, fragment in negative_cases:
    library = make(parse, ir, len(ir), 1)
    out, d = P(), C.create_string_buffer(4096)
    status = compile_kernel(library, b'own_intrinsics', None, C.byref(out), d, len(d))
    destroy_library(library)
    check(status == 2 and not out.value and fragment in d.value.decode(), name + ': ' + d.value.decode())
    negatives.append(dict(case=name, status=status, diagnostic=d.value.decode()))

report = dict(scope='Self-authored scalar/vector arithmetic fixture; not public Metal or original editor execution', negative_cases=negatives)
try:
    if not args.cpu_only:
        assert args.vk, '--vk is required for GPU execution'
        vk = C.CDLL(str(args.vk.resolve()))
        class Info(C.Structure):
            _fields_ = [('name', C.c_char * 256)] + [(n, U) for n in ['vendor','device','api','driver']]
        class Stats(C.Structure):
            _fields_ = [(n, Q) for n in ['pipelines','hits','buffers','groups','submits','dispatches','waits','barriers']] + [('errors', U), ('reserved', U)]
        class Binding(C.Structure):
            _fields_ = [('binding', U), ('buffer', P), ('offset', Q), ('size', Q)]
        class Dispatch(C.Structure):
            _fields_ = [('group', P), ('groups', U * 3)]
        create_device = signature(vk, 'mine_vk_device_create', [U, U, C.POINTER(P), P, S])
        destroy_device = signature(vk, 'mine_vk_device_destroy', [P], None)
        info = signature(vk, 'mine_vk_device_get_info', [P], Info)
        stats = signature(vk, 'mine_vk_device_get_stats', [P], Stats)
        create_pipeline = signature(vk, 'mine_vk_pipeline_create', [P, P, C.POINTER(P), P, S])
        destroy_pipeline = signature(vk, 'mine_vk_pipeline_destroy', [P], None)
        create_buffer = signature(vk, 'mine_vk_buffer_create', [P, Q, C.POINTER(P), P, S])
        contents = signature(vk, 'mine_vk_buffer_contents', [P], P)
        destroy_buffer = signature(vk, 'mine_vk_buffer_destroy', [P], None)
        create_group = signature(vk, 'mine_vk_group_create', [P, P, S, C.POINTER(P), P, S])
        destroy_group = signature(vk, 'mine_vk_group_destroy', [P], None)
        execute = signature(vk, 'mine_vk_execute', [P, P, S, P, P, S])
        def resource(f, destructor, *values):
            handle = make(f, *values)
            owned.append((destructor, handle))
            return handle
        vendor = int(os.environ.get('MINE_METAL_TEST_VENDOR', '0'), 0)
        device = resource(create_device, destroy_device, vendor, 1)
        gpu = info(device)
        check(not vendor or gpu.vendor == vendor, 'required hardware vendor')
        pipeline = resource(create_pipeline, destroy_pipeline, device, module)
        count, active = 73, 61
        integers = [(i * 0x317a93 + [0,1,0x80000000,0xffffffff][i % 4]) & 0xffffffff for i in range(count)]
        # In each packed word, compare the low byte with the next byte.
        integers[8:14] = [0x807f, 0x7f80, 0xff00, 0x00ff, 0x8080, 0xffff]
        floats = [[-17.75,-7.125,-2.625,.125,2.625,13.875,21.125][i % 7] for i in range(count)]
        pack = lambda kind, values: struct.pack('<' + kind * len(values), *values)
        f32 = lambda x: struct.unpack('<f', struct.pack('<f', x))[0]
        expected_u = [0xa5a5a5a5] * (count * 10)
        expected_f = [-123.5] * (count * 10)
        for i in range(active):
            a, f = integers[i], floats[i]
            signed = a if a < 0x80000000 else a - 0x100000000
            vector = [f, f32(f + 1.5), -2.5, 0.0]
            left, right = a & 255, (a >> 8) & 255
            signed_left = left if left < 128 else left - 256
            signed_right = right if right < 128 else right - 256
            byte_comparisons = (left > right) | ((signed_left > signed_right) << 1) | ((left == right) << 2)
            expected_u[i*10:(i+1)*10] = [
                (a << (a & 31)) & 0xffffffff, a >> (a & 31),
                (signed >> (a & 31)) & 0xffffffff, int(f) & 0xffffffff,
                *(int(int(vector[x])/2) & 0xffffffff for x in [2,0,1,3]), int(abs(f)) if f >= 0 else 99, byte_comparisons]
            expected_f[i*10:(i+1)*10] = [
                math.fmod(f, -3.25), math.fmod(f, 2.5), f32(a), f32(signed),
                float(int(abs(f))), min(max(f, -4.0), 6.0),
                *(min(max(abs(x), .25), 3.0) for x in vector)]
        inputs = [pack('I', integers), pack('I', [0xa5a5a5a5]*(count*10)),
                  pack('f', floats), pack('f', [-123.5]*(count*10)), struct.pack('<I', active)]
        buffers, mapped = [], []
        for data in inputs:
            b = resource(create_buffer, destroy_buffer, device, len(data))
            p = contents(b)
            check(bool(p), 'mapped coherent buffer')
            C.memmove(p, data, len(data))
            buffers.append(b)
            mapped.append(p)
        bindings = (Binding * 5)(*(Binding(i, buffers[i], 0, len(inputs[i])) for i in range(5)))
        group = resource(create_group, destroy_group, pipeline, bindings, 5)
        dispatch = Dispatch(group, (U * 3)(10, 1, 1))
        d = C.create_string_buffer(4096)
        status = execute(device, C.byref(dispatch), 1, None, d, len(d))
        check(status == 0, d.value.decode())
        for index, expected in [(1,pack('I',expected_u)), (3,pack('f',expected_f))]:
            actual = C.string_at(mapped[index], len(expected))
            for offset in range(0, len(expected), 4):
                check(actual[offset:offset+4] == expected[offset:offset+4],
                      'numeric/guard mismatch buffer %d word %d actual=%s expected=%s' %
                      (index, offset//4, actual[offset:offset+4].hex(), expected[offset:offset+4].hex()))
        for i in [0,2,4]:
            check(C.string_at(mapped[i],len(inputs[i])) == inputs[i], 'readonly input unchanged')
        s = stats(device)
        check(s.errors == 0 and s.submits == 1 and s.dispatches == 1, 'validated single GPU dispatch')
        report.update(gpu_vendor=gpu.vendor, gpu_name=gpu.name.decode(),
                      active_invocations=active, guard_invocations=count-active,
                      stats={n:getattr(s,n) for n,_ in Stats._fields_})
    report.update(exit=0, checks=checks)
    args.output_dir.mkdir(parents=True, exist_ok=True)
    suffix = 'cpu' if args.cpu_only else hex(report['gpu_vendor'])
    (args.output_dir / ('intrinsics-' + suffix + '.json')).write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(dict(exit=0,checks=checks,scope=report['scope'],mode=suffix)))
finally:
    for destructor, handle in reversed(owned):
        destructor(handle)
