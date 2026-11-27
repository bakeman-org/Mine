/* SPDX-License-Identifier: MIT */
#import <CoreMedia/CoreMedia.h>
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumber.h>
#include <limits.h>
#include <math.h>

/* H.264 and H.265 carry escaped RBSP bytes. Keep the original bytes for the
 * configuration record while reading only the SPS fields needed for the format. */
typedef struct {
    const uint8_t *next,*end;
    uint8_t byte,available,zeros;
    bool bad;
} RBSP;

static uint32_t readBits(RBSP *reader,unsigned count) {
    uint32_t value=0;
    while (count--) {
        if (!reader->available) {
            if (reader->next==reader->end) { reader->bad=true;return 0; }
            uint8_t byte=*reader->next++;
            if (reader->zeros==2 && byte==3) {
                if (reader->next==reader->end || *reader->next>3) { reader->bad=true;return 0; }
                byte=*reader->next++;
                reader->zeros=0;
            }
            reader->zeros=byte==0 ? reader->zeros+1 : 0;
            reader->byte=byte;
            reader->available=8;
        }
        value=(value<<1)|((reader->byte>>--reader->available)&1);
    }
    return value;
}

static uint32_t readUE(RBSP *reader) {
    unsigned leading=0;
    while (!readBits(reader,1)) {
        if (reader->bad || ++leading==32) { reader->bad=true;return 0; }
    }
    return ((UINT32_C(1)<<leading)-1)+readBits(reader,leading);
}

static int64_t readSE(RBSP *reader) {
    uint32_t code=readUE(reader);
    return (code&1) ? (int64_t)code/2+1 : -(int64_t)(code/2);
}

typedef struct {
    int32_t width,height;
    uint32_t cropLeft,cropRight,cropTop,cropBottom;
    uint16_t sarWidth,sarHeight;
    uint8_t chroma,lumaDepth,chromaDepth;
    uint8_t profile,compatibility,level;
    uint8_t hevcProfile[12],layers,temporalNested;
} VideoSPS;

static bool readWindow(VideoSPS *sps,RBSP *reader,uint32_t xUnit,uint32_t yUnit) {
    uint64_t left=(uint64_t)readUE(reader)*xUnit,right=(uint64_t)readUE(reader)*xUnit;
    uint64_t top=(uint64_t)readUE(reader)*yUnit,bottom=(uint64_t)readUE(reader)*yUnit;
    if (reader->bad || left+right>=(uint32_t)sps->width || top+bottom>=(uint32_t)sps->height) return false;
    sps->cropLeft=(uint32_t)left;sps->cropRight=(uint32_t)right;
    sps->cropTop=(uint32_t)top;sps->cropBottom=(uint32_t)bottom;
    return true;
}

static bool avcHighProfile(uint8_t profile) {
    switch (profile) {
    case 44:case 83:case 86:case 100:case 110:case 118:case 122:case 128:
    case 134:case 135:case 138:case 139:case 144:case 244:return true;
    default:return false;
    }
}

static void readAVCScalingLists(RBSP *reader,unsigned lists) {
    for (unsigned index=0;index<lists && !reader->bad;++index) {
        if (!readBits(reader,1))continue;
        unsigned count=index<6 ? 16 : 64;
        int last=8,next=8;
        for (unsigned entry=0;entry<count && !reader->bad;++entry) {
            if (next)next=(int)((last+readSE(reader))&255);
            if (next)last=next;
        }
    }
}

static void readAVCSampleAspectRatio(RBSP *reader,VideoSPS *sps) {
    static const uint16_t ratio[][2]={{0,0},{1,1},{12,11},{10,11},{16,11},{40,33},{24,11},{20,11},
        {32,11},{80,33},{18,11},{15,11},{64,33},{160,99},{4,3},{3,2},{2,1}};
    if (!readBits(reader,1) || !readBits(reader,1))return;
    unsigned code=readBits(reader,8);
    if (code==255) {
        sps->sarWidth=(uint16_t)readBits(reader,16);
        sps->sarHeight=(uint16_t)readBits(reader,16);
    } else if (code<sizeof(ratio)/sizeof(*ratio)) {
        sps->sarWidth=ratio[code][0];
        sps->sarHeight=ratio[code][1];
    }
}

static bool parseAVCSPS(const uint8_t *nal,size_t size,VideoSPS *sps) {
    RBSP reader={nal+1,nal+size};
    sps->profile=(uint8_t)readBits(&reader,8);
    sps->compatibility=(uint8_t)readBits(&reader,8);
    sps->level=(uint8_t)readBits(&reader,8);
    if (readUE(&reader)>31)return false;
    sps->chroma=1;
    bool separatePlane=false;
    if (avcHighProfile(sps->profile)) {
        uint32_t chroma=readUE(&reader);
        if (chroma>3)return false;
        sps->chroma=(uint8_t)chroma;
        if (chroma==3)separatePlane=readBits(&reader,1);
        uint32_t luma=readUE(&reader),chromaDepth=readUE(&reader);
        if (luma>6 || chromaDepth>6)return false;
        sps->lumaDepth=(uint8_t)luma;
        sps->chromaDepth=(uint8_t)chromaDepth;
        readBits(&reader,1);
        if (readBits(&reader,1))readAVCScalingLists(&reader,chroma==3 ? 12 : 8);
    }
    if (readUE(&reader)>12)return false;
    unsigned order=readUE(&reader);
    if (order==0) {
        if (readUE(&reader)>12)return false;
    } else if (order==1) {
        readBits(&reader,1);readSE(&reader);readSE(&reader);
        uint32_t count=readUE(&reader);
        if (count>255)return false;
        for (uint32_t index=0;index<count;++index)readSE(&reader);
    } else if (order!=2) return false;
    readUE(&reader);
    readBits(&reader,1);
    uint64_t width=(uint64_t)readUE(&reader)+1,height=(uint64_t)readUE(&reader)+1;
    unsigned frameOnly=readBits(&reader,1);
    if (!frameOnly)readBits(&reader,1);
    readBits(&reader,1);
    width*=16;height*=16*(2-frameOnly);
    if (reader.bad || width>INT32_MAX || height>INT32_MAX)return false;
    sps->width=(int32_t)width;sps->height=(int32_t)height;
    if (readBits(&reader,1)) {
        uint8_t chroma=separatePlane ? 0 : sps->chroma;
        if (!readWindow(sps,&reader,chroma==1 || chroma==2 ? 2 : 1,(chroma==1 ? 2 : 1)*(2-frameOnly)))return false;
    }
    readAVCSampleAspectRatio(&reader,sps);
    return !reader.bad;
}

static bool parseHEVCSPS(const uint8_t *nal,size_t size,VideoSPS *sps) {
    RBSP reader={nal+2,nal+size};
    readBits(&reader,4);
    unsigned sublayers=readBits(&reader,3);
    if (sublayers>6)return false;
    sps->layers=(uint8_t)(sublayers+1);
    sps->temporalNested=(uint8_t)readBits(&reader,1);
    for (unsigned index=0;index<sizeof(sps->hevcProfile);++index)sps->hevcProfile[index]=(uint8_t)readBits(&reader,8);
    unsigned profilePresent=0,levelPresent=0;
    for (unsigned layer=0;layer<sublayers;++layer) {
        profilePresent|=readBits(&reader,1)<<layer;
        levelPresent|=readBits(&reader,1)<<layer;
    }
    if (sublayers)readBits(&reader,2*(8-sublayers));
    for (unsigned layer=0;layer<sublayers;++layer) {
        if (profilePresent&(1u<<layer)) {
            readBits(&reader,32);readBits(&reader,32);readBits(&reader,24);
        }
        if (levelPresent&(1u<<layer))readBits(&reader,8);
    }
    if (readUE(&reader)>15)return false;
    uint32_t chroma=readUE(&reader);
    if (chroma>3)return false;
    sps->chroma=(uint8_t)chroma;
    bool separatePlane=chroma==3 && readBits(&reader,1);
    uint32_t width=readUE(&reader),height=readUE(&reader);
    if (reader.bad || !width || !height || width>INT32_MAX || height>INT32_MAX)return false;
    sps->width=(int32_t)width;sps->height=(int32_t)height;
    if (readBits(&reader,1)) {
        if (separatePlane)chroma=0;
        if (!readWindow(sps,&reader,chroma==1 || chroma==2 ? 2 : 1,chroma==1 ? 2 : 1))return false;
    }
    uint32_t luma=readUE(&reader),chromaDepth=readUE(&reader);
    if (luma>7 || chromaDepth>7)return false;
    sps->lumaDepth=(uint8_t)luma;
    sps->chromaDepth=(uint8_t)chromaDepth;
    return !reader.bad;
}

static unsigned nalType(const uint8_t *nal,bool hevc) {
    return hevc ? (nal[0]>>1)&63 : nal[0]&31;
}

static void appendU16(NSMutableData *data,size_t value) {
    uint8_t bytes[]={(uint8_t)(value>>8),(uint8_t)value};
    [data appendBytes:bytes length:sizeof(bytes)];
}

static void appendNALs(NSMutableData *data,unsigned type,bool hevc,size_t count,const uint8_t *const *nals,const size_t *sizes) {
    for (size_t index=0;index<count;++index) {
        if (nalType(nals[index],hevc)!=type)continue;
        appendU16(data,sizes[index]);
        [data appendBytes:nals[index] length:sizes[index]];
    }
}

static NSData *buildAVCRecord(VideoSPS sps,int length,const size_t counts[64],size_t count,const uint8_t *const *nals,const size_t *sizes) {
    uint8_t header[]={1,sps.profile,sps.compatibility,sps.level,(uint8_t)(0xfc|(length-1)),(uint8_t)(0xe0|counts[7])};
    NSMutableData *data=[NSMutableData dataWithBytes:header length:sizeof(header)];
    appendNALs(data,7,false,count,nals,sizes);
    uint8_t pps=(uint8_t)counts[8];
    [data appendBytes:&pps length:1];
    appendNALs(data,8,false,count,nals,sizes);
    if (avcHighProfile(sps.profile) || counts[13]) {
        uint8_t ext[]={0xfc|sps.chroma,0xf8|sps.lumaDepth,0xf8|sps.chromaDepth,(uint8_t)counts[13]};
        [data appendBytes:ext length:sizeof(ext)];
        appendNALs(data,13,false,count,nals,sizes);
    }
    return data;
}

static NSData *buildHEVCRecord(VideoSPS sps,int length,const size_t counts[64],size_t count,const uint8_t *const *nals,const size_t *sizes) {
    uint8_t header[23]={1};
    for (unsigned index=0;index<sizeof(sps.hevcProfile);++index)header[index+1]=sps.hevcProfile[index];
    header[13]=0xf0;header[15]=0xfc;
    header[16]=0xfc|sps.chroma;
    header[17]=0xf8|sps.lumaDepth;header[18]=0xf8|sps.chromaDepth;
    header[21]=(sps.layers<<3)|(sps.temporalNested<<2)|(length-1);
    for (unsigned type=32;type<=40;++type)if (counts[type])++header[22];
    NSMutableData *data=[NSMutableData dataWithBytes:header length:sizeof(header)];
    for (unsigned type=32;type<=40;++type) {
        if (!counts[type])continue;
        uint8_t tag=(uint8_t)(type<=34 ? 0x80|type : type);
        [data appendBytes:&tag length:1];
        appendU16(data,counts[type]);
        appendNALs(data,type,true,count,nals,sizes);
    }
    return data;
}

static OSStatus createVideoDescription(CFAllocatorRef allocator,bool hevc,size_t count,const uint8_t *const *nals,
        const size_t *sizes,int length,CFDictionaryRef extensions,CMVideoFormatDescriptionRef *out) {
    if (!out)return kCMFormatDescriptionError_InvalidParameter;
    *out=NULL;
    if (!nals || !sizes || count<2 || count>(hevc ? 5u*UINT16_MAX : 31u+2u*UINT8_MAX) ||
        (length!=1 && length!=2 && length!=4) || (extensions && ![(id)extensions isKindOfClass:NSDictionary.class]))
        return kCMFormatDescriptionError_InvalidParameter;

    size_t counts[64]={0};
    const uint8_t *sequence=NULL;
    size_t sequenceSize=0;
    for (size_t index=0;index<count;++index) {
        const uint8_t *nal=nals[index];
        size_t size=sizes[index];
        if (!nal || size<(hevc ? 3u : 2u) || size>UINT16_MAX || (nal[0]&0x80))
            return kCMFormatDescriptionError_InvalidParameter;
        unsigned type=nalType(nal,hevc);
        if (hevc) {
            if (!(nal[1]&7) || ((type<32 || type>34) && type!=39 && type!=40) || ++counts[type]>UINT16_MAX)
                return kCMFormatDescriptionError_InvalidParameter;
            if (!sequence && type==33 && !(nal[0]&1) && !(nal[1]&0xf8)) { sequence=nal;sequenceSize=size; }
        } else {
            if ((type!=7 && type!=8 && type!=13) || ++counts[type]>(type==7 ? 31u : UINT8_MAX))
                return kCMFormatDescriptionError_InvalidParameter;
            if (!sequence && type==7) { sequence=nal;sequenceSize=size; }
        }
    }
    VideoSPS sps={0};
    if (!sequence || !counts[hevc ? 34 : 8] ||
        !(hevc ? parseHEVCSPS(sequence,sequenceSize,&sps) : parseAVCSPS(sequence,sequenceSize,&sps)))
        return kCMFormatDescriptionError_InvalidParameter;

    NSMutableDictionary *result=extensions ? [NSMutableDictionary dictionaryWithDictionary:(id)extensions] : [NSMutableDictionary dictionary];
    NSData *record=hevc ? buildHEVCRecord(sps,length,counts,count,nals,sizes) : buildAVCRecord(sps,length,counts,count,nals,sizes);
    id atomsKey=(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms;
    id previous=[result objectForKey:atomsKey];
    if (previous && ![previous isKindOfClass:NSDictionary.class])return kCMFormatDescriptionError_InvalidParameter;
    NSMutableDictionary *atoms=previous ? [NSMutableDictionary dictionaryWithDictionary:previous] : [NSMutableDictionary dictionary];
    [atoms setObject:record forKey:hevc ? @"hvcC" : @"avcC"];
    [result setObject:atoms forKey:atomsKey];
    if ((sps.cropLeft || sps.cropRight || sps.cropTop || sps.cropBottom) &&
        ![result objectForKey:(id)kCMFormatDescriptionExtension_CleanAperture]) {
        [result setObject:@{
            (id)kCVImageBufferCleanApertureWidthKey:@(sps.width-sps.cropLeft-sps.cropRight),
            (id)kCVImageBufferCleanApertureHeightKey:@(sps.height-sps.cropTop-sps.cropBottom),
            (id)kCVImageBufferCleanApertureHorizontalOffsetKey:@(((double)sps.cropLeft-sps.cropRight)/2),
            (id)kCVImageBufferCleanApertureVerticalOffsetKey:@(((double)sps.cropTop-sps.cropBottom)/2)
        } forKey:(id)kCMFormatDescriptionExtension_CleanAperture];
    }
    if (sps.sarWidth && sps.sarHeight && ![result objectForKey:(id)kCMFormatDescriptionExtension_PixelAspectRatio]) {
        [result setObject:@{(id)kCVImageBufferPixelAspectRatioHorizontalSpacingKey:@(sps.sarWidth),
            (id)kCVImageBufferPixelAspectRatioVerticalSpacingKey:@(sps.sarHeight)}
            forKey:(id)kCMFormatDescriptionExtension_PixelAspectRatio];
    }
    return CMVideoFormatDescriptionCreate(allocator,hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264,
        sps.width,sps.height,(CFDictionaryRef)result,out);
}

OSStatus CMVideoFormatDescriptionCreateFromH264ParameterSets(CFAllocatorRef allocator,size_t count,const uint8_t *const *nals,
        const size_t *sizes,int length,CMVideoFormatDescriptionRef *out) {
    return createVideoDescription(allocator,false,count,nals,sizes,length,NULL,out);
}

OSStatus CMVideoFormatDescriptionCreateFromHEVCParameterSets(CFAllocatorRef allocator,size_t count,const uint8_t *const *nals,
        const size_t *sizes,int length,CFDictionaryRef extensions,CMVideoFormatDescriptionRef *out) {
    return createVideoDescription(allocator,true,count,nals,sizes,length,extensions,out);
}

static double numericField(id dictionary,CFStringRef key,double fallback) {
    id value=[dictionary isKindOfClass:NSDictionary.class] ? [dictionary objectForKey:(id)key] : nil;
    if (![value isKindOfClass:NSNumber.class])return fallback;
    double number=[value doubleValue];
    return isfinite(number) ? number : fallback;
}

CGRect CMVideoFormatDescriptionGetCleanAperture(CMVideoFormatDescriptionRef format,Boolean topLeft) {
    if (CMFormatDescriptionGetMediaType(format)!='vide')return (CGRect){0};
    CMVideoDimensions size=CMVideoFormatDescriptionGetDimensions(format);
    id aperture=(id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_CleanAperture);
    double width=numericField(aperture,kCVImageBufferCleanApertureWidthKey,size.width);
    double height=numericField(aperture,kCVImageBufferCleanApertureHeightKey,size.height);
    if (width<=0 || height<=0)return (CGRect){{0,0},{size.width,size.height}};
    double x=numericField(aperture,kCVImageBufferCleanApertureHorizontalOffsetKey,0);
    double y=numericField(aperture,kCVImageBufferCleanApertureVerticalOffsetKey,0);
    return (CGRect){{(size.width-width)/2+x,(size.height-height)/2+(topLeft ? y : -y)},{width,height}};
}

CGSize CMVideoFormatDescriptionGetPresentationDimensions(CMVideoFormatDescriptionRef format,Boolean useAspect,Boolean useAperture) {
    if (CMFormatDescriptionGetMediaType(format)!='vide')return (CGSize){0};
    CMVideoDimensions encoded=CMVideoFormatDescriptionGetDimensions(format);
    CGSize size=useAperture ? CMVideoFormatDescriptionGetCleanAperture(format,true).size : (CGSize){encoded.width,encoded.height};
    if (useAspect) {
        id aspect=(id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtension_PixelAspectRatio);
        double horizontal=numericField(aspect,kCVImageBufferPixelAspectRatioHorizontalSpacingKey,1);
        double vertical=numericField(aspect,kCVImageBufferPixelAspectRatioVerticalSpacingKey,1);
        if (horizontal>0 && vertical>0)size.width*=horizontal/vertical;
    }
    return size;
}
