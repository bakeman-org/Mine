// SPDX-License-Identifier: MIT -- finite, semantics-preserving rectangle sampler lowering.
#pragma once
#include <string>
#include <vector>
namespace mine {
struct RectSampler { std::string name,inverseExtent; };
// The guest's immutable filter selects a lowering variant. Both are exact
// coordinate remaps, not approximations:
//  - rectangle coordinates are texel space, 2D coordinates are normalized, so
//    a 2D lookup at p/extent evaluates the same texel-space position p that the
//    rectangle lookup uses (the spec applies the same -0.5 centre rule to both);
//  - NEAREST is additionally snapped to the centre of the texel the rectangle
//    lookup selects, so an exact texel-border coordinate cannot round to the
//    neighbouring texel through float division.
enum class RectFilter { Linear, Nearest };
struct RectLowering { bool supported=false,changed=false;std::string source,reason;std::vector<RectSampler> samplers; };
// Syntax eligibility only: the Draw adapter must separately require matching
// min/mag filters, edge clamp and live dimensions.
// Global scalar sampler2DRect uniforms + two-argument texture2DRect only.
// Unsupported source is returned byte-identical for the original GL/CPU path.
RectLowering lower_rectangle_shader(const std::string &source,
                                    RectFilter filter = RectFilter::Linear);
}
