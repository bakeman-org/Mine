/* SPDX-License-Identifier: MIT -- matrix-shaper ICC profiles for named and video spaces. */
#define SPACE(name) CFStringRef const kCGColorSpace##name=CFSTR("kCGColorSpace" #name)
SPACE(ACESCGLinear);
SPACE(AdobeRGB1998);
SPACE(DCIP3);
SPACE(ExtendedDisplayP3);
SPACE(LinearDisplayP3);
SPACE(ExtendedLinearDisplayP3);
SPACE(ExtendedITUR_2020);
SPACE(LinearITUR_2020);
SPACE(ExtendedLinearITUR_2020);
SPACE(DisplayP3_PQ);
SPACE(DisplayP3_HLG);
SPACE(ITUR_709_PQ);
SPACE(ITUR_709_HLG);
SPACE(ITUR_2100_PQ);
SPACE(ITUR_2100_HLG);
SPACE(ExtendedGray);
SPACE(GenericGrayGamma2_2);
SPACE(GenericRGBLinear);
SPACE(ROMMRGB);
#undef SPACE

/* Codes 1..22 are H.273. Unregistered spaces use private values internally
 * and serialize as unspecified in the ICC cicp tag. */
enum { AdobeRGB=256, ACESAP1, ExplicitGamma, ROMMPrimaries, ROMMTransfer };
typedef struct {
    CFStringRef const *name;
    CGColorSpaceModel model;
    unsigned primaries, transfer;
    double gamma;
    bool extended;
} MineProfileSpec;
#define RGB(name,p,t,g,e) {&kCGColorSpace##name,kCGColorSpaceModelRGB,p,t,g,e}
static const MineProfileSpec profiles[]={
    {&kCGColorSpaceGenericGray,kCGColorSpaceModelMonochrome,1,13,0,false},
    {&kCGColorSpaceExtendedGray,kCGColorSpaceModelMonochrome,1,ExplicitGamma,2.2,true},
    {&kCGColorSpaceGenericGrayGamma2_2,kCGColorSpaceModelMonochrome,1,ExplicitGamma,2.2,false},
    {&kCGColorSpaceGenericCMYK,kCGColorSpaceModelCMYK,0,0,0,false},
    RGB(SRGB,1,13,0,false), RGB(GenericRGB,1,13,0,false),
    RGB(LinearSRGB,1,8,0,false), RGB(GenericRGBLinear,1,8,0,false), RGB(ExtendedSRGB,1,13,0,true),
    RGB(ExtendedLinearSRGB,1,8,0,true), RGB(ITUR_709,1,1,0,false),
    RGB(DisplayP3,12,13,0,false), RGB(ExtendedDisplayP3,12,13,0,true),
    RGB(LinearDisplayP3,12,8,0,false), RGB(ExtendedLinearDisplayP3,12,8,0,true),
    RGB(ITUR_2020,9,15,0,false), RGB(ExtendedITUR_2020,9,15,0,true),
    RGB(LinearITUR_2020,9,8,0,false), RGB(ExtendedLinearITUR_2020,9,8,0,true),
    RGB(ITUR_709_PQ,1,16,0,false), RGB(ITUR_709_HLG,1,18,0,false),
    RGB(DisplayP3_PQ,12,16,0,false), RGB(DisplayP3_HLG,12,18,0,false),
    RGB(ITUR_2100_PQ,9,16,0,false), RGB(ITUR_2100_HLG,9,18,0,false),
    RGB(DCIP3,11,ExplicitGamma,2.6,false), RGB(AdobeRGB1998,AdobeRGB,ExplicitGamma,2.19921875,false),
    RGB(ACESCGLinear,ACESAP1,8,0,true), RGB(ROMMRGB,ROMMPrimaries,ROMMTransfer,1.8,false)
};
#undef RGB
static bool chromaticities(unsigned code,cmsCIExyY *white,cmsCIExyYTRIPLE *rgb) {
    *white=(cmsCIExyY){.3127,.3290,1};
    switch(code) {
    case 1: *rgb=(cmsCIExyYTRIPLE){{.64,.33,1},{.30,.60,1},{.15,.06,1}}; break;
    case 5: *rgb=(cmsCIExyYTRIPLE){{.64,.33,1},{.29,.60,1},{.15,.06,1}}; break;
    case 6: *rgb=(cmsCIExyYTRIPLE){{.63,.34,1},{.31,.595,1},{.155,.07,1}}; break;
    case 9: *rgb=(cmsCIExyYTRIPLE){{.708,.292,1},{.170,.797,1},{.131,.046,1}}; break;
    case 11:
    case 12: *rgb=(cmsCIExyYTRIPLE){{.68,.32,1},{.265,.69,1},{.15,.06,1}};
        if(code==11)*white=(cmsCIExyY){.314,.351,1};
        break;
    case AdobeRGB: *rgb=(cmsCIExyYTRIPLE){{.64,.33,1},{.21,.71,1},{.15,.06,1}}; break;
    case ACESAP1: *white=(cmsCIExyY){.32168,.33767,1};
        *rgb=(cmsCIExyYTRIPLE){{.713,.293,1},{.165,.830,1},{.128,.044,1}}; break;
    case ROMMPrimaries: *white=(cmsCIExyY){.3457,.3585,1}; *rgb=(cmsCIExyYTRIPLE){{.7347,.2653,1},{.1596,.8404,1},{.0366,.0001,1}}; break;
    default:return false;
    }
    return true;
}
static double hdrLinear(unsigned transfer,double code) {
    if(transfer==18) {
        const double a=.17883277,b=1-4*a,c=.5-a*log(4*a);
        return code<=.5 ? code*code/3 : (exp((code-c)/a)+b)/12;
    }
    const double m1=2610.0/16384,m2=2523.0/32,c1=3424.0/4096,c2=2413.0/128,c3=2392.0/128;
    double value=pow(code,1/m2);
    return pow(fmax(value-c1,0)/(c2-c3*value),1/m1);
}
static cmsToneCurve *decodeCurve(cmsContext context,unsigned transfer,double gamma) {
    switch(transfer) {
    case 8:return cmsBuildGamma(context,1.0);
    case ExplicitGamma:return gamma>0 && isfinite(gamma) ? cmsBuildGamma(context,gamma) : NULL;
    case 13: {
        double v[]={2.4,1/1.055,.055/1.055,1/12.92,.04045};
        return cmsBuildParametricToneCurve(context,4,v);
    }
    case 1:case 6:case 7:case 14:case 15:{
        double alpha=transfer==15?1.0993:transfer==7?1.1115:1.099;
        double beta=transfer==15?.0181:transfer==7?.0228:.018;
        double slope=transfer==7?4.0:4.5;
        double v[]={1/.45,1/alpha,(alpha-1)/alpha,1/slope,slope*beta};
        return cmsBuildParametricToneCurve(context,4,v);
    }
    case 16:case 18:{
        cmsFloat32Number samples[4097];
        for(unsigned i=0;i<4097;i++)samples[i]=(float)hdrLinear(transfer,(double)i/4096);
        return cmsBuildTabulatedToneCurveFloat(context,4097,samples);
    }
    case 17:return cmsBuildGamma(context,2.6);
    case ROMMTransfer: {
        double values[]={1.8,1,0,1.0/16,1.0/32};
        return cmsBuildParametricToneCurve(context,4,values);
    }
    default:return NULL;
    }
}
static MineColorSpace *createSpace(const MineProfileSpec *spec) {
    MineColorSpace *s=[MineColorSpace new];
    if(!s)return nil;
    s->model=spec->model;
    s->count=s->model==kCGColorSpaceModelMonochrome?1:s->model==kCGColorSpaceModelCMYK?4:3;
    s->name=spec->name?*spec->name:NULL;
    s->primaries=spec->primaries;s->transfer=spec->transfer;s->extended=spec->extended;s->gamma=spec->gamma;
    s->wide=s->model==kCGColorSpaceModelRGB && (s->primaries==9 || s->primaries==11 || s->primaries==12 ||
                                                s->primaries==AdobeRGB || s->primaries==ACESAP1 ||
                                                s->primaries==ROMMPrimaries);
    if(s->model==kCGColorSpaceModelCMYK)return s;
    cmsCIExyY white;cmsCIExyYTRIPLE primaries;
    s->context=cmsCreateContext(NULL,NULL);
    if(!s->context || !chromaticities(s->primaries,&white,&primaries)){[s release];return nil;}
    cmsSetLogErrorHandlerTHR(s->context,colorError);
    cmsToneCurve *curve=decodeCurve(s->context,s->transfer,spec->gamma);
    if(!curve){[s release];return nil;}
    cmsToneCurve *curves[]={curve,curve,curve};
    s->profile=s->count==1?cmsCreateGrayProfileTHR(s->context,&white,curve):
                           cmsCreateRGBProfileTHR(s->context,&white,&primaries,curves);
    cmsFreeToneCurve(curve);
    if(s->profile && s->count==3) {
        cmsVideoSignalType signal={s->primaries<256?s->primaries:2,s->transfer<256?s->transfer:2,0,1};
        if(!cmsWriteTag(s->profile,cmsSigcicpTag,&signal)){[s release];return nil;}
        if(s->transfer==16) {
            cmsCIEXYZ peak={0,10000,0};
            if(!cmsWriteTag(s->profile,cmsSigLuminanceTag,&peak)){[s release];return nil;}
        }
    }
    s->icc=[profileData(s->profile)retain];
    if(!s->icc){[s release];return nil;}
    return s;
}
CGColorSpaceRef CGColorSpaceCreateWithName(CFStringRef name) {
    static MineColorSpace *cached[sizeof(profiles)/sizeof(profiles[0])];
    for(size_t i=0;i<sizeof(profiles)/sizeof(profiles[0]);i++) {
        if(![(id)name isEqual:(id)*profiles[i].name])continue;
        @synchronized(MineColorSpace.class) {
            if(!cached[i])cached[i]=createSpace(&profiles[i]);
            return (CGColorSpaceRef)[cached[i] retain];
        }
    }
    return NULL;
}
CGColorSpaceRef mine_cgcolor_create_video_space(unsigned p,unsigned t,double gamma) {
    if(!t)t=ExplicitGamma;
    for(size_t i=0;i<sizeof(profiles)/sizeof(profiles[0]);i++) {
        const MineProfileSpec *s=&profiles[i];
        if(s->model==kCGColorSpaceModelRGB && s->primaries==p && s->transfer==t && !s->extended &&
            (t!=ExplicitGamma || s->gamma==gamma))return CGColorSpaceCreateWithName(*s->name);
    }
    MineProfileSpec spec={NULL,kCGColorSpaceModelRGB,p,t,gamma,false};
    return (CGColorSpaceRef)createSpace(&spec);
}
CGColorSpaceRef CGColorSpaceCreateExtended(CGColorSpaceRef ref) {
    MineColorSpace *space=(MineColorSpace *)ref;
    if(!space || space->model!=kCGColorSpaceModelRGB)return NULL;
    if(space->extended)return CGColorSpaceRetain(ref);
    for(size_t i=0;i<sizeof(profiles)/sizeof(profiles[0]);i++) {
        const MineProfileSpec *s=&profiles[i];
        if(s->extended && s->primaries==space->primaries && s->transfer==space->transfer)
            return CGColorSpaceCreateWithName(*s->name);
    }
    CGColorSpaceRef copy=CGColorSpaceCreateWithICCData((CFDataRef)space->icc);
    if(copy) {
        MineColorSpace *s=(MineColorSpace *)copy;
        s->extended=YES;s->primaries=space->primaries;s->transfer=space->transfer;s->gamma=space->gamma;
    }
    return copy;
}
bool CGColorSpaceIsPQBased(CGColorSpaceRef space){return space && ((MineColorSpace *)space)->transfer==16;}
bool CGColorSpaceIsHLGBased(CGColorSpaceRef space){return space && ((MineColorSpace *)space)->transfer==18;}
bool CGColorSpaceUsesITUR_2100TF(CGColorSpaceRef space){return CGColorSpaceIsPQBased(space) || CGColorSpaceIsHLGBased(space);}
bool CGColorSpaceUsesExtendedRange(CGColorSpaceRef space){return space && ((MineColorSpace *)space)->extended;}
CFDataRef CGColorSpaceCopyICCProfile(CGColorSpaceRef space){return CGColorSpaceCopyICCData(space);}
CGColorSpaceRef CGColorSpaceCreateWithICCProfile(CFDataRef data){return CGColorSpaceCreateWithICCData(data);}
CGColorSpaceRef CGColorSpaceCreateWithColorSyncProfile(ColorSyncProfileRef profile,CFDictionaryRef options) {
    if(!profile || (options && CFDictionaryGetCount(options)))return NULL;
    CFDataRef data=ColorSyncProfileCopyData(profile,NULL);
    CGColorSpaceRef result=CGColorSpaceCreateWithICCData(data);
    if(data)CFRelease(data);
    return result;
}
CGColorSpaceRef CGColorSpaceCreateIndexed(CGColorSpaceRef ref,size_t last,const unsigned char *table) {
    MineColorSpace *base=(MineColorSpace *)ref;
    if(!base || !table || last>255 || !base->count || base->model==kCGColorSpaceModelIndexed ||
        base->model==kCGColorSpaceModelPattern)return NULL;
    MineColorSpace *space=[MineColorSpace new];
    if(!space)return NULL;
    space->model=kCGColorSpaceModelIndexed;space->count=1;space->indexedBase=[base retain];
    space->colorTable=[[NSData alloc]initWithBytes:table length:(last+1)*base->count];
    if(!space->colorTable){[space release];return NULL;}
    return (CGColorSpaceRef)space;
}
CGColorSpaceRef CGColorSpaceGetBaseColorSpace(CGColorSpaceRef ref) {
    return ref?(CGColorSpaceRef)((MineColorSpace *)ref)->indexedBase:NULL;
}
size_t CGColorSpaceGetColorTableCount(CGColorSpaceRef ref) {
    MineColorSpace *s=(MineColorSpace *)ref;
    return s && s->indexedBase?s->colorTable.length/s->indexedBase->count:0;
}
void CGColorSpaceGetColorTable(CGColorSpaceRef ref,unsigned char *table) {
    if(ref && table) {
        NSData *data=((MineColorSpace *)ref)->colorTable;
        if(data.length)memcpy(table,data.bytes,data.length);
    }
}
