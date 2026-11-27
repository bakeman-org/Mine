// SPDX-License-Identifier: MIT
#version 450
layout(set=0,binding=0) uniform sampler2D sourceImage;
layout(push_constant) uniform Shape { uvec4 dims; float sigma; uint clampEdge; } shape;
layout(location=0) out vec4 color;
void main() {
    ivec2 p=ivec2(gl_FragCoord.xy), size=ivec2(shape.dims.xy);
    int radius=int(ceil(3.0*shape.sigma));
    float sigma=max(0.0001,shape.sigma);
    float exponent=-0.5/(sigma*sigma);
    vec4 sum=vec4(0.0);
    float total=0.0;
    for (int i=-radius;i<=radius;++i) {
#if AXIS == 0
        ivec2 q=p+ivec2(i,0);
#else
        ivec2 q=p+ivec2(0,i);
#endif
        float w=exp(float(i)*float(i)*exponent);
        total+=w;
        if (shape.clampEdge!=0u) q=clamp(q,ivec2(0),size-1);
        if (all(greaterThanEqual(q,ivec2(0))) && all(lessThan(q,size)))
            sum+=texelFetch(sourceImage,q,0)*w;
    }
    color=sum/total;
}
