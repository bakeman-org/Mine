/* SPDX-License-Identifier: MIT
 * Calibrated RGB spaces and conversions over Mine's locked MIT Little CMS.
 * Profiles are generated from public colorimetry, not copied from macOS.
 */
#import <Foundation/Foundation.h>
#import "MineColorInternal.h"
#import <ColorSync/ColorSync.h>
#include <lcms2.h>
#include <math.h>
#include <limits.h>
#include <string.h>

CFStringRef const kCGColorSpaceGenericGray=CFSTR("kCGColorSpaceGenericGray");
CFStringRef const kCGColorSpaceGenericRGB=CFSTR("kCGColorSpaceGenericRGB");
CFStringRef const kCGColorSpaceGenericCMYK=CFSTR("kCGColorSpaceGenericCMYK");
CFStringRef const kCGColorSpaceSRGB=CFSTR("kCGColorSpaceSRGB");
CFStringRef const kCGColorSpaceLinearSRGB=CFSTR("kCGColorSpaceLinearSRGB");
CFStringRef const kCGColorSpaceExtendedSRGB=CFSTR("kCGColorSpaceExtendedSRGB");
CFStringRef const kCGColorSpaceExtendedLinearSRGB=CFSTR("kCGColorSpaceExtendedLinearSRGB");
CFStringRef const kCGColorSpaceDisplayP3=CFSTR("kCGColorSpaceDisplayP3");
CFStringRef const kCGColorSpaceITUR_2020=CFSTR("kCGColorSpaceITUR_2020");
CFStringRef const kCGColorSpaceITUR_709=CFSTR("kCGColorSpaceITUR_709");

@interface MineColorSpace : NSObject {
@public
    CGColorSpaceModel model;
    size_t count;
    CFStringRef name;
    NSData *icc;
    cmsContext context;
    cmsHPROFILE profile;
    BOOL wide, extended;
    unsigned primaries, transfer;
    double gamma;
    MineColorSpace *indexedBase;
    MineColorSpace *patternBase;
    NSData *colorTable;
    NSData *componentRange;
}
@end
@implementation MineColorSpace
- (void)dealloc {
    if(profile)cmsCloseProfile(profile);
    if(context)cmsDeleteContext(context);
    [icc release];
    [indexedBase release];
    [patternBase release];
    [colorTable release];
    [componentRange release];
    [super dealloc];
}
@end
static void colorError(cmsContext context,cmsUInt32Number code,const char *text) {
    (void)context;(void)code;(void)text;
}
static NSData *profileData(cmsHPROFILE profile) {
    cmsUInt32Number length=0;
    if(!profile || !cmsSaveProfileToMem(profile,NULL,&length))return nil;
    NSMutableData *data=[NSMutableData dataWithLength:length];
    if(!cmsSaveProfileToMem(profile,data.mutableBytes,&length))return nil;
    return [[data copy]autorelease];
}
#include "ColorProfiles.inc"
CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void) { return CGColorSpaceCreateWithName(kCGColorSpaceGenericRGB); }
CGColorSpaceRef CGColorSpaceCreateDeviceGray(void) { return CGColorSpaceCreateWithName(kCGColorSpaceGenericGray); }
CGColorSpaceRef CGColorSpaceCreateDeviceCMYK(void) { return CGColorSpaceCreateWithName(kCGColorSpaceGenericCMYK); }
CGColorSpaceRef CGColorSpaceCreatePattern(CGColorSpaceRef baseSpace) {
    if (baseSpace && (![(id)baseSpace isKindOfClass:MineColorSpace.class] ||
        CGColorSpaceGetModel(baseSpace) == kCGColorSpaceModelPattern)) return NULL;
    MineColorSpace *space = [MineColorSpace new];
    space->model = kCGColorSpaceModelPattern;
    space->patternBase = [(MineColorSpace *)baseSpace retain];
    space->count = CGColorSpaceGetNumberOfComponents(baseSpace);
    return (CGColorSpaceRef)space;
}
CGColorSpaceRef mine_cgcolor_pattern_base(CGColorSpaceRef value) {
    return CGColorSpaceGetModel(value) == kCGColorSpaceModelPattern ?
        (CGColorSpaceRef)((MineColorSpace *)value)->patternBase : NULL;
}
bool mine_cgcolor_space_equal(CGColorSpaceRef first, CGColorSpaceRef second) {
    if (first == second) return true;
    if (!first || !second) return false;
    MineColorSpace *a = (MineColorSpace *)first, *b = (MineColorSpace *)second;
    if (a->model != b->model || a->count != b->count || a->extended != b->extended) return false;
    if (a->componentRange!=b->componentRange && ![a->componentRange isEqual:b->componentRange]) return false;
    if (a->model == kCGColorSpaceModelPattern)
        return mine_cgcolor_space_equal((CGColorSpaceRef)a->patternBase, (CGColorSpaceRef)b->patternBase);
    if (a->model == kCGColorSpaceModelIndexed)
        return [a->colorTable isEqual:b->colorTable] &&
            mine_cgcolor_space_equal((CGColorSpaceRef)a->indexedBase, (CGColorSpaceRef)b->indexedBase);
    if (a->name && b->name) return CFEqual(a->name, b->name);
    return a->icc && [a->icc isEqual:b->icc];
}
CGColorSpaceRef CGColorSpaceRetain(CGColorSpaceRef space) { return(CGColorSpaceRef)[(id)space retain]; }
void CGColorSpaceRelease(CGColorSpaceRef space) { [(id)space release]; }
CFTypeID CGColorSpaceGetTypeID(void) { return(CFTypeID)MineColorSpace.class; }
CGColorSpaceModel CGColorSpaceGetModel(CGColorSpaceRef space) { return space?((MineColorSpace *)space)->model:kCGColorSpaceModelUnknown; }
size_t CGColorSpaceGetNumberOfComponents(CGColorSpaceRef space) { return space?((MineColorSpace *)space)->count:0; }
CFStringRef CGColorSpaceGetName(CGColorSpaceRef space) { return space?((MineColorSpace *)space)->name:NULL; }
CFStringRef CGColorSpaceCopyName(CGColorSpaceRef space) { return(CFStringRef)[(id)CGColorSpaceGetName(space)retain]; }
bool CGColorSpaceIsWideGamutRGB(CGColorSpaceRef space) { return space && ((MineColorSpace *)space)->wide; }
CFDataRef CGColorSpaceCopyICCData(CGColorSpaceRef space) { return space?(CFDataRef)[((MineColorSpace *)space)->icc retain]:NULL; }
CGColorSpaceRef CGColorSpaceCreateWithICCData(CFDataRef data) {
    if(![(id)data isKindOfClass:NSData.class] || ![(NSData *)data length] || [(NSData *)data length]>UINT32_MAX)return NULL;
    MineColorSpace *s=[MineColorSpace new];s->icc=[(NSData *)data copy];s->context=cmsCreateContext(NULL,NULL);
    if(s->context) {
        cmsSetLogErrorHandlerTHR(s->context,colorError);
        s->profile=cmsOpenProfileFromMemTHR(s->context,s->icc.bytes,(cmsUInt32Number)s->icc.length);
    }
    if(!s->profile) { [s release];return NULL; }
    cmsColorSpaceSignature signature=cmsGetColorSpace(s->profile);
    if(signature==cmsSigRgbData) { s->model=kCGColorSpaceModelRGB;s->count=3; }
    else if(signature==cmsSigGrayData) { s->model=kCGColorSpaceModelMonochrome;s->count=1; }
    else if(signature==cmsSigCmykData) { s->model=kCGColorSpaceModelCMYK;s->count=4; }
    else { [s release];return NULL; }
    const cmsVideoSignalType *signal=cmsReadTag(s->profile,cmsSigcicpTag);
    if(signal) {
        s->primaries=signal->ColourPrimaries;
        s->transfer=signal->TransferCharacteristics;
    }
    if(s->count==3) {
        const cmsCIEXYZ *r=cmsReadTag(s->profile,cmsSigRedColorantTag),*g=cmsReadTag(s->profile,cmsSigGreenColorantTag),*b=cmsReadTag(s->profile,cmsSigBlueColorantTag);
        if(r && g && b) {
            cmsCIExyY red,green,blue;cmsXYZ2xyY(&red,r);cmsXYZ2xyY(&green,g);cmsXYZ2xyY(&blue,b);
            double area=fabs((green.x-red.x)*(blue.y-red.y)-(blue.x-red.x)*(green.y-red.y));
            /* ICC colorants use D50 PCS. Compare against the same PCS for
             * Mine's calibrated sRGB profile, rather than raw D65 xy values. */
            cmsHPROFILE standard=cmsCreate_sRGBProfileTHR(s->context);
            cmsCIExyY sr,sg,sb;
            if(standard) {
                cmsXYZ2xyY(&sr,cmsReadTag(standard,cmsSigRedColorantTag));
                cmsXYZ2xyY(&sg,cmsReadTag(standard,cmsSigGreenColorantTag));
                cmsXYZ2xyY(&sb,cmsReadTag(standard,cmsSigBlueColorantTag));
                double base=fabs((sg.x-sr.x)*(sb.y-sr.y)-(sb.x-sr.x)*(sg.y-sr.y));
                s->wide=area>base*1.01;
                cmsCloseProfile(standard);
            }
        }
    }
    return(CGColorSpaceRef)s;
}

CGColorSpaceRef CGColorSpaceCreateICCBased(size_t count,const CGFloat *range,CGDataProviderRef provider,
                                           CGColorSpaceRef alternate) {
    if (count!=1 && count!=3 && count!=4) return NULL;
    if (range) for (size_t i=0;i<count;++i)
        if (!isfinite(range[2*i]) || !isfinite(range[2*i+1]) || range[2*i]>range[2*i+1]) return NULL;
    CFDataRef profile=CGDataProviderCopyData(provider);
    CGColorSpaceRef space=profile ? CGColorSpaceCreateWithICCData(profile) : NULL;
    if (profile) CFRelease(profile);
    if (space && CGColorSpaceGetNumberOfComponents(space)==count) {
        if (range) ((MineColorSpace *)space)->componentRange=[[NSData alloc]initWithBytes:range length:2*count*sizeof(*range)];
        return space;
    }
    if (space) CGColorSpaceRelease(space);
    if (alternate && CGColorSpaceGetNumberOfComponents(alternate)==count) return CGColorSpaceRetain(alternate);
    return count==1 ? CGColorSpaceCreateDeviceGray() : count==3 ? CGColorSpaceCreateDeviceRGB() : CGColorSpaceCreateDeviceCMYK();
}

CFStringRef CGColorSpaceCopyICCProfileDescription(CGColorSpaceRef value) {
    if (!value || !((MineColorSpace *)value)->profile) return NULL;
    cmsHPROFILE profile=((MineColorSpace *)value)->profile;
    cmsUInt32Number size=cmsGetProfileInfoUTF8(profile,cmsInfoDescription,"en","US",NULL,0);
    if (!size) return NULL;
    char *bytes=malloc(size);
    if (!bytes) return NULL;
    NSString *description=nil;
    if (cmsGetProfileInfoUTF8(profile,cmsInfoDescription,"en","US",bytes,size))
        description=[[NSString alloc] initWithUTF8String:bytes];
    free(bytes);
    return (CFStringRef)description;
}

/* Unbounded floating-point samples use the signed transfer function and
 * a 3x3 matrix in the ICC D50 profile connection space. */
static BOOL rgbMatrix(cmsHPROFILE profile,double matrix[3][3]) {
    const cmsTagSignature tags[]={cmsSigRedColorantTag,cmsSigGreenColorantTag,cmsSigBlueColorantTag};
    if(!profile)return NO;
    for(int i=0;i<3;i++) {
        const cmsCIEXYZ *v=cmsReadTag(profile,tags[i]);
        if(!v)return NO;
        matrix[0][i]=v->X;matrix[1][i]=v->Y;matrix[2][i]=v->Z;
    }
    return YES;
}
static BOOL floatingCurve(MineColorSpace *space) {
    switch(space->transfer) {
    case 1:case 6:case 7:case 8:case 13:case 14:case 15:return YES;
    case ExplicitGamma:return space->gamma>0;
    default:return NO;
    }
}
static double floatChannel(MineColorSpace *space,double value,BOOL encode) {
    double input=fabs(value),output;
    if(space->transfer==8)return value;
    if(space->transfer==ExplicitGamma)output=pow(input,encode?1/space->gamma:space->gamma);
    else if(space->transfer==13) {
        if(encode)output=input<=.0031308?12.92*input:1.055*pow(input,1/2.4)-.055;
        else output=input<=.04045?input/12.92:pow((input+.055)/1.055,2.4);
    } else {
        double alpha=space->transfer==15?1.0993:space->transfer==7?1.1115:1.099;
        double beta=space->transfer==15?.0181:space->transfer==7?.0228:.018;
        double slope=space->transfer==7?4:4.5;
        if(encode)output=input<beta?input*slope:alpha*pow(input,.45)-(alpha-1);
        else output=input<beta*slope?input/slope:pow((input+alpha-1)/alpha,1/.45);
    }
    return copysign(output,value);
}
static BOOL floatingMatrix(MineColorSpace *src,MineColorSpace *dst,double result[3][3]) {
    if((!src->extended && !dst->extended) || src->count!=3 || dst->count!=3 || !floatingCurve(src) || !floatingCurve(dst))return NO;
    double from[3][3],to[3][3],cof[3][3];
    if(!rgbMatrix(src->profile,from) || !rgbMatrix(dst->profile,to))return NO;
    for(int row=0;row<3;row++)for(int col=0;col<3;col++)
        cof[row][col]=to[(row+1)%3][(col+1)%3]*to[(row+2)%3][(col+2)%3]-
                      to[(row+1)%3][(col+2)%3]*to[(row+2)%3][(col+1)%3];
    double det=to[0][0]*cof[0][0]+to[0][1]*cof[0][1]+to[0][2]*cof[0][2];
    if(fabs(det)<1e-15)return NO;
    for(int row=0;row<3;row++)for(int col=0;col<3;col++)
        result[row][col]=(cof[0][row]*from[0][col]+cof[1][row]*from[1][col]+cof[2][row]*from[2][col])/det;
    return YES;
}

@interface MineColorConversion : NSObject {
@public
    MineColorSpace *source,*destination;
    BOOL unbounded;
    double matrix[3][3];
    CGColorRenderingIntent intent;
    cmsContext context;
    cmsHTRANSFORM doubles,rgba;
}
- (instancetype)initWithSource:(CGColorSpaceRef)src destination:(CGColorSpaceRef)dst intent:(CGColorRenderingIntent)value;
@end
@implementation MineColorConversion
- (instancetype)initWithSource:(CGColorSpaceRef)src destination:(CGColorSpaceRef)dst intent:(CGColorRenderingIntent)value {
    if((self=[super init])) {
        source=[(id)src retain];destination=[(id)dst retain];intent=value;
        if(!source || !destination || (source->count!=1 && source->count!=3) || (destination->count!=1 && destination->count!=3) || !source->profile || !destination->profile || value<0 || value>4) { [self release];return nil; }
        context=cmsCreateContext(NULL,NULL);
        if(context) {
            cmsSetLogErrorHandlerTHR(context,colorError);
            unsigned intents[5]={INTENT_PERCEPTUAL,INTENT_ABSOLUTE_COLORIMETRIC,INTENT_RELATIVE_COLORIMETRIC,INTENT_PERCEPTUAL,INTENT_SATURATION};
            @synchronized(MineColorSpace.class) {
                unbounded=floatingMatrix(source,destination,matrix);
                unsigned input=source->count==3?TYPE_RGB_DBL:TYPE_GRAY_DBL;
                unsigned output=destination->count==3?TYPE_RGB_DBL:TYPE_GRAY_DBL;
                doubles=cmsCreateTransformTHR(context,source->profile,input,destination->profile,output,intents[value],cmsFLAGS_NOCACHE);
                input=source->count==3?TYPE_RGBA_8:(TYPE_GRAY_8|EXTRA_SH(3));
                output=destination->count==3?TYPE_RGBA_8:(TYPE_GRAY_8|EXTRA_SH(3));
                unsigned flags=cmsFLAGS_NOCACHE;
                if(source->count==3 && destination->count==3)flags|=cmsFLAGS_COPY_ALPHA;
                rgba=cmsCreateTransformTHR(context,source->profile,input,destination->profile,output,intents[value],flags);
            }
        }
        if(!doubles || !rgba) { [self release];return nil; }
    }
    return self;
}
- (void)dealloc {
    if(doubles)cmsDeleteTransform(doubles);
    if(rgba)cmsDeleteTransform(rgba);
    if(context)cmsDeleteContext(context);
    [source release];[destination release];[super dealloc];
}
@end
static MineColorConversion *conversion(CGColorSpaceRef src,CGColorSpaceRef dst,CGColorRenderingIntent intent) {
    NSMutableDictionary *thread=NSThread.currentThread.threadDictionary;
    NSString *key=@"org.mine.CoreGraphics.lastColorConversion";
    MineColorConversion *value=thread[key];
    if(value && (void *)value->source==(void *)src && (void *)value->destination==(void *)dst && value->intent==intent)return value;
    value=[[[MineColorConversion alloc]initWithSource:src destination:dst intent:intent]autorelease];
    if(value)thread[key]=value;
    return value;
}
static int numericalEncoding(CGColorSpaceRef ref) {
    CFStringRef name=CGColorSpaceGetName(ref);
    if(name==kCGColorSpaceGenericRGB || name==kCGColorSpaceSRGB || name==kCGColorSpaceExtendedSRGB)return 1;
    if(name==kCGColorSpaceLinearSRGB || name==kCGColorSpaceExtendedLinearSRGB)return 2;
    return 0;
}
static BOOL sameEncoding(CGColorSpaceRef src,CGColorSpaceRef dst) {
    int a=numericalEncoding(src);return src==dst || (a && a==numericalEncoding(dst));
}
CGColorConversionInfoRef mine_cgcolor_create_conversion(CGColorSpaceRef source, CGColorSpaceRef destination,
                                                        CGColorRenderingIntent intent) {
    return (CGColorConversionInfoRef)[[MineColorConversion alloc] initWithSource:source destination:destination intent:intent];
}
CGColorConversionInfoRef CGColorConversionInfoCreate(CGColorSpaceRef src,CGColorSpaceRef dst) {
    return mine_cgcolor_create_conversion(src, dst, kCGRenderingIntentDefault);
}
bool mine_cgcolor_transform_components(CGColorConversionInfoRef info, unsigned inputChannels, const double *input,
                                       unsigned outputChannels, double *output, size_t pixels) {
    MineColorConversion *transform = (MineColorConversion *)info;
    if (!transform || transform->source->count != inputChannels || transform->destination->count != outputChannels ||
        pixels > UINT32_MAX || (pixels && (!input || !output))) return false;
    if (!pixels) return true;
    CGColorSpaceRef source = (CGColorSpaceRef)transform->source, destination = (CGColorSpaceRef)transform->destination;
    if (sameEncoding(source, destination)) {
        memmove(output, input, pixels * inputChannels * sizeof(*output));
        return true;
    }
    if(transform->unbounded) {
        for(size_t pixel=0;pixel<pixels;pixel++) {
            double linear[3];
            for(int i=0;i<3;i++)linear[i]=floatChannel(transform->source,input[pixel*3+i],NO);
            for(int i=0;i<3;i++) {
                const double *row=transform->matrix[i];
                output[pixel*3+i]=floatChannel(transform->destination,row[0]*linear[0]+row[1]*linear[1]+row[2]*linear[2],YES);
            }
        }
        return true;
    }
    int from = numericalEncoding(source), to = numericalEncoding(destination);
    if (from && to) {
        /* Extended sRGB uses the same transfer curve reflected about zero. */
        for (size_t i = 0; i < pixels * inputChannels; i++) {
            double value = fabs(input[i]);
            if (from == 1) value = value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4);
            else value = value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1.0 / 2.4) - 0.055;
            output[i] = copysign(value, input[i]);
        }
    } else cmsDoTransform(transform->doubles, input, output, (cmsUInt32Number)pixels);
    return true;
}
CFTypeID CGColorConversionInfoGetTypeID(void) { return(CFTypeID)MineColorConversion.class; }
bool mine_cgcolor_convert_rgb(CGColorSpaceRef src,CGColorSpaceRef dst,CGColorRenderingIntent intent,const double in[3],double out[3]) {
    if(!src || !dst || !in || !out)return false;
    if(sameEncoding(src,dst)) { for(unsigned i=0;i<3;++i)out[i]=in[CGColorSpaceGetNumberOfComponents(src)==1?0:i];return true; }
    MineColorConversion *value=conversion(src,dst,intent);
    if(!value)return false;
    if(!mine_cgcolor_transform_components((CGColorConversionInfoRef)value,value->source->count,in,
                                          value->destination->count,out,1))return false;
    if(value->destination->count==1)out[1]=out[2]=out[0];
    return true;
}
bool mine_cgcolor_convert_rgba8(CGColorSpaceRef src,CGColorSpaceRef dst,unsigned char *pixels,size_t count) {
    if(!src || !dst || !pixels || count>UINT32_MAX)return false;
    if(sameEncoding(src,dst))return true;
    MineColorConversion *value=conversion(src,dst,kCGRenderingIntentDefault);
    if(!value)return false;
    if(value->source->count==3 && value->destination->count==3)
        cmsDoTransform(value->rgba,pixels,pixels,(cmsUInt32Number)count);
    else for(size_t offset=0;offset<count;offset+=256) {
        size_t n=count-offset<256?count-offset:256;unsigned char alpha[256];
        for(size_t i=0;i<n;++i)alpha[i]=pixels[4*(offset+i)+3];
        cmsDoTransform(value->rgba,pixels+4*offset,pixels+4*offset,(cmsUInt32Number)n);
        for(size_t i=0;i<n;++i) {
            unsigned char *p=pixels+4*(offset+i);p[3]=alpha[i];
            if(value->destination->count==1)p[1]=p[2]=p[0];
        }
    }
    return true;
}
CGColorRef CGColorCreateCopyByMatchingToColorSpace(CGColorSpaceRef dst,CGColorRenderingIntent intent,CGColorRef color,CFDictionaryRef options) {
    if(intent<0 || intent>4)return NULL;
    if(options && CFDictionaryGetCount(options))return NULL;
    if(!color || (CGColorGetNumberOfComponents(color)!=4 && CGColorGetNumberOfComponents(color)!=2))return NULL;
    const CGFloat *components=CGColorGetComponents(color);
    CGFloat result[4];
    if(!mine_cgcolor_convert_rgb(CGColorGetColorSpace(color),dst,intent,components,result))return NULL;
    result[CGColorSpaceGetNumberOfComponents(dst)]=CGColorGetAlpha(color);
    return CGColorCreate(dst,result);
}
