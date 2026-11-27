; SPDX-License-Identifier: MIT -- independently authored AIR arithmetic fixture.
target datalayout = "e-p:64:64-p1:64:64-i64:64-n8:16:32:64"
target triple = "air64-apple-macosx15.0.0"
declare float @air.fast_fmod.f32(float, float)
declare float @air.fast_fabs.f32(float)
declare float @air.fast_clamp.f32(float, float, float)
declare <4 x float> @air.fast_fabs.v4f32(<4 x float>)
declare <4 x float> @air.fast_clamp.v4f32(<4 x float>, <4 x float>, <4 x float>)
declare float @air.convert.f.f32.u.i32(i32)
declare i32 @air.convert.u.i32.f.f32(float)
declare <4 x i32> @air.convert.s.v4i32.f.v4f32(<4 x float>)

define void @own_intrinsics(ptr addrspace(1) %in_u, ptr addrspace(1) %out_u, ptr addrspace(1) %in_f, ptr addrspace(1) %out_f, ptr addrspace(1) %limit, <3 x i32> %gid) {
entry:
  %x = extractelement <3 x i32> %gid, i32 0
  %n = load i32, ptr addrspace(1) %limit, align 4
  %inside = icmp ult i32 %x, %n
  br i1 %inside, label %work, label %exit
work:
  %ip = getelementptr i32, ptr addrspace(1) %in_u, i32 %x
  %a = load i32, ptr addrspace(1) %ip, align 4
  %fp = getelementptr float, ptr addrspace(1) %in_f, i32 %x
  %f = load float, ptr addrspace(1) %fp, align 4
  %count = and i32 %a, 31
  %left = shl i32 %a, %count
  %right = lshr i32 %a, %count
  %aright = ashr i32 %a, %count
  %signed_negative = icmp slt i32 %a, 0
  %checked_aright = select i1 %signed_negative, i32 %aright, i32 %right
  %signed = fptosi float %f to i32
  %absolute = call float @air.fast_fabs.f32(float %f)
  %unsigned = fptoui float %absolute to i32
  %nonnegative = fcmp oge float %f, 0.000000e+00
  %selected = select i1 %nonnegative, i32 %unsigned, i32 99
  %unordered = fcmp uno float 0x7FF8000000000000, %f
  %ordered = fcmp ord float %f, 0x7FF8000000000000
  %nancheck = xor i1 %unordered, %ordered
  %checked_selected = select i1 %nancheck, i32 %selected, i32 777
  %v0 = insertelement <4 x float> undef, float %f, i32 0
  %f1 = fadd float %f, 1.500000e+00
  %v1 = insertelement <4 x float> %v0, float %f1, i32 1
  %v2 = insertelement <4 x float> %v1, float -2.500000e+00, i32 2
  %v3 = insertelement <4 x float> %v2, float 0.000000e+00, i32 3
  %converted = call <4 x i32> @air.convert.s.v4i32.f.v4f32(<4 x float> %v3)
  %halves = sdiv <4 x i32> %converted, <i32 2, i32 2, i32 2, i32 2>
  %permuted = shufflevector <4 x i32> %halves, <4 x i32> %halves, <4 x i32> <i32 2, i32 0, i32 1, i32 3>
  %iv0 = extractelement <4 x i32> %permuted, i32 0
  %iv1 = extractelement <4 x i32> %permuted, i32 1
  %iv2 = extractelement <4 x i32> %permuted, i32 2
  %iv3 = extractelement <4 x i32> %permuted, i32 3
  %base = mul i32 %x, 10
  %u0 = getelementptr i32, ptr addrspace(1) %out_u, i32 %base
  store i32 %left, ptr addrspace(1) %u0, align 4
  %b1 = add i32 %base, 1
  %u1 = getelementptr i32, ptr addrspace(1) %out_u, i32 %b1
  store i32 %right, ptr addrspace(1) %u1, align 4
  %b2 = add i32 %base, 2
  %u2 = getelementptr i32, ptr addrspace(1) %out_u, i32 %b2
  store i32 %checked_aright, ptr addrspace(1) %u2, align 4
  %b3 = add i32 %base, 3
  %u3 = getelementptr i32, ptr addrspace(1) %out_u, i32 %b3
  store i32 %signed, ptr addrspace(1) %u3, align 4
  %b4 = add i32 %base, 4
  %u4 = getelementptr i32, ptr addrspace(1) %out_u, i32 %b4
  store i32 %iv0, ptr addrspace(1) %u4, align 4
  %b5 = add i32 %base, 5
  %u5 = getelementptr i32, ptr addrspace(1) %out_u, i32 %b5
  store i32 %iv1, ptr addrspace(1) %u5, align 4
  %b6 = add i32 %base, 6
  %u6 = getelementptr i32, ptr addrspace(1) %out_u, i32 %b6
  store i32 %iv2, ptr addrspace(1) %u6, align 4
  %b7 = add i32 %base, 7
  %u7 = getelementptr i32, ptr addrspace(1) %out_u, i32 %b7
  store i32 %iv3, ptr addrspace(1) %u7, align 4
  %b8 = add i32 %base, 8
  %u8 = getelementptr i32, ptr addrspace(1) %out_u, i32 %b8
  store i32 %checked_selected, ptr addrspace(1) %u8, align 4
  %byteLeft = trunc i32 %a to i8
  %nextByte = lshr i32 %a, 8
  %byteRight = trunc i32 %nextByte to i8
  %unsignedGreater = icmp ugt i8 %byteLeft, %byteRight
  %signedGreater = icmp sgt i8 %byteLeft, %byteRight
  %equalBytes = icmp eq i8 %byteLeft, %byteRight
  %uBit = select i1 %unsignedGreater, i32 1, i32 0
  %sBit = select i1 %signedGreater, i32 2, i32 0
  %eqBit = select i1 %equalBytes, i32 4, i32 0
  %greaterBits = or i32 %uBit, %sBit
  %compareBits = or i32 %greaterBits, %eqBit
  %index9 = add i32 %base, 9
  %u9 = getelementptr i32, ptr addrspace(1) %out_u, i32 %index9
  store i32 %compareBits, ptr addrspace(1) %u9, align 4
  %remainder = call float @air.fast_fmod.f32(float %f, float -3.250000e+00)
  %rem = frem float %f, 2.500000e+00
  %uf = call float @air.convert.f.f32.u.i32(i32 %a)
  %sf = sitofp i32 %a to float
  %unsigned_again = call i32 @air.convert.u.i32.f.f32(float %absolute)
  %unsigned_float = uitofp i32 %unsigned_again to float
  %negated = fneg float %unsigned_float
  %positive_again = fneg float %negated
  %clamped = call float @air.fast_clamp.f32(float %f, float -4.000000e+00, float 6.000000e+00)
  %absvec = call <4 x float> @air.fast_fabs.v4f32(<4 x float> %v3)
  %components_nonnegative = fcmp uge <4 x float> %v3, zeroinitializer
  %checked_absvec = select <4 x i1> %components_nonnegative, <4 x float> %v3, <4 x float> %absvec
  %clampvec = call <4 x float> @air.fast_clamp.v4f32(<4 x float> %checked_absvec, <4 x float> <float 2.500000e-01, float 2.500000e-01, float 2.500000e-01, float 2.500000e-01>, <4 x float> <float 3.000000e+00, float 3.000000e+00, float 3.000000e+00, float 3.000000e+00>)
  %fv0 = extractelement <4 x float> %clampvec, i32 0
  %fv1 = extractelement <4 x float> %clampvec, i32 1
  %fv2 = extractelement <4 x float> %clampvec, i32 2
  %fv3 = extractelement <4 x float> %clampvec, i32 3
  %fbase = mul i32 %x, 10
  %o0 = getelementptr float, ptr addrspace(1) %out_f, i32 %fbase
  store float %remainder, ptr addrspace(1) %o0, align 4
  %fb1 = add i32 %fbase, 1
  %o1 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb1
  store float %rem, ptr addrspace(1) %o1, align 4
  %fb2 = add i32 %fbase, 2
  %o2 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb2
  store float %uf, ptr addrspace(1) %o2, align 4
  %fb3 = add i32 %fbase, 3
  %o3 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb3
  store float %sf, ptr addrspace(1) %o3, align 4
  %fb4 = add i32 %fbase, 4
  %o4 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb4
  store float %positive_again, ptr addrspace(1) %o4, align 4
  %fb5 = add i32 %fbase, 5
  %o5 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb5
  store float %clamped, ptr addrspace(1) %o5, align 4
  %fb6 = add i32 %fbase, 6
  %o6 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb6
  store float %fv0, ptr addrspace(1) %o6, align 4
  %fb7 = add i32 %fbase, 7
  %o7 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb7
  store float %fv1, ptr addrspace(1) %o7, align 4
  %fb8 = add i32 %fbase, 8
  %o8 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb8
  store float %fv2, ptr addrspace(1) %o8, align 4
  %fb9 = add i32 %fbase, 9
  %o9 = getelementptr float, ptr addrspace(1) %out_f, i32 %fb9
  store float %fv3, ptr addrspace(1) %o9, align 4
  br label %exit
exit:
  ret void
}
!air.kernel = !{!0}
!0 = !{ptr @own_intrinsics, !1, !2}
!1 = !{}
!2 = !{!3, !4, !5, !6, !7, !8}
!3 = !{i32 0, !"air.buffer", !"air.location_index", i32 0, i32 1, !"air.read", !"air.arg_name", !"in_u"}
!4 = !{i32 1, !"air.buffer", !"air.location_index", i32 1, i32 1, !"air.write", !"air.arg_name", !"out_u"}
!5 = !{i32 2, !"air.buffer", !"air.location_index", i32 2, i32 1, !"air.read", !"air.arg_name", !"in_f"}
!6 = !{i32 3, !"air.buffer", !"air.location_index", i32 3, i32 1, !"air.write", !"air.arg_name", !"out_f"}
!7 = !{i32 4, !"air.buffer", !"air.location_index", i32 4, i32 1, !"air.read", !"air.arg_name", !"limit"}
!8 = !{i32 5, !"air.thread_position_in_grid", !"air.arg_type_name", !"uint3", !"air.arg_name", !"gid"}
