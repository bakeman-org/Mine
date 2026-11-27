// SPDX-License-Identifier: MIT -- own half-texel centered full-image bilinear sampling.
#version 450
layout(set=0,binding=0)uniform sampler2D sourceImage;
layout(push_constant)uniform Shape{uvec4 dims;}shape;
layout(location=0)out vec4 outputColor;
void main(){outputColor=texture(sourceImage,gl_FragCoord.xy/vec2(shape.dims.zw));}
