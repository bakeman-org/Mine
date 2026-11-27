; SPDX-License-Identifier: MIT
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-i64:64-v96:128:128-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"

define void @shared_exchange(ptr addrspace(1) %output, ptr addrspace(2) %base, ptr addrspace(3) %scratch, i32 %lane) {
entry:
  %start = load i32, ptr addrspace(2) %base
  %slot = add i32 %start, %lane
  %address = getelementptr inbounds <3 x float>, ptr addrspace(3) %scratch, i32 %slot
  %number = uitofp i32 %slot to float
  %value = insertelement <3 x float> <float 1.0, float 2.0, float 3.0>, float %number, i32 1
  store <3 x float> %value, ptr addrspace(3) %address, align 16
  call void @air.wg.barrier(i32 2, i32 1)
  %next = add i32 %lane, 1
  %other = and i32 %next, 3
  %peer = add i32 %other, %start
  %peer_address = getelementptr inbounds <3 x float>, ptr addrspace(3) %scratch, i32 %peer
  %even = and i32 %lane, 1
  %pick = icmp eq i32 %even, 0
  %read = select i1 %pick, ptr addrspace(3) %peer_address, ptr addrspace(3) %address
  %v = load <3 x float>, ptr addrspace(3) %read, align 16
  %out = extractelement <3 x float> %v, i32 1
  %dst = getelementptr float, ptr addrspace(1) %output, i32 %lane
  store float %out, ptr addrspace(1) %dst
  ret void
}
declare void @air.wg.barrier(i32,i32)
!air.kernel=!{!0}
!0=!{ptr @shared_exchange,!1,!2}
!1=!{}
!2=!{!3,!4,!5,!6}
!3=!{i32 0,!"air.buffer",!"air.location_index",i32 0,i32 1,!"air.write",!"air.arg_type_size",i32 4,!"air.arg_type_align_size",i32 4,!"air.arg_name",!"result",!"air.arg_type_name",!"float"}
!4=!{i32 1,!"air.buffer",!"air.location_index",i32 1,i32 1,!"air.read",!"air.arg_type_size",i32 4,!"air.arg_type_align_size",i32 4,!"air.arg_name",!"base",!"air.arg_type_name",!"uint"}
!5=!{i32 2,!"air.buffer",!"air.location_index",i32 0,i32 1,!"air.read_write",!"air.address_space",i32 3,!"air.arg_type_size",i32 16,!"air.arg_type_align_size",i32 16,!"air.arg_type_name",!"float3",!"air.arg_name",!"scratch"}
!6=!{i32 3,!"air.thread_position_in_threadgroup",!"air.arg_type_name",!"uint"}
