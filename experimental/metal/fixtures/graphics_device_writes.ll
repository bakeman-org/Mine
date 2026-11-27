; SPDX-License-Identifier: MIT -- authored graphics storage writes and GPU consumer.
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-v16:16-v24:32-v32:32-v48:64-v96:128-v192:256-v256:256-v512:512-v1024:1024-n8:16:32"
target triple = "air64-apple-macosx15.0.0"

%Record = type { i32, i32, <2 x float> }

declare i32 @air.atomic.global.add.u.i32(ptr addrspace(1), i32, i32, i32, i1)
declare i32 @air.convert.u.i32.f.f32(float)

define <{ <4 x float>, float }> @storage_write_vertex(i32 %vertex, ptr addrspace(1) %records) {
  %label = add i32 %vertex, 100
  %label_ptr = getelementptr inbounds %Record, ptr addrspace(1) %records, i32 %vertex, i32 0
  store i32 %label, ptr addrspace(1) %label_ptr, align 4
  %counter_ptr = getelementptr inbounds %Record, ptr addrspace(1) %records, i32 %vertex, i32 1
  %increment = add i32 %vertex, 7
  %prior = call i32 @air.atomic.global.add.u.i32(ptr addrspace(1) %counter_ptr, i32 %increment, i32 0, i32 2, i1 true)
  %vector_ptr = getelementptr inbounds %Record, ptr addrspace(1) %records, i32 %vertex, i32 2
  store <2 x float> <float 0.25, float 0.5>, ptr addrspace(1) %vector_ptr, align 8
  %expected = icmp eq i32 %prior, 0
  %left = icmp eq i32 %vertex, 0
  %x = select i1 %left, float -0.484375, float 0.515625
  %point = insertelement <4 x float> <float 0.0, float 0x3F95555560000000, float 0.0, float 1.0>, float %x, i32 0
  %mode = select i1 %left, float 0.0, float 1.0
  %attribute = select i1 %expected, float %mode, float 4.0
  %partial = insertvalue <{ <4 x float>, float }> undef, <4 x float> %point, 0
  %result = insertvalue <{ <4 x float>, float }> %partial, float %attribute, 1
  ret <{ <4 x float>, float }> %result
}

define <4 x float> @storage_write_fragment(float %mode, ptr addrspace(1) %packed, ptr addrspace(1) %atomic) {
  %right = fcmp oeq float %mode, 1.0
  %index = zext i1 %right to i32
  %stamp = select i1 %right, i8 -109, i8 37
  %stamp_ptr = getelementptr inbounds i8, ptr addrspace(1) %packed, i32 %index
  store i8 %stamp, ptr addrspace(1) %stamp_ptr, align 1
  %half_index = add i32 %index, 1
  %half_ptr = getelementptr inbounds half, ptr addrspace(1) %packed, i32 %half_index
  %shade = select i1 %right, half 0.75, half 1.5
  store half %shade, ptr addrspace(1) %half_ptr, align 1
  %atom_ptr = getelementptr inbounds i32, ptr addrspace(1) %atomic, i32 %index
  %stamp32 = add i32 %index, 11
  %exchange = cmpxchg ptr addrspace(1) %atom_ptr, i32 0, i32 %stamp32 monotonic monotonic, align 4
  %old = extractvalue { i32, i1 } %exchange, 0
  %ok = extractvalue { i32, i1 } %exchange, 1
  %prior = atomicrmw add ptr addrspace(1) %atom_ptr, i32 2 monotonic, align 4
  %matches = icmp eq i32 %prior, %stamp32
  %was_zero = icmp eq i32 %old, 0
  %expected = and i1 %matches, %was_zero
  %worked = and i1 %ok, %expected
  %alpha = select i1 %worked, float 1.0, float 0.0
  %red = select i1 %right, float 0.75, float 0.25
  %partial = insertelement <4 x float> <float 0.0, float 0.5, float 0.0, float 0.0>, float %red, i32 0
  %result = insertelement <4 x float> %partial, float %alpha, i32 3
  ret <4 x float> %result
}

define void @copy_written_words(ptr addrspace(1) %input, ptr addrspace(1) %output, i32 %index) {
  %source = getelementptr inbounds i32, ptr addrspace(1) %input, i32 %index
  %destination = getelementptr inbounds i32, ptr addrspace(1) %output, i32 %index
  %word = load i32, ptr addrspace(1) %source, align 4
  store i32 %word, ptr addrspace(1) %destination, align 4
  ret void
}

!air.version = !{!0}
!air.compile_options = !{!1}
!air.vertex = !{!2}
!air.fragment = !{!3}
!air.kernel = !{!4}
!0 = !{i32 2, i32 6, i32 0}
!1 = !{!"air.compile.denorms_disable"}
!2 = !{ptr @storage_write_vertex, !5, !6}
!3 = !{ptr @storage_write_fragment, !7, !8}
!4 = !{ptr @copy_written_words, !9, !10}
!5 = !{!11, !12}
!6 = !{!13, !14}
!7 = !{!15}
!8 = !{!16, !17, !18}
!9 = !{}
!10 = !{!19, !20, !21}
!11 = !{!"air.position", !"air.arg_type_name", !"float4"}
!12 = !{!"air.vertex_output", !"generated(write_mode)", !"air.arg_type_name", !"float"}
!13 = !{i32 0, !"air.vertex_id", !"air.arg_type_name", !"uint"}
!14 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 16, !"air.arg_type_align_size", i32 8, !"air.arg_type_name", !"Record"}
!15 = !{!"air.render_target", i32 0, i32 0, !"air.arg_type_name", !"float4"}
!16 = !{i32 0, !"air.fragment_input", !"generated(write_mode)", !"air.center", !"air.perspective", !"air.arg_type_name", !"float"}
!17 = !{i32 1, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 1, !"air.arg_type_align_size", i32 1, !"air.arg_type_name", !"uchar"}
!18 = !{i32 2, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.read_write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_align_size", i32 4, !"air.arg_type_name", !"uint"}
!19 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_name", !"uint"}
!20 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.address_space", i32 1, !"air.arg_type_size", i32 4, !"air.arg_type_name", !"uint"}
!21 = !{i32 2, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint", !"air.arg_name", !"index"}
