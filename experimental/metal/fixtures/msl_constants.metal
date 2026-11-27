// SPDX-License-Identifier: MIT -- independent literal/vector-constructor fixture.
#include <metal_stdlib>
using namespace metal;
struct ObjectBlock {
    float amplitude;
    float3 padding;
    float4x4 basis;
};
struct PixelBlock {
    float4 unusedTint;
    float3 padding;
    float unusedIntensity;
};
struct Attributes {
    float4 coordinate [[attribute(0)]];
    float4 paint [[attribute(1)]];
};
struct Placed {
    float4 clip [[position]];
    float4 paint [[user(locn0)]];
};
struct PixelInput {
    float4 paint [[user(locn0)]];
};
struct PixelOutput {
    float4 value [[color(0)]];
};
vertex Placed placeShape(Attributes input [[stage_in]],
                          constant ObjectBlock& object [[buffer(0)]]) {
    Placed placed = {};
    placed.clip = object.basis * input.coordinate;
    placed.paint = 0.5f * input.paint;
    return placed;
}
fragment PixelOutput paintShape(PixelInput input [[stage_in]],
                                  constant PixelBlock& unused [[buffer(0)]]) {
    PixelOutput output = {};
    float factor = 8e-1f;
    factor = factor + 0.25 - 0.25;
    output.value = input.paint * float4(float2(0.5, 1), 0.25, 1) * factor;
    return output;
}
