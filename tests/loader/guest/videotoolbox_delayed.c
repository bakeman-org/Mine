/* SPDX-License-Identifier: MIT -- raw output is verified by the host runner. */
#include <VideoToolbox/VideoToolbox.h>
#include <mine/pixel_abi.h>
#include <IOSurface/IOSurface.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct Packet { uint8_t *data;uint32_t bytes,key,index;int64_t pts,dts; } Packet;
typedef struct Context {
    pthread_t caller;unsigned phase,count,failed,errors;uint32_t width,height;uint8_t *packed;
    CVPixelBufferRef held;IOSurfaceRef surface;uint8_t first_pixel;
} Context;
#define CHECK(x) do { if(!(x)){fprintf(stderr,"VT probe failed at %d: %s\n",__LINE__,#x);return 1;} } while(0)
static void output(void *user,void *source,OSStatus status,VTDecodeInfoFlags flags,CVImageBufferRef image,CMTime pts,CMTime duration) {
    (void)flags;(void)duration;Context *c=user;Packet *p=source;
    if(status){c->errors++;fprintf(stderr,"callback-error status=%d token=%u\n",status,p?p->index:~0u);return;}
    if(!image || !p || !pthread_equal(c->caller,pthread_self()) || pts.value!=p->pts || pts.timescale!=1000000 || CVPixelBufferGetPixelFormatType(image)!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || CVPixelBufferGetWidth(image)!=c->width || CVPixelBufferGetHeight(image)!=c->height || CVPixelBufferGetPlaneCount(image)!=2) { c->failed=1;return; }
    if(CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly)){c->failed=1;return;}
    size_t offset=0;
    for(unsigned plane=0;plane<2;plane++) {
        size_t height=CVPixelBufferGetHeightOfPlane(image,plane),stride=CVPixelBufferGetBytesPerRowOfPlane(image,plane);
        const uint8_t *data=CVPixelBufferGetBaseAddressOfPlane(image,plane);
        if(!data || stride<c->width){c->failed=1;break;}
        for(size_t y=0;y<height;y++){memcpy(c->packed+offset,data+y*stride,c->width);offset+=c->width;}
    }
    if(CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly) || offset!=(size_t)c->width*c->height*3/2)c->failed=1;
    if(c->failed)return;
    uint32_t header[]={c->phase,p->index,c->width,c->height,(uint32_t)offset};
    if(fwrite(header,sizeof(header),1,stdout)!=1 || fwrite(&pts.value,sizeof(pts.value),1,stdout)!=1 || fwrite(c->packed,offset,1,stdout)!=1){c->failed=1;return;}
    if(!c->held) {
        c->held=CVPixelBufferRetain(image);c->surface=(IOSurfaceRef)CFRetain(CVPixelBufferGetIOSurface(image));
        mine_cv_plane y,uv;
        if(!c->surface || mine_cv_surface_get_plane(c->surface,0,&y) || mine_cv_surface_get_plane(c->surface,1,&uv) ||
           y.width!=c->width || uv.width!=c->width/2 || uv.height!=c->height/2 || y.bytes_per_element!=1 || uv.bytes_per_element!=2 ||
           y.bytes_per_row<c->width || uv.bytes_per_row<c->width)c->failed=1;
        else c->first_pixel=y.data[0];
    }
    c->count++;
}
static CFMutableDictionaryRef dictionary(void) { return CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks); }
static int feed(VTDecompressionSessionRef session,CMVideoFormatDescriptionRef format,Packet *p) {
    CMBlockBufferRef block=NULL;CMSampleBufferRef sample=NULL;
    CHECK(!CMBlockBufferCreateWithMemoryBlock(NULL,p->data,p->bytes,kCFAllocatorNull,NULL,0,p->bytes,0,&block));
    CMSampleTimingInfo timing={CMTimeMake(1,24),CMTimeMake(p->pts,1000000),CMTimeMake(p->dts,1000000)};
    CHECK(!CMSampleBufferCreate(NULL,block,1,NULL,NULL,format,1,1,&timing,0,NULL,&sample));CFRelease(block);
    VTDecodeInfoFlags flags=~0u;
    OSStatus status=VTDecompressionSessionDecodeFrame(session,sample,kVTDecodeFrame_EnableAsynchronousDecompression,p,&flags);
    CFRelease(sample);CHECK(!status && !(flags&kVTDecodeInfo_Asynchronous));return 0;
}
int main(int argc,char **argv) {
    CHECK(argc==2 || argc==3);FILE *file=fopen(argv[1],"rb");CHECK(file);
    char magic[4];uint32_t width,height,count,extra_size;
    CHECK(fread(magic,1,4,file)==4 && !memcmp(magic,"MNV1",4));
    CHECK(fread(&width,4,1,file)==1 && fread(&height,4,1,file)==1 && fread(&count,4,1,file)==1 && fread(&extra_size,4,1,file)==1);
    CHECK(width && height && !(width&1) && !(height&1) && count>=64 && extra_size<65536);
    uint8_t *extra=malloc(extra_size);CHECK(extra && fread(extra,1,extra_size,file)==extra_size);
    Packet *packets=calloc(count,sizeof(*packets));CHECK(packets);
    for(unsigned i=0;i<count;i++) {
        Packet *p=packets+i;p->index=i;
        CHECK(fread(&p->bytes,4,1,file)==1 && fread(&p->key,4,1,file)==1 && fread(&p->pts,8,1,file)==1 && fread(&p->dts,8,1,file)==1 && p->bytes<64*1024*1024);
        p->data=malloc(p->bytes);CHECK(p->data && fread(p->data,1,p->bytes,file)==p->bytes);
    }
    fclose(file);CHECK(packets[0].key);
    CHECK(VTIsHardwareDecodeSupported(kCMVideoCodecType_H264));
    CFMutableDictionaryRef extensions=dictionary(),atoms=dictionary(),attributes=dictionary(),specification=dictionary();CHECK(extensions && atoms && attributes && specification);
    CFDataRef avcc=CFDataCreate(NULL,extra,extra_size);CHECK(avcc);free(extra);
    CFDictionarySetValue(atoms,CFSTR("avcC"),avcc);CFRelease(avcc);
    CFDictionarySetValue(extensions,kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms,atoms);CFRelease(atoms);
    CFDictionarySetValue(specification,kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder,kCFBooleanTrue);
    CFDictionarySetValue(specification,kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder,kCFBooleanTrue);
    uint32_t type=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    CFNumberRef number=CFNumberCreate(NULL,kCFNumberSInt32Type,&type);CHECK(number);CFDictionarySetValue(attributes,kCVPixelBufferPixelFormatTypeKey,number);CFRelease(number);
    CMVideoFormatDescriptionRef format=NULL;CHECK(!CMVideoFormatDescriptionCreate(NULL,kCMVideoCodecType_H264,width,height,extensions,&format));CFRelease(extensions);
    Context context={.caller=pthread_self(),.width=width,.height=height,.packed=malloc((size_t)width*height*3/2)};CHECK(context.packed);
    VTDecompressionOutputCallbackRecord callback={output,&context};VTDecompressionSessionRef session=NULL;
    CHECK(!VTDecompressionSessionCreate(NULL,format,specification,attributes,&callback,&session));
    CHECK(VTDecompressionSessionCanAcceptFormatDescription(session,format));
    unsigned boundaries[]={17,35,count};unsigned sent=0;int failure=0;
    for(unsigned cut=0;cut<(argc==3?count:3);cut++) {
        unsigned limit=argc==3?cut+1:boundaries[cut];
        if(argc==2 && cut<2)CHECK(!packets[limit].key);
        for(;sent<limit;sent++)CHECK(!feed(session,format,packets+sent) && !context.failed);
        unsigned before=context.count;
        OSStatus status=VTDecompressionSessionWaitForAsynchronousFrames(session);
        fprintf(stderr,"wait sent=%u before=%u after=%u status=%d next-key=%u\n",sent,before,context.count,status,sent<count?packets[sent].key:0);
        if(status || context.count!=sent || context.failed || context.errors) {failure=1;break;}
        CHECK(VTDecompressionSessionCanAcceptFormatDescription(session,format));
        CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(session) && context.count==sent);
    }
    unsigned before=context.count,errors=context.errors;
    VTDecompressionSessionInvalidate(session);
    fprintf(stderr,"invalidate before=%u after=%u errors-before=%u errors-after=%u\n",before,context.count,errors,context.errors);
    CHECK(!VTDecompressionSessionCanAcceptFormatDescription(session,format));
    CHECK(VTDecompressionSessionWaitForAsynchronousFrames(session)==kVTInvalidSessionErr);
    if(context.count!=before || context.errors!=errors)failure=1;
    VTDecompressionSessionInvalidate(session);CFRelease(session);session=NULL;
    CVPixelBufferRelease(context.held);CFRelease(context.surface);
    CFRelease(attributes);CFRelease(specification);CFRelease(format);
    for(unsigned i=0;i<count;i++)free(packets[i].data);free(packets);free(context.packed);
    CHECK(!fflush(stdout));fprintf(stderr,"vt-delayed: frames=%u callbacks=%u errors=%u failure=%d guest-thread-token-pixels=checked\n",count,context.count,context.errors,failure);
    return failure;
}
