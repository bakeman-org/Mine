// SPDX-License-Identifier: MIT -- authored input, no application shader body.
#include <metal_stdlib>
using namespace metal;
struct SceneValues {
    float amplitude;
    float3 unusedPadding;
    float4x4 objectToClip;
};
struct PaintValues {
    float4 multiplier;
    float3 unusedPadding;
    float intensity;
};
struct VertexAttributes {
    float4 coordinate [[attribute(0)]];
    float4 vertexPaint [[attribute(1)]];
};
struct VertexResult {
    float4 clipCoordinate [[position]];
    float4 interpolatedPaint [[user(locn0)]];
};
struct FragmentAttributes {
    float4 interpolatedPaint [[user(locn0)]];
};
struct FragmentResult {
    float4 pixel [[color(0)]];
};
vertex VertexResult placeShape(VertexAttributes attrs [[stage_in]],
                                constant SceneValues& scene [[buffer(0)]]) {
    VertexResult result = {};
    result.clipCoordinate = scene.objectToClip * attrs.coordinate;
    result.interpolatedPaint = attrs.vertexPaint * scene.amplitude;
    return result;
}
fragment FragmentResult paintShape(FragmentAttributes attrs [[stage_in]],
                                    constant PaintValues& paint [[buffer(0)]]) {
    FragmentResult result = {};
    result.pixel = (attrs.interpolatedPaint * paint.multiplier) * paint.intensity;
    return result;
}
