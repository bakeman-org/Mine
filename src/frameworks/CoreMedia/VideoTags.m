/* SPDX-License-Identifier: MIT -- MV-HEVC layer and eye metadata in ISO HEVC configuration records. */
#import <CoreMedia/CMTag.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#include <stdlib.h>
#include <string.h>

typedef struct { const uint8_t *bytes; size_t bit, end; bool ok; } Bits;
static unsigned readBits(Bits *r, unsigned n) {
    if (!r->ok || n > 32 || n > r->end-r->bit) { r->ok=false; return 0; }
    unsigned value = 0;
    while (n--) { value = (value<<1) | ((r->bytes[r->bit/8] >> (7-(r->bit%8))) & 1); r->bit++; }
    return value;
}
static void skip(Bits *r, size_t n) {
    if (n > r->end-r->bit) r->ok=false;
    else r->bit += n;
}
static unsigned ue(Bits *r) {
    unsigned zeros=0;
    while (r->ok && !readBits(r,1)) {
        if (++zeros>31) { r->ok=false; return 0; }
    }
    return r->ok ? ((1u<<zeros)-1) + readBits(r,zeros) : 0;
}
static void profileTierLevel(Bits *r, bool profile, unsigned sublayers) {
    skip(r,profile?96:8);
    bool hasProfile[7]={0},hasLevel[7]={0};
    for (unsigned i=0;i<sublayers;i++) { hasProfile[i]=readBits(r,1); hasLevel[i]=readBits(r,1); }
    if (sublayers) skip(r,2*(8-sublayers));
    for (unsigned i=0;i<sublayers;i++) skip(r,(hasProfile[i]?88:0)+(hasLevel[i]?8:0));
}
typedef struct { bool nal,vcl,subPicture; } HRD;
static void skipHRD(Bits *r, bool common, unsigned sublayers, HRD *hrd) {
    if (common) {
        hrd->nal=readBits(r,1); hrd->vcl=readBits(r,1); hrd->subPicture=false;
        if (hrd->nal || hrd->vcl) {
            hrd->subPicture=readBits(r,1);
            if (hrd->subPicture) skip(r,19);
            skip(r,23+(hrd->subPicture?4:0));
        }
    }
    for (unsigned i=0;i<=sublayers && r->ok;i++) {
        bool fixed=readBits(r,1) || readBits(r,1), lowDelay=false;
        if (fixed) ue(r); else lowDelay=readBits(r,1);
        unsigned cpbs=lowDelay?1:ue(r)+1;
        if (cpbs>32) { r->ok=false; return; }
        for (unsigned type=0;type<(unsigned)hrd->nal+(unsigned)hrd->vcl;type++)
            for (unsigned j=0;j<cpbs;j++) {
                ue(r); ue(r);
                if (hrd->subPicture) { ue(r); ue(r); }
                skip(r,1);
            }
    }
}
typedef struct {
    unsigned count;
    uint8_t layers[64];
    uint16_t views[64];
    unsigned left, right;
    bool haveEyeMapping, explicitViewIDs;
} MultiView;

static bool parseVPS(Bits *bits, MultiView *out) {
    skip(bits,4); /* vps_video_parameter_set_id */
    bool baseInternal=readBits(bits,1);
    skip(bits,1);
    unsigned layers=readBits(bits,6)+1, sublayers=readBits(bits,3);
    skip(bits,1);
    if (readBits(bits,16)!=0xffff || sublayers>6) return false;
    if (layers<2) return bits->ok;
    profileTierLevel(bits,true,sublayers);
    unsigned first=readBits(bits,1)?0:sublayers;
    for (unsigned i=first;i<=sublayers;i++) { ue(bits); ue(bits); ue(bits); }
    unsigned maxLayer=readBits(bits,6), sets=ue(bits);
    if (sets>=1024) return false;
    skip(bits,(size_t)sets*(maxLayer+1));
    if (readBits(bits,1)) {
        skip(bits,64);
        if (readBits(bits,1)) ue(bits);
        unsigned numHRD=ue(bits);
        if (numHRD>sets+1) return false;
        HRD hrd={0};
        for (unsigned i=0;i<numHRD && bits->ok;i++) {
            if (ue(bits)>sets) return false;
            bool common=!i || readBits(bits,1);
            skipHRD(bits,common,sublayers,&hrd);
        }
    }
    if (!readBits(bits,1)) return bits->ok;
    skip(bits,(8-bits->bit%8)%8);
    if (baseInternal) profileTierLevel(bits,false,sublayers);
    bool splitting=readBits(bits,1);
    unsigned types=0,viewDimension=16;
    for (unsigned i=0;i<16;i++) if (readBits(bits,1)) {
        if (i==1) viewDimension=types; /* multiview scalability dimension */
        types++;
    }
    if (!bits->ok || !types) return false;
    if (viewDimension==16) return true;
    unsigned lengths[16]={0},usedBits=0;
    for (unsigned i=0;i<types-(unsigned)splitting;i++) {
        lengths[i]=readBits(bits,3)+1; usedBits+=lengths[i];
    }
    if (splitting) {
        if (usedBits>=6) return false;
        lengths[types-1]=6-usedBits;
    }
    bool explicitLayerIDs=readBits(bits,1);
    uint8_t layerID[64]={0},order[64]={0};
    unsigned numViews=1;
    for (unsigned i=1;i<layers;i++) {
        layerID[i]=explicitLayerIDs?readBits(bits,6):i;
        if (layerID[i]<=layerID[i-1]) return false;
        unsigned shift=0;
        for (unsigned dimension=0;dimension<types;dimension++) {
            unsigned value=splitting ? ((layerID[i]>>shift) & ((1u<<lengths[dimension])-1)) : readBits(bits,lengths[dimension]);
            if (dimension==viewDimension) order[i]=value;
            shift+=lengths[dimension];
        }
        if (order[i]!=order[i-1]) numViews++;
    }
    unsigned idBits=readBits(bits,4);
    uint16_t viewIDs[64]={0};
    for (unsigned i=0;i<numViews;i++) viewIDs[i]=idBits?readBits(bits,idBits):0;
    if (!bits->ok || numViews<2) return bits->ok;
    if (out->count && (out->count!=layers || out->explicitViewIDs!=(idBits!=0))) return false;
    for (unsigned i=0;i<layers;i++) {
        if (order[i]>=numViews) return false;
        unsigned view=viewIDs[order[i]];
        if (out->count && (out->layers[i]!=layerID[i] || out->views[i]!=view)) return false;
        out->layers[i]=layerID[i]; out->views[i]=view;
    }
    out->count=layers; out->explicitViewIDs=idBits!=0; return true;
}

static bool referenceDisplays(const uint8_t *bytes, size_t length, MultiView *out) {
    Bits bits={bytes,0,length*8,true};
    unsigned widthPrecision=ue(&bits);
    bool hasDistance=readBits(&bits,1);
    unsigned distancePrecision=hasDistance?ue(&bits):0, displays=ue(&bits);
    if (widthPrecision>31 || distancePrecision>31 || displays>=32) return false;
    unsigned firstLeft=0,firstRight=0;
    for (unsigned i=0;i<=displays && bits.ok;i++) {
        unsigned left=ue(&bits),right=ue(&bits);
        if (left>UINT16_MAX || right>UINT16_MAX || left==right) return false;
        if (!i) { firstLeft=left;firstRight=right; }
        for (unsigned index=0;index<1+(unsigned)hasDistance;index++) {
            unsigned exponent=readBits(&bits,6), precision=index?distancePrecision:widthPrecision;
            if (exponent==63) return false;
            int mantissa=exponent ? (int)exponent+(int)precision-31 : (int)precision-30;
            if (mantissa>0) skip(&bits,(unsigned)mantissa);
        }
        if (readBits(&bits,1)) skip(&bits,10);
    }
    skip(&bits,1); /* three_dimensional_reference_displays_extension_flag */
    if (!bits.ok) return false;
    out->left=firstLeft; out->right=firstRight; out->haveEyeMapping=true;
    return true;
}
static bool sumBytes(const uint8_t *p,size_t n,size_t *at,unsigned *value) {
    *value=0;
    while (*at<n) {
        unsigned b=p[(*at)++]; *value+=b;
        if (b!=255) return true;
    }
    return false;
}
static bool parseSEI(const uint8_t *p,size_t n,MultiView *out) {
    size_t at=0;
    while (at<n) {
        if (n-at==1 && p[at]==0x80) break;
        unsigned type,length;
        if (!sumBytes(p,n,&at,&type) || !sumBytes(p,n,&at,&length) || length>n-at) return false;
        if (type==176 && !referenceDisplays(p+at,length,out)) return false;
        at+=length;
    }
    return true;
}

/* hvcC stores complete NAL units, including emulation prevention bytes. */
static OSStatus readMetadata(const uint8_t *p,size_t n,MultiView *out) {
    if (n<23 || p[0]!=1) return kCMFormatDescriptionError_InvalidParameter;
    size_t at=23;
    for (unsigned a=0;a<p[22];a++) {
        if (n-at<3) return kCMFormatDescriptionError_InvalidParameter;
        unsigned type=p[at]&63, count=(p[at+1]<<8)|p[at+2]; at+=3;
        for (unsigned i=0;i<count;i++) {
            if (n-at<2) return kCMFormatDescriptionError_InvalidParameter;
            size_t size=(p[at]<<8)|p[at+1];at+=2;
            if (size<2 || size>n-at || ((p[at]>>1)&63)!=type || !(p[at+1]&7)) return kCMFormatDescriptionError_InvalidParameter;
            if (type==32 || type==39 || type==40) {
                uint8_t *rbsp=malloc(size);
                if (!rbsp) return kCMFormatDescriptionError_AllocationFailed;
                size_t length=0;unsigned zeros=0;
                for (size_t j=2;j<size;j++) {
                    uint8_t b=p[at+j];
                    if (zeros==2 && b==3) {
                        if(j+1==size || p[at+j+1]>3){free(rbsp);return kCMFormatDescriptionError_InvalidParameter;}
                        zeros=0;continue;
                    }
                    rbsp[length++]=b;zeros=b==0?zeros+1:0;
                }
                Bits bits={rbsp,0,length*8,true};
                bool ok=type==32?parseVPS(&bits,out):parseSEI(rbsp,length,out);
                free(rbsp);
                if (!ok) return kCMFormatDescriptionError_InvalidParameter;
            }
            at+=size;
        }
    }
    if (at!=n) return kCMFormatDescriptionError_InvalidParameter;
    return out->count ? 0 : kCMFormatDescriptionError_ValueNotAvailable;
}
OSStatus CMVideoFormatDescriptionCopyTagCollectionArray(CMVideoFormatDescriptionRef format, CFArrayRef *result) {
    if (!result) return kCMFormatDescriptionError_InvalidParameter;
    *result=NULL;
    if (!format) return kCMFormatDescriptionError_InvalidParameter;
    uint32_t codec=CMFormatDescriptionGetMediaSubType(format);
    if (CMFormatDescriptionGetMediaType(format)!='vide' ||
        (codec!=kCMVideoCodecType_HEVC && codec!='hev1' && codec!='hvc2' && codec!='hev2'))
        return kCMFormatDescriptionError_ValueNotAvailable;
    NSDictionary *extensions=(NSDictionary *)CMFormatDescriptionGetExtensions(format);
    NSDictionary *atoms=extensions[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms];
    if (!atoms) return kCMFormatDescriptionError_ValueNotAvailable;
    if (![atoms isKindOfClass:NSDictionary.class]) return kCMFormatDescriptionError_InvalidParameter;
    NSData *configuration=atoms[@"hvcC"];
    if (!configuration) return kCMFormatDescriptionError_ValueNotAvailable;
    if (![configuration isKindOfClass:NSData.class]) return kCMFormatDescriptionError_InvalidParameter;
    MultiView data={0};
    OSStatus status=readMetadata(configuration.bytes,configuration.length,&data);
    if (status) return status;
    NSMutableArray *collections=[NSMutableArray arrayWithCapacity:data.count];
    for (unsigned i=0;i<data.count;i++) {
        CMTag tags[2]={CMTagMakeWithSInt64Value(kCMTagCategory_VideoLayerID,data.layers[i])};
        unsigned count=1;
        if (data.haveEyeMapping && data.explicitViewIDs) {
            if (data.views[i]==data.left) tags[count++]=kCMTagStereoLeftEye;
            else if (data.views[i]==data.right) tags[count++]=kCMTagStereoRightEye;
        }
        CMTagCollectionRef layer=NULL;
        status=CMTagCollectionCreate(NULL,tags,count,&layer);
        if (status) return status;
        [collections addObject:(id)layer]; CFRelease(layer);
    }
    *result=(CFArrayRef)[collections copy]; return 0;
}
