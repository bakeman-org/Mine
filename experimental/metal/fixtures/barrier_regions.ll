; SPDX-License-Identifier: MIT
target datalayout = "e-p:64:64-p1:64:64-p2:64:64-p3:64:64-i64:64-v96:128:128-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"

; Exchange across the group midpoint, then report the logical grid and group geometry.
define void @barrier_regions(ptr addrspace(1) %out, ptr addrspace(3) %shared,
    <2 x i32> %gid, <2 x i32> %group, <2 x i32> %local, <2 x i32> %actual,
    <2 x i32> %requested, <2 x i32> %grid, <2 x i32> %groups, i32 %lane) {
  %gid_x = extractelement <2 x i32> %gid, i32 0
  %gid_y = extractelement <2 x i32> %gid, i32 1
  %group_x = extractelement <2 x i32> %group, i32 0
  %group_y = extractelement <2 x i32> %group, i32 1
  %local_x = extractelement <2 x i32> %local, i32 0
  %local_y = extractelement <2 x i32> %local, i32 1
  %actual_x = extractelement <2 x i32> %actual, i32 0
  %actual_y = extractelement <2 x i32> %actual, i32 1
  %requested_x = extractelement <2 x i32> %requested, i32 0
  %requested_y = extractelement <2 x i32> %requested, i32 1
  %grid_x = extractelement <2 x i32> %grid, i32 0
  %grid_y = extractelement <2 x i32> %grid, i32 1
  %groups_x = extractelement <2 x i32> %groups, i32 0
  %groups_y = extractelement <2 x i32> %groups, i32 1
  %row = mul i32 %gid_y, 32
  %position = add i32 %row, %gid_x
  %slot = getelementptr i32, ptr addrspace(3) %shared, i32 %lane
  store i32 %position, ptr addrspace(3) %slot
  call void @air.wg.barrier(i32 2, i32 1)
  %count = mul i32 %actual_x, %actual_y
  %half = lshr i32 %count, 1
  %distance = add i32 %half, 1
  %next = add i32 %lane, %distance
  %peer_lane = urem i32 %next, %count
  %peer_slot = getelementptr i32, ptr addrspace(3) %shared, i32 %peer_lane
  %peer = load i32, ptr addrspace(3) %peer_slot
  %base = mul i32 %position, 8
  %first = getelementptr i32, ptr addrspace(1) %out, i32 %base
  store i32 %peer, ptr addrspace(1) %first
  %group_high = shl i32 %group_y, 16
  %group_pair = or i32 %group_high, %group_x
  %group_index = add i32 %base, 1
  %group_out = getelementptr i32, ptr addrspace(1) %out, i32 %group_index
  store i32 %group_pair, ptr addrspace(1) %group_out
  %local_high = shl i32 %local_y, 16
  %local_pair = or i32 %local_high, %local_x
  %local_index = add i32 %base, 2
  %local_out = getelementptr i32, ptr addrspace(1) %out, i32 %local_index
  store i32 %local_pair, ptr addrspace(1) %local_out
  %actual_high = shl i32 %actual_y, 16
  %actual_pair = or i32 %actual_high, %actual_x
  %actual_index = add i32 %base, 3
  %actual_out = getelementptr i32, ptr addrspace(1) %out, i32 %actual_index
  store i32 %actual_pair, ptr addrspace(1) %actual_out
  %requested_high = shl i32 %requested_y, 16
  %requested_pair = or i32 %requested_high, %requested_x
  %requested_index = add i32 %base, 4
  %requested_out = getelementptr i32, ptr addrspace(1) %out, i32 %requested_index
  store i32 %requested_pair, ptr addrspace(1) %requested_out
  %grid_high = shl i32 %grid_y, 16
  %grid_pair = or i32 %grid_high, %grid_x
  %grid_index = add i32 %base, 5
  %grid_out = getelementptr i32, ptr addrspace(1) %out, i32 %grid_index
  store i32 %grid_pair, ptr addrspace(1) %grid_out
  %groups_high = shl i32 %groups_y, 16
  %groups_pair = or i32 %groups_high, %groups_x
  %groups_index = add i32 %base, 6
  %groups_out = getelementptr i32, ptr addrspace(1) %out, i32 %groups_index
  store i32 %groups_pair, ptr addrspace(1) %groups_out
  %lane_index = add i32 %base, 7
  %lane_out = getelementptr i32, ptr addrspace(1) %out, i32 %lane_index
  store i32 %lane, ptr addrspace(1) %lane_out
  ret void
}
declare void @air.wg.barrier(i32, i32)

; The GPU writes the dispatch record into private storage at an app-selected offset.
define void @prepare_indirect_groups(ptr addrspace(1) %out, ptr addrspace(2) %requested) {
  %x = load i32, ptr addrspace(2) %requested
  %in_y = getelementptr i32, ptr addrspace(2) %requested, i32 1
  %y = load i32, ptr addrspace(2) %in_y
  %in_z = getelementptr i32, ptr addrspace(2) %requested, i32 2
  %z = load i32, ptr addrspace(2) %in_z
  %out_y = getelementptr i32, ptr addrspace(1) %out, i32 1
  %out_z = getelementptr i32, ptr addrspace(1) %out, i32 2
  store i32 %x, ptr addrspace(1) %out
  store i32 %y, ptr addrspace(1) %out_y
  store i32 %z, ptr addrspace(1) %out_z
  ret void
}

!air.kernel = !{!0,!13}
!0 = !{ptr @barrier_regions, !1, !2}
!1 = !{}
!2 = !{!3,!4,!5,!6,!7,!8,!9,!10,!11,!12}
!3 = !{i32 0,!"air.buffer",!"air.location_index",i32 0,i32 1,!"air.write",!"air.arg_type_size",i32 4,!"air.arg_type_align_size",i32 4,!"air.arg_name",!"result",!"air.arg_type_name",!"uint"}
!4 = !{i32 1,!"air.buffer",!"air.location_index",i32 0,i32 1,!"air.read_write",!"air.address_space",i32 3,!"air.arg_type_size",i32 4,!"air.arg_type_align_size",i32 4,!"air.arg_name",!"scratch",!"air.arg_type_name",!"uint"}
!5 = !{i32 2,!"air.thread_position_in_grid",!"air.arg_type_name",!"uint2"}
!6 = !{i32 3,!"air.threadgroup_position_in_grid",!"air.arg_type_name",!"uint2"}
!7 = !{i32 4,!"air.thread_position_in_threadgroup",!"air.arg_type_name",!"uint2"}
!8 = !{i32 5,!"air.threads_per_threadgroup",!"air.arg_type_name",!"uint2"}
!9 = !{i32 6,!"air.dispatch_threads_per_threadgroup",!"air.arg_type_name",!"uint2"}
!10 = !{i32 7,!"air.threads_per_grid",!"air.arg_type_name",!"uint2"}
!11 = !{i32 8,!"air.threadgroups_per_grid",!"air.arg_type_name",!"uint2"}
!12 = !{i32 9,!"air.thread_index_in_threadgroup",!"air.arg_type_name",!"uint"}
!13 = !{ptr @prepare_indirect_groups,!1,!14}
!14 = !{!15,!16}
!15 = !{i32 0,!"air.buffer",!"air.location_index",i32 0,i32 1,!"air.write",!"air.arg_type_size",i32 4,!"air.arg_type_align_size",i32 4,!"air.arg_name",!"record",!"air.arg_type_name",!"uint"}
!16 = !{i32 1,!"air.buffer",!"air.location_index",i32 1,i32 1,!"air.read",!"air.arg_type_size",i32 4,!"air.arg_type_align_size",i32 4,!"air.arg_name",!"request",!"air.arg_type_name",!"uint"}
