/* SPDX-License-Identifier: MIT -- callback timing, tokens and pixels. */
#include <VideoToolbox/VideoToolbox.h>
#include <mine/pixel_abi.h>
#include <IOSurface/IOSurface.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct Packet { uint8_t *data;uint32_t bytes,key,index;int64_t pts,dts; } Packet;
typedef struct Context {
    pthread_t caller;unsigned count,failed,errors,width,height,mode,reentered;
    unsigned *seen,*errorSeen;uint8_t *packed;Packet *packets;
    CVPixelBufferRef held;IOSurfaceRef surface;uint8_t first;
    VTDecompressionSessionRef session;CMVideoFormatDescriptionRef format;OSStatus nestedStatus;
} Context;
#define CHECK(x) do { if(!(x)){fprintf(stderr,"VT policy check %d: %s\n",__LINE__,#x);return 1;} } while(0)
static OSStatus feed(Context *,Packet *,VTDecodeFrameFlags);
static void output(void *user,void *source,OSStatus status,VTDecodeInfoFlags flags,CVImageBufferRef image,CMTime pts,CMTime duration) {
    Context *c=user;Packet *p=source;
    if(!p || !pthread_equal(c->caller,pthread_self())){c->failed=1;return;}
    if(status) {
        if(c->mode!=7 || status!=kVTInvalidSessionErr || !(flags&kVTDecodeInfo_FrameDropped) || image || c->seen[p->index] || c->errorSeen[p->index]++)c->failed=1;
        c->errors++;return;
    }
    if (c->mode==8 && p->index<17) {
        if (image || c->seen[p->index]++ || pts.value!=p->pts || pts.timescale!=1000000 ||
            duration.value!=1 || duration.timescale!=24) c->failed=1;
        c->count++;
        return;
    }
    if(!image || c->seen[p->index]++ || pts.value!=p->pts || pts.timescale!=1000000 ||
       duration.value!=1 || duration.timescale!=24 || CVPixelBufferGetWidth(image)!=c->width ||
       CVPixelBufferGetHeight(image)!=c->height || CVPixelBufferGetPlaneCount(image)!=2 ||
       CVPixelBufferGetPixelFormatType(image)!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange ||
       CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly)){c->failed=1;return;}
    size_t offset=0;
    for(unsigned plane=0;plane<2;plane++) {
        size_t height=CVPixelBufferGetHeightOfPlane(image,plane),stride=CVPixelBufferGetBytesPerRowOfPlane(image,plane);
        const uint8_t *data=CVPixelBufferGetBaseAddressOfPlane(image,plane);
        if(!data || stride<c->width){c->failed=1;break;}
        for(size_t y=0;y<height;y++){memcpy(c->packed+offset,data+y*stride,c->width);offset+=c->width;}
    }
    if(CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly) || offset!=(size_t)c->width*c->height*3/2)c->failed=1;
    if(c->failed)return;
    uint32_t header[]={0,p->index,c->width,c->height,(uint32_t)offset};
    if(fwrite(header,sizeof(header),1,stdout)!=1 || fwrite(&pts.value,sizeof(pts.value),1,stdout)!=1 || fwrite(c->packed,offset,1,stdout)!=1){c->failed=1;return;}
    if(!c->held) {
        c->held=CVPixelBufferRetain(image);c->surface=(IOSurfaceRef)CFRetain(CVPixelBufferGetIOSurface(image));mine_cv_plane y;
        if(!c->surface || mine_cv_surface_get_plane(c->surface,0,&y))c->failed=1;else c->first=y.data[0];
    }
    c->count++;
    if(c->mode==5 && !c->reentered && p->index==16){c->reentered=1;c->nestedStatus=feed(c,c->packets+17,0);}
    if(c->mode==6 && c->session){VTDecompressionSessionRef session=c->session;c->session=NULL;CFRelease(session);}
}
static OSStatus feed(Context *c,Packet *p,VTDecodeFrameFlags decodeFlags) {
    CMBlockBufferRef block=NULL;CMSampleBufferRef sample=NULL;
    OSStatus status=CMBlockBufferCreateWithMemoryBlock(NULL,p->data,p->bytes,kCFAllocatorNull,NULL,0,p->bytes,0,&block);
    if(status)return status;
    CMSampleTimingInfo timing={CMTimeMake(1,24),CMTimeMake(p->pts,1000000),CMTimeMake(p->dts,1000000)};
    status=CMSampleBufferCreate(NULL,block,1,NULL,NULL,c->format,1,1,&timing,0,NULL,&sample);CFRelease(block);
    if(status)return status;
    VTDecodeInfoFlags flags=~0u;status=VTDecompressionSessionDecodeFrame(c->session,sample,decodeFlags,p,&flags);CFRelease(sample);
    if(flags&kVTDecodeInfo_Asynchronous)c->failed=1;
    return status;
}
static CFMutableDictionaryRef dictionary(void){return CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);}
int main(int argc,char **argv) {
    CHECK(argc==3);unsigned mode=(unsigned)atoi(argv[2]);CHECK(mode<=8);FILE *file=fopen(argv[1],"rb");CHECK(file);
    char magic[4];uint32_t width,height,count,extraSize;
    CHECK(fread(magic,1,4,file)==4 && !memcmp(magic,"MNV1",4));
    CHECK(fread(&width,4,1,file)==1 && fread(&height,4,1,file)==1 && fread(&count,4,1,file)==1 && fread(&extraSize,4,1,file)==1 && count>=64 && count<4096);
    uint8_t *extra=malloc(extraSize);Packet *packets=calloc(count,sizeof(*packets));CHECK(extra && packets && fread(extra,1,extraSize,file)==extraSize);
    for(unsigned i=0;i<count;i++) {
        Packet *p=packets+i;p->index=i;
        CHECK(fread(&p->bytes,4,1,file)==1 && fread(&p->key,4,1,file)==1 && fread(&p->pts,8,1,file)==1 && fread(&p->dts,8,1,file)==1 && p->bytes<64*1024*1024);
        p->data=malloc(p->bytes);CHECK(p->data && fread(p->data,1,p->bytes,file)==p->bytes);
    }
    fclose(file);CHECK(packets[0].key && !packets[17].key && !packets[35].key);
    CHECK(VTIsHardwareDecodeSupported(kCMVideoCodecType_H264));
    CFMutableDictionaryRef extensions=dictionary(),atoms=dictionary(),attributes=dictionary(),specification=dictionary();CHECK(extensions && atoms && attributes && specification);
    CFDataRef avcc=CFDataCreate(NULL,extra,extraSize);CHECK(avcc);free(extra);
    CFDictionarySetValue(atoms,CFSTR("avcC"),avcc);CFRelease(avcc);CFDictionarySetValue(extensions,kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms,atoms);CFRelease(atoms);
    CFDictionarySetValue(specification,kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder,kCFBooleanTrue);
    uint32_t type=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;CFNumberRef number=CFNumberCreate(NULL,kCFNumberSInt32Type,&type);CHECK(number);
    if (mode==8) {
        uint32_t bgra=kCVPixelFormatType_32BGRA;
        CFNumberRef first=CFNumberCreate(NULL,kCFNumberSInt32Type,&bgra);
        const void *choices[]={first,number};
        CFArrayRef list=CFArrayCreate(NULL,choices,2,&kCFTypeArrayCallBacks);
        CFDictionarySetValue(attributes,kCVPixelBufferPixelFormatTypeKey,list);
        CFRelease(list);CFRelease(first);
    } else CFDictionarySetValue(attributes,kCVPixelBufferPixelFormatTypeKey,number);
    CFRelease(number);
    CMVideoFormatDescriptionRef format=NULL;CHECK(!CMVideoFormatDescriptionCreate(NULL,kCMVideoCodecType_H264,width,height,extensions,&format));CFRelease(extensions);
    Context c={.caller=pthread_self(),.width=width,.height=height,.mode=mode,.format=format,.packets=packets,.packed=malloc((size_t)width*height*3/2),.seen=calloc(count,sizeof(unsigned)),.errorSeen=calloc(count,sizeof(unsigned))};CHECK(c.packed && c.seen && c.errorSeen);
    VTDecompressionOutputCallbackRecord callback={output,&c};CHECK(!VTDecompressionSessionCreate(NULL,format,specification,attributes,&callback,&c.session));
    if (mode==8) {
        CFTypeRef property=NULL;
        CHECK(!VTSessionCopyProperty(c.session,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,NULL,&property));
        CHECK(CFEqual(property,kCFBooleanTrue));CFRelease(property);
        CHECK(VTSessionSetProperty(c.session,kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder,kCFBooleanFalse)==kVTPropertyReadOnlyErr);
        CHECK(!VTSessionCopyProperty(c.session,kVTDecompressionPropertyKey_SupportedPixelFormatsOrderedByPerformance,NULL,&property));
        CHECK(CFArrayGetCount(property)==1);
        uint32_t selected=0;
        CHECK(CFNumberGetValue(CFArrayGetValueAtIndex(property,0),kCFNumberSInt32Type,&selected) && selected==type);
        CFRelease(property);
    }
    unsigned delayed=0,limit=mode==6?1:mode==7?17:count;
    for(unsigned i=0;i<limit;i++) {
        if(mode==5 && i==17){CHECK(c.reentered && !c.nestedStatus && c.seen[i]==1);continue;}
        unsigned flags=mode==1?1:mode==2?8:mode==3?9:mode==7?8:0;
        if(mode==4)flags=i<17?8:i==17?0:i<35?9:i==35?1:i+1==count?0:8;
        if(mode==8)flags=kVTDecodeFrame_EnableTemporalProcessing|kVTDecodeFrame_1xRealTimePlayback|
                         (i<17?kVTDecodeFrame_DoNotOutputFrame:0);
        CHECK(!feed(&c,packets+i,flags) && !c.failed);
        if(!(flags&8)){CHECK(c.seen[i]==1);CHECK(c.count==i+1 || (mode==5 && i==16 && c.count==i+2));}
        if((mode==2 || mode==3) && (i+1==17 || i+1==35 || i+1==count)) {
            delayed+=c.count<i+1;unsigned before=c.count;
            if (mode == 2) CHECK(!VTDecompressionSessionFinishDelayedFrames(c.session));
            CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(c.session) && c.count==i+1);
            fprintf(stderr,"temporal-cut mode=%u sent=%u before=%u after=%u next-key=%u\n",mode,i+1,before,c.count,i+1<count?packets[i+1].key:0);
            CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(c.session) && c.count==i+1);
        }
    }
    if(mode==2 || mode==3)CHECK(delayed);
    if(mode==6)CHECK(!c.session && c.count==1 && !c.errors);
    else {
        if(mode!=7){CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(c.session) && c.count==count);for(unsigned i=0;i<count;i++)CHECK(c.seen[i]==1);}
        unsigned before=c.count;VTDecompressionSessionInvalidate(c.session);
        if(mode==7){CHECK(before<limit && c.count==before && c.count+c.errors==limit);for(unsigned i=0;i<limit;i++)CHECK(c.seen[i]+c.errorSeen[i]==1);}
        else CHECK(c.count==before && !c.errors);
        CHECK(!VTDecompressionSessionCanAcceptFormatDescription(c.session,format) && VTDecompressionSessionWaitForAsynchronousFrames(c.session)==kVTInvalidSessionErr);
        CHECK(VTDecompressionSessionFinishDelayedFrames(c.session)==kVTInvalidSessionErr);
        unsigned errors=c.errors;VTDecompressionSessionInvalidate(c.session);CHECK(c.errors==errors);CFRelease(c.session);
    }
    CHECK(!c.failed && c.held && c.surface);mine_cv_plane plane;CVPixelBufferRelease(c.held);CHECK(!mine_cv_surface_get_plane(c.surface,0,&plane) && plane.data[0]==c.first);CFRelease(c.surface);
    CFRelease(format);CFRelease(attributes);CFRelease(specification);for(unsigned i=0;i<count;i++)free(packets[i].data);free(packets);free(c.packed);free(c.seen);free(c.errorSeen);
    CHECK(!fflush(stdout));fprintf(stderr,"vt-policy: mode=%u frames=%u errors=%u delayed=%u reentered=%u ok\n",mode,c.count,c.errors,delayed,c.reentered);return 0;
}
