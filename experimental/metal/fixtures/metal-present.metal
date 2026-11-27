// SPDX-License-Identifier: MIT -- independent private Metal graphics fixture.
#include <metal_stdlib>
using namespace metal;
struct VertexInput { float4 point [[attribute(0)]]; };
struct VertexOutput { float4 position [[position]]; float4 pass [[user(locn0)]]; };
struct FragmentInput { float4 pass [[user(locn0)]]; };
struct FragmentOutput { float4 color [[color(0)]]; };
struct ColorBlock { float4 color; };
vertex VertexOutput graphicsVertex(VertexInput input [[stage_in]]) { VertexOutput output = {}; output.position = input.point; output.pass = float4(1); return output; }
fragment FragmentOutput graphicsFragment(FragmentInput input [[stage_in]], constant ColorBlock &block [[buffer(0)]]) { FragmentOutput output = {}; output.color = block.color; return output; }
