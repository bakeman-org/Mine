; SPDX-License-Identifier: MIT -- authored AIR graphics structured-uniform fixture.
; This is a synthetic shader, with no application shader bodies or bytes.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"
%Vertex = type { <2 x float>, <2 x float> }
%Nested = type { <3 x float>, i32 }
%Params = type { float, float, <2 x float>, <4 x float>, [2 x <4 x float>], %Nested, i8, i32 }
@__air_sampler_state = internal addrspace(2) constant [2 x i64] [i64 34901797601020489, i64 0], align 8
declare { <4 x half>, i8 } @air.sample_texture_2d.v4f16(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)
declare <4 x float> @air.convert.f.v4f32.f.v4f16(<4 x half>)
declare <2 x float> @air.convert.f.v2f32.u.v2i32(<2 x i32>)
declare float @air.fast_fmod.f32(float, float)
declare <4 x float> @air.fast_fabs.v4f32(<4 x float>)
declare i32 @air.convert.s.i32.f.f32(float)
declare float @air.convert.f.f32.s.i32(i32)
define <{ <4 x float>, <2 x float> }> @fixture_vertex(i32 %id, ptr addrspace(2) readonly %vertices, ptr addrspace(2) readonly %extent) {
 %index = zext i32 %id to i64
 %position_ptr = getelementptr inbounds %Vertex, ptr addrspace(2) %vertices, i64 %index, i32 0
 %position = load <2 x float>, ptr addrspace(2) %position_ptr, align 8
 %dimensions = load <2 x i32>, ptr addrspace(2) %extent, align 8
 %scale = call <2 x float> @air.convert.f.v2f32.u.v2i32(<2 x i32> %dimensions)
 %clip = fdiv <2 x float> %position, %scale
 %extended = shufflevector <2 x float> %clip, <2 x float> poison, <4 x i32> <i32 0, i32 1, i32 poison, i32 poison>
 %position4 = shufflevector <4 x float> %extended, <4 x float> <float poison, float poison, float 0.000000e+00, float 1.000000e+00>, <4 x i32> <i32 0, i32 1, i32 6, i32 7>
 %uv_ptr = getelementptr inbounds %Vertex, ptr addrspace(2) %vertices, i64 %index, i32 1
 %uv = load <2 x float>, ptr addrspace(2) %uv_ptr, align 8
 %a = insertvalue <{ <4 x float>, <2 x float> }> poison, <4 x float> %position4, 0
 %b = insertvalue <{ <4 x float>, <2 x float> }> %a, <2 x float> %uv, 1
 ret <{ <4 x float>, <2 x float> }> %b
}
define <4 x float> @fixture_fragment(<2 x float> %uv, ptr addrspace(1) readonly %image, ptr addrspace(2) readonly %sampler, ptr addrspace(2) readonly %params) {
 %sample = call { <4 x half>, i8 } @air.sample_texture_2d.v4f16(ptr addrspace(1) %image, ptr addrspace(2) %sampler, <2 x float> %uv, i1 true, <2 x i32> zeroinitializer, i1 false, float 0.000000e+00, float 0.000000e+00, i32 0)
 %color = extractvalue { <4 x half>, i8 } %sample, 0
 %base = call <4 x float> @air.convert.f.v4f32.f.v4f16(<4 x half> %color)
 %p0 = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 0
 %v0 = load float, ptr addrspace(2) %p0, align 16
 %p1 = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 1
 %v1 = load float, ptr addrspace(2) %p1, align 4
 %p2 = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 2
 %v2 = load <2 x float>, ptr addrspace(2) %p2, align 8
 %p3 = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 3
 %v3 = load <4 x float>, ptr addrspace(2) %p3, align 16
 %p4 = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 4, i32 1
 %v4 = load <4 x float>, ptr addrspace(2) %p4, align 16
 %x = extractelement <2 x float> %uv, i64 0
 %edge = fcmp ogt float %x, 5.000000e-01
 %idx = zext i1 %edge to i32
 %pd = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 4, i32 %idx
 %vd = load <4 x float>, ptr addrspace(2) %pd, align 16
 %pn0 = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 5
 %pn1 = getelementptr inbounds %Nested, ptr addrspace(2) %pn0, i64 0, i32 0
 %vn = load <3 x float>, ptr addrspace(2) %pn1, align 16
 %pb = getelementptr inbounds %Params, ptr addrspace(2) %params, i64 0, i32 6
 %vb = load i8, ptr addrspace(2) %pb, align 1
 %flag = icmp ne i8 %vb, 0
 %absed = call <4 x float> @air.fast_fabs.v4f32(<4 x float> %base)
 %sum = fadd <4 x float> %absed, %v3
 %remx = extractelement <2 x float> %v2, i64 0
 %rem = call float @air.fast_fmod.f32(float %remx, float %v1)
 %whole = call i32 @air.convert.s.i32.f.f32(float %rem)
 %back = call float @air.convert.f.f32.s.i32(i32 %whole)
 %scaled = fmul float %back, %v0
 %picked = select i1 %flag, <4 x float> %vd, <4 x float> %v4
 %shaded = fadd <4 x float> %sum, %picked
 %nz = extractelement <3 x float> %vn, i64 2
 %result0 = insertelement <4 x float> %shaded, float %scaled, i64 0
 %result = insertelement <4 x float> %result0, float %nz, i64 1
 ret <4 x float> %result
}
!air.version = !{!0}
!air.compile_options = !{!1}
!air.vertex = !{!2}
!air.fragment = !{!3}
!0 = !{i32 2, i32 6, i32 0}
!1 = !{!"air.compile.denorms_disable"}
!2 = !{ptr @fixture_vertex, !5, !6}
!3 = !{ptr @fixture_fragment, !7, !8}
!5 = !{!9, !10}
!6 = !{!11, !12, !13}
!7 = !{!14}
!14 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!8 = !{!15, !16, !17, !18}
!9 = !{!"air.position", !"air.arg_type_name", !"float4"}
!10 = !{!"air.vertex_output", !"generated(own_uv)", !"air.arg_type_name", !"float2"}
!11 = !{i32 0, !"air.vertex_id", !"air.arg_type_name", !"uint"}
!12 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Vertex", !"air.arg_name", !"vertices"}
!13 = !{i32 2, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"uint2", !"air.arg_name", !"extent"}
!15 = !{i32 0, !"air.fragment_input", !"generated(own_uv)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float2"}
!16 = !{i32 1, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<half, sample>", !"air.arg_name", !"image"}
!17 = !{i32 2, !"air.sampler", !"air.location_index", i32 2, i32 1, !"air.arg_type_name", !"sampler", !"air.arg_name", !"sampler"}
!18 = !{i32 3, !"air.buffer", !"air.buffer_size", i32 112, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.struct_type_info", !19, !"air.arg_type_size", i32 112, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"Params", !"air.arg_name", !"params"}
!19 = !{i32 0, i32 4, i32 0, !"float", !"first", i32 4, i32 4, i32 0, !"float", !"second", i32 8, i32 8, i32 0, !"float2", !"scale", i32 16, i32 16, i32 0, !"float4", !"tint", i32 32, i32 16, i32 2, !"float4", !"table", i32 64, i32 32, i32 0, !"struct.Nested", !"nested", i32 96, i32 1, i32 0, !"bool", !"flag", i32 100, i32 4, i32 0, !"int", !"code"}
