; SPDX-License-Identifier: MIT -- authored AIR graphics resource/default-value fixture.
; This is a synthetic shader, with no application shader bodies or bytes.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"
%Vertex = type { <2 x float>, <2 x float> }
@optional_value = internal addrspace(2) externally_initialized constant i8 undef, section "air.fc_initializer", align 1
@presence = internal addrspace(2) global i8 0, align 1
@configured_value = internal addrspace(2) global i8 undef, align 1
@llvm.global_ctors = appending global [1 x { i32, ptr, ptr }] [{ i32, ptr, ptr } { i32 65535, ptr @initialize_defaults, ptr null }]
define internal void @initialize_defaults() section "air.static_init" {
 %value = load i8, ptr addrspace(2) @optional_value, align 1
 store i8 %value, ptr addrspace(2) @configured_value, align 1
 %defined = call i1 @air.is_function_constant_defined(ptr addrspace(2) @optional_value)
 %byte = zext i1 %defined to i8
 %predicate = call i8 @air.normalize_function_constant_predicate.i8(i8 %byte)
 store i8 %predicate, ptr addrspace(2) @presence, align 1
 ret void
}
declare i1 @air.is_function_constant_defined(ptr addrspace(2))
declare i8 @air.normalize_function_constant_predicate.i8(i8)
declare <2 x float> @air.convert.f.v2f32.u.v2i32(<2 x i32>)
declare { <4 x half>, i8 } @air.sample_texture_2d.v4f16(ptr addrspace(1), ptr addrspace(2), <2 x float>, i1, <2 x i32>, i1, float, float, i32)
declare <4 x float> @air.convert.f.v4f32.f.v4f16(<4 x half>)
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
define <4 x float> @fixture_fragment(<2 x float> %uv, ptr addrspace(1) readonly %image, ptr addrspace(2) readonly %sampler, ptr addrspace(2) readonly %optional) {
 %sample = call { <4 x half>, i8 } @air.sample_texture_2d.v4f16(ptr addrspace(1) %image, ptr addrspace(2) %sampler, <2 x float> %uv, i1 true, <2 x i32> zeroinitializer, i1 false, float 0.000000e+00, float 0.000000e+00, i32 0)
 %color = extractvalue { <4 x half>, i8 } %sample, 0
 %result = call <4 x float> @air.convert.f.v4f32.f.v4f16(<4 x half> %color)
 %present = load i8, ptr addrspace(2) @presence, align 1
 %has_value = icmp ne i8 %present, 0
 %configured = load i8, ptr addrspace(2) @configured_value, align 1
 %enabled = icmp ne i8 %configured, 0
 %condition = and i1 %has_value, %enabled
 br i1 %condition, label %provided, label %absent
provided:
 %custom = load <4 x float>, ptr addrspace(2) %optional, align 16
 br label %done
absent:
 br label %done
done:
 %output = phi <4 x float> [ %custom, %provided ], [ %result, %absent ]
 ret <4 x float> %output
}
!air.version = !{!0}
!air.compile_options = !{!1}
!air.vertex = !{!2}
!air.fragment = !{!3}
!air.function_constants = !{!4}
!0 = !{i32 2, i32 6, i32 0}
!1 = !{!"air.compile.denorms_disable"}
!2 = !{ptr @fixture_vertex, !5, !6}
!3 = !{ptr @fixture_fragment, !7, !8}
!4 = !{ptr addrspace(2) @optional_value, !"bool", !"optional_value", i32 0, i1 false}
!5 = !{!9, !10}
!6 = !{!11, !12, !13}
!7 = !{!14}
!8 = !{!15, !16, !17, !18}
!9 = !{!"air.position", !"air.arg_type_name", !"float4"}
!10 = !{!"air.vertex_output", !"generated(own_uv)", !"air.arg_type_name", !"float2"}
!11 = !{i32 0, !"air.vertex_id", !"air.arg_type_name", !"uint"}
!12 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Vertex", !"air.arg_name", !"vertices"}
!13 = !{i32 2, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 8, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"uint2", !"air.arg_name", !"extent"}
!14 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!15 = !{i32 0, !"air.fragment_input", !"generated(own_uv)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float2"}
!16 = !{i32 1, !"air.texture", !"air.location_index", i32 0, i32 1, !"air.sample", !"air.arg_type_name", !"texture2d<half, sample>", !"air.arg_name", !"image"}
!17 = !{i32 2, !"air.sampler", !"air.location_index", i32 2, i32 1, !"air.arg_type_name", !"sampler", !"air.arg_name", !"sampler"}
!18 = !{i32 3, !"air.function_constant", !19, !"air.buffer", !"air.buffer_size", i32 16, !"air.location_index", i32 3, i32 1, !"air.read", !"air.address_space", i32 2, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 16, !"air.arg_type_name", !"float4", !"air.arg_name", !"optional"}
!19 = !{ptr addrspace(2) @presence, !"bool", !"presence"}
