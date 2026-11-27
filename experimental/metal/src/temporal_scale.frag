// SPDX-License-Identifier: MIT
#version 450

layout(set = 0, binding = 0) uniform sampler2D colorInput;
layout(set = 0, binding = 1) uniform sampler2D depthInput;
layout(set = 0, binding = 2) uniform sampler2D motionInput;
layout(set = 0, binding = 3) uniform sampler2D previousColor;
layout(set = 0, binding = 4) uniform sampler2D previousDepth;
layout(set = 0, binding = 5) uniform sampler2D exposureInput;

layout(push_constant) uniform Frame {
    ivec2 content;
    vec2 outputExtent;
    vec2 jitter;
    vec2 motionScale;
    float preExposure;
    uint flags;
} frame;

layout(location = 0) out vec4 outputColor;
layout(location = 1) out vec4 historyColor;
layout(location = 2) out float historyDepth;

void main() {
    vec2 uv = gl_FragCoord.xy / frame.outputExtent;
    vec2 position = clamp(uv * vec2(frame.content) - frame.jitter - vec2(0.5),
                          vec2(-1.0), vec2(frame.content));
    ivec2 base = ivec2(floor(position));
    vec2 fraction = fract(position);
    ivec2 end = frame.content - ivec2(1);
    ivec2 p00 = clamp(base, ivec2(0), end);
    ivec2 p10 = clamp(base + ivec2(1, 0), ivec2(0), end);
    ivec2 p01 = clamp(base + ivec2(0, 1), ivec2(0), end);
    ivec2 p11 = clamp(base + ivec2(1, 1), ivec2(0), end);

    vec4 c00 = texelFetch(colorInput, p00, 0);
    vec4 c10 = texelFetch(colorInput, p10, 0);
    vec4 c01 = texelFetch(colorInput, p01, 0);
    vec4 c11 = texelFetch(colorInput, p11, 0);
    vec4 current = mix(mix(c00, c10, fraction.x), mix(c01, c11, fraction.x), fraction.y);
    current.rgb /= frame.preExposure;

    // Follow the foreground motion around depth edges instead of interpolating
    // unrelated vectors. On a flat surface prefer the nearest sample.
    ivec2 nearest = clamp(ivec2(floor(position + vec2(0.5))), ivec2(0), end);
    float depth = texelFetch(depthInput, nearest, 0).r;
    bool reversed = (frame.flags & 2u) != 0u;
    ivec2 taps[4] = ivec2[4](p00, p10, p01, p11);
    for (int i = 0; i < 4; ++i) {
        float d = texelFetch(depthInput, taps[i], 0).r;
        if (reversed ? d > depth : d < depth) {
            nearest = taps[i];
            depth = d;
        }
    }
    if ((frame.flags & 1u) != 0u) {
        vec2 motion = texelFetch(motionInput, nearest, 0).rg * frame.motionScale;
        vec2 previous = uv + motion / vec2(frame.content);
        // NaNs and infinite vectors fail the bounds checks too.
        if (all(greaterThanEqual(previous, vec2(0.0))) && all(lessThan(previous, vec2(1.0)))) {
            float oldDepth = textureLod(previousDepth, previous, 0.0).r;
            float distance = reversed ? 1.0 - depth : depth;
            float tolerance = 0.005 + 0.02 * clamp(distance, 0.0, 1.0);
            if (abs(oldDepth - depth) <= tolerance) {
                vec3 low = min(min(c00.rgb, c10.rgb), min(c01.rgb, c11.rgb)) / frame.preExposure;
                vec3 high = max(max(c00.rgb, c10.rgb), max(c01.rgb, c11.rgb)) / frame.preExposure;
                vec3 old = textureLod(previousColor, previous, 0.0).rgb;
                // Bound stale color locally. A small allowance above the
                // two-sample box keeps useful history on slowly varying areas.
                vec3 margin = 0.125 * (high - low) + vec3(0.05);
                current.rgb = mix(current.rgb, clamp(old, low - margin, high + margin), 0.75);
            }
        }
    }

    historyColor = vec4(clamp(current.rgb, vec3(-65504.0), vec3(65504.0)), current.a);
    historyDepth = depth;
    float exposure = 1.0;
    if ((frame.flags & 4u) != 0u)
        exposure = texelFetch(exposureInput, ivec2(0), 0).r;
    outputColor = vec4(current.rgb * exposure, current.a);
}
