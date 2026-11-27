// SPDX-License-Identifier: MIT -- separable/non-separable blending and Porter-Duff compositing.
#pragma once
#include <array>
using BlendRGB=std::array<double,3>;
static double luminosity(const BlendRGB &c){return .3*c[0]+.59*c[1]+.11*c[2];}
static double saturation(const BlendRGB &c){auto ends=std::minmax_element(c.begin(),c.end());return *ends.second-*ends.first;}
static BlendRGB setLuminosity(BlendRGB c,double l){
    double delta=l-luminosity(c);
    for(double &x:c)x+=delta;
    auto ends=std::minmax_element(c.begin(),c.end());
    double low=*ends.first,high=*ends.second;
    if(low<0 && l!=low)for(double &x:c)x=l+(x-l)*l/(l-low);
    if(high>1 && high!=l)for(double &x:c)x=l+(x-l)*(1-l)/(high-l);
    return c;
}
static BlendRGB setSaturation(BlendRGB c,double sat){
    auto ends=std::minmax_element(c.begin(),c.end());
    double low=*ends.first,span=*ends.second-low;
    if(!span)return {0,0,0};
    for(double &x:c)x=(x-low)*sat/span;
    return c;
}
static double blendChannel(CGBlendMode mode,double dest,double src){
    switch(mode) {
    case kCGBlendModeMultiply:return dest*src;
    case kCGBlendModeScreen:return dest+src-dest*src;
    case kCGBlendModeOverlay:return dest<=.5?2*dest*src:1-2*(1-src)*(1-dest);
    case kCGBlendModeDarken:return std::min(dest,src);
    case kCGBlendModeLighten:return std::max(dest,src);
    case kCGBlendModeColorDodge:return !dest?0:src==1?1:std::min(1.,dest/(1-src));
    case kCGBlendModeColorBurn:return dest==1?1:!src?0:1-std::min(1.,(1-dest)/src);
    case kCGBlendModeSoftLight:
        if(src<=.5)return dest-(1-2*src)*dest*(1-dest);
        return dest+(2*src-1)*((dest<=.25?((16*dest-12)*dest+4)*dest:std::sqrt(dest))-dest);
    case kCGBlendModeHardLight:return src<=.5?2*dest*src:1-2*(1-src)*(1-dest);
    case kCGBlendModeDifference:return std::abs(dest-src);
    case kCGBlendModeExclusion:return dest+src-2*dest*src;
    default:return src;
    }
}
// Both operands and the result carry associated alpha. Coverage interpolates
// the completed operation, so Copy/Clear preserve the unaffected destination.
static Color blended(Color s,Color d,CGBlendMode mode,double coverage){
    if(mode==kCGBlendModeNormal) {
        double a=1-s.a*coverage;
        return {s.r*coverage+d.r*a,s.g*coverage+d.g*a,s.b*coverage+d.b*a,s.a*coverage+d.a*a};
    }
    double sf=1,df=1-s.a;
    Color out{0,0,0,0};
    if(mode>=kCGBlendModeMultiply && mode<=kCGBlendModeLuminosity) {
        BlendRGB src{s.a?s.r/s.a:0,s.a?s.g/s.a:0,s.a?s.b/s.a:0};
        BlendRGB dst{d.a?d.r/d.a:0,d.a?d.g/d.a:0,d.a?d.b/d.a:0},rgb{};
        switch(mode) {
        case kCGBlendModeHue:rgb=setLuminosity(setSaturation(src,saturation(dst)),luminosity(dst));break;
        case kCGBlendModeSaturation:rgb=setLuminosity(setSaturation(dst,saturation(src)),luminosity(dst));break;
        case kCGBlendModeColor:rgb=setLuminosity(src,luminosity(dst));break;
        case kCGBlendModeLuminosity:rgb=setLuminosity(dst,luminosity(src));break;
        default:for(unsigned i=0;i<3;i++)rgb[i]=blendChannel(mode,dst[i],src[i]);break;
        }
        double overlap=s.a*d.a;
        out={rgb[0]*overlap,rgb[1]*overlap,rgb[2]*overlap,s.a+df*d.a};
        sf=1-d.a;
    } else {
        switch(mode){
        case kCGBlendModeClear:sf=df=0;break;
        case kCGBlendModeCopy:df=0;break;
        case kCGBlendModeSourceIn:sf=d.a;df=0;break;
        case kCGBlendModeSourceOut:sf=1-d.a;df=0;break;
        case kCGBlendModeSourceAtop:sf=d.a;break;
        case kCGBlendModeDestinationOver:sf=1-d.a;df=1;break;
        case kCGBlendModeDestinationIn:sf=0;df=s.a;break;
        case kCGBlendModeDestinationOut:sf=0;break;
        case kCGBlendModeDestinationAtop:sf=1-d.a;df=s.a;break;
        case kCGBlendModeXOR:sf=1-d.a;break;
        case kCGBlendModePlusDarker:case kCGBlendModePlusLighter:{
            double shift=mode==kCGBlendModePlusDarker?-1.:0.;
            auto sum=[shift](double src,double dest){return std::clamp(src+dest+shift,0.,1.);};
            out={sum(s.r,d.r),sum(s.g,d.g),sum(s.b,d.b),sum(s.a,d.a)};
            sf=df=0;break;
        }
        default:break;
        }
        out.a+=sf*s.a+df*d.a;
    }
    out.r+=sf*s.r+df*d.r;out.g+=sf*s.g+df*d.g;out.b+=sf*s.b+df*d.b;
    if(coverage<1)return{coverage*out.r+(1-coverage)*d.r,coverage*out.g+(1-coverage)*d.g,
                         coverage*out.b+(1-coverage)*d.b,coverage*out.a+(1-coverage)*d.a};
    return out;
}
