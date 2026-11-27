// SPDX-License-Identifier: MIT -- separable three-lobe windowed-sinc, own implementation.
#version 450
layout(set=0,binding=0)uniform sampler2D sourceImage;
layout(push_constant)uniform Shape { uvec4 dims; } shape;
layout(location=0)out vec4 outputColor;
const float pi=3.14159265358979323846;
float weight(float x) {
    x=abs(x);
    if(x<0.00001)return 1.0;
    if(x>=3.0)return 0.0;
    float p=pi*x;
    return (sin(p)/p)*(sin(p/3.0)/(p/3.0));
}
void main() {
    ivec2 destination=ivec2(gl_FragCoord.xy);
#if AXIS == 0
    float ratio=float(shape.dims.x)/float(shape.dims.z);
    float position=(float(destination.x)+0.5)*ratio-0.5;
#else
    float ratio=float(shape.dims.y)/float(shape.dims.w);
    float position=(float(destination.y)+0.5)*ratio-0.5;
#endif
    float filterScale=max(1.0,ratio);
    int first=int(ceil(position-3.0*filterScale));
    int last=int(floor(position+3.0*filterScale));
    precise vec4 sum=vec4(0.0);
    precise float total=0.0;
    // Public admission bounds the scale reduction to 8, so this covers the
    // entire support. The bound prevents an accidental unbounded shader loop.
    for(int i=first;i<=last&&i<first+64;i++) {
        float w=weight((position-float(i))/filterScale);
#if AXIS == 0
        ivec2 samplePosition=ivec2(clamp(i,0,int(shape.dims.x)-1),destination.y);
#else
        ivec2 samplePosition=ivec2(destination.x,clamp(i,0,int(shape.dims.y)-1));
#endif
        sum+=texelFetch(sourceImage,samplePosition,0)*w;
        total+=w;
    }
    outputColor=sum/total;
}
