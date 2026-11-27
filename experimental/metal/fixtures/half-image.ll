; SPDX-License-Identifier: MIT -- own half image/precision and unobserved-lane fixture.
target triple = "air64-apple-macosx15.0.0"
declare <4 x half> @air.read_texture_2d.v4f16(ptr addrspace(1),<2 x i32>,i32,i32)
declare void @air.write_texture_2d.v4f16(ptr addrspace(1),<2 x i32>,<4 x half>,i32,i32)
declare <4 x half> @air.clamp.v4f16(<4 x half>,<4 x half>,<4 x half>)
define void @own_half_image(ptr addrspace(1) %source,ptr addrspace(1) %destination,<3 x i32> %gid){
entry:
 %xy = shufflevector <3 x i32> %gid,<3 x i32> undef,<2 x i32> <i32 0,i32 1>
 %pixel = call <4 x half> @air.read_texture_2d.v4f16(ptr addrspace(1) %source,<2 x i32> %xy,i32 0,i32 1)
 %scaled = fmul <4 x half> %pixel,<half 0.5,half 0.5,half 0.5,half 0.5>
 %shuffle = shufflevector <4 x half> %scaled,<4 x half> undef,<4 x i32> <i32 0,i32 1,i32 2,i32 poison>
 %fixed = insertelement <4 x half> %shuffle,half 1.0,i32 3
 %bounded = call <4 x half> @air.clamp.v4f16(<4 x half> %fixed,<4 x half> zeroinitializer,<4 x half> <half 1.0,half 1.0,half 1.0,half 1.0>)
 call void @air.write_texture_2d.v4f16(ptr addrspace(1) %destination,<2 x i32> %xy,<4 x half> %bounded,i32 0,i32 2)
 ret void
}
!air.kernel = !{!0}
!0 = !{ptr @own_half_image,!1,!2}
!1 = !{}
!2 = !{!3,!4,!5}
!3 = !{i32 0,!"air.texture",!"air.location_index",i32 0,i32 1,!"air.read",!"air.arg_type_name",!"texture2d<half,read>"}
!4 = !{i32 1,!"air.texture",!"air.location_index",i32 1,i32 1,!"air.write",!"air.arg_type_name",!"texture2d<half,write>"}
!5 = !{i32 2,!"air.thread_position_in_grid",!"air.arg_type_name",!"uint3"}
