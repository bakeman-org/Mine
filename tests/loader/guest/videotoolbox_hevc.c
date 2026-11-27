/* SPDX-License-Identifier: MIT -- raw output is verified by the host runner. */
#include <VideoToolbox/VideoToolbox.h>
#include <mine/decode_abi.h>
#include <mine/pixel_abi.h>
#include <IOSurface/IOSurface.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct Packet { uint8_t *data;uint32_t bytes,key,index;int64_t pts,dts; } Packet;
typedef struct Context {
    pthread_t caller;unsigned phase,count,failed;uint32_t width,height;uint8_t *packed;
    uint32_t pixelFormat;unsigned sampleBytes;uint64_t initialDownloads;
    CVPixelBufferRef held;IOSurfaceRef surface;uint16_t first_pixel;
} Context;
#define CHECK(x) do { if(!(x)){fprintf(stderr,"VT HEVC probe failed at %d: %s\n",__LINE__,#x);return 1;} } while(0)
static void output(void *user,void *source,OSStatus status,VTDecodeInfoFlags flags,CVImageBufferRef image,CMTime pts,CMTime duration) {
    (void)flags;(void)duration;Context *c=user;Packet *p=source;
    if(status || !image || !p || !pthread_equal(c->caller,pthread_self()) || pts.value!=p->pts || pts.timescale!=1000000 || CVPixelBufferGetPixelFormatType(image)!=c->pixelFormat || CVPixelBufferGetWidth(image)!=c->width || CVPixelBufferGetHeight(image)!=c->height || CVPixelBufferGetPlaneCount(image)!=2) { c->failed=1;return; }
    uint64_t downloads=0;
    if(!c->count) {
        mine_decode_transfer_stats(NULL,&downloads,NULL,NULL,NULL);
        if(downloads!=c->initialDownloads){c->failed=1;return;}
    }
    if(CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly)){c->failed=1;return;}
    if(!c->count) {
        mine_decode_transfer_stats(NULL,&downloads,NULL,NULL,NULL);
        if(downloads!=c->initialDownloads)c->failed=1;
    }
    const size_t rowBytes=(size_t)c->width*c->sampleBytes;
    size_t offset=0;
    for(unsigned plane=0;plane<2;plane++) {
        size_t height=CVPixelBufferGetHeightOfPlane(image,plane),stride=CVPixelBufferGetBytesPerRowOfPlane(image,plane);
        const uint8_t *data=CVPixelBufferGetBaseAddressOfPlane(image,plane);
        if(!data || stride<rowBytes){c->failed=1;break;}
        for(size_t y=0;y<height;y++){memcpy(c->packed+offset,data+y*stride,rowBytes);offset+=rowBytes;}
    }
    if(CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly) || offset!=rowBytes*c->height*3/2)c->failed=1;
    if(!c->count) {
        mine_decode_transfer_stats(NULL,&downloads,NULL,NULL,NULL);
        if(downloads!=c->initialDownloads+1)c->failed=1;
    }
    if(c->failed)return;
    uint32_t header[]={c->phase,p->index,c->width,c->height,(uint32_t)offset};
    if(fwrite(header,sizeof(header),1,stdout)!=1 || fwrite(&pts.value,sizeof(pts.value),1,stdout)!=1 || fwrite(c->packed,offset,1,stdout)!=1){c->failed=1;return;}
    if(!c->held) {
        c->held=CVPixelBufferRetain(image);c->surface=(IOSurfaceRef)CFRetain(CVPixelBufferGetIOSurface(image));
        mine_cv_plane y,uv;
        if(!c->surface || mine_cv_surface_get_plane(c->surface,0,&y) || mine_cv_surface_get_plane(c->surface,1,&uv) ||
           y.width!=c->width || uv.width!=c->width/2 || uv.height!=c->height/2 ||
           y.bytes_per_element!=c->sampleBytes || uv.bytes_per_element!=2*c->sampleBytes ||
           y.bytes_per_row<rowBytes || uv.bytes_per_row<rowBytes)c->failed=1;
        else memcpy(&c->first_pixel,y.data,c->sampleBytes);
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
    CHECK(argc==2 || (argc==3 && !strcmp(argv[2],"full")));FILE *file=fopen(argv[1],"rb");CHECK(file);
    char magic[4];uint32_t width,height,count,extra_size;
    CHECK(fread(magic,1,4,file)==4 && !memcmp(magic,"MNV1",4));
    CHECK(fread(&width,4,1,file)==1 && fread(&height,4,1,file)==1 && fread(&count,4,1,file)==1 && fread(&extra_size,4,1,file)==1);
    CHECK(width && height && !(width&1) && !(height&1) && count>=64 && extra_size<65536);
    uint8_t *extra=malloc(extra_size);CHECK(extra && fread(extra,1,extra_size,file)==extra_size);
    uint8_t bitDepth=0;CHECK(mine_hevc_420_profile(extra,extra_size,&bitDepth));
    const unsigned sampleBytes=bitDepth==10?2:1;
    const size_t frameBytes=(size_t)width*height*3/2*sampleBytes;
    Packet *packets=calloc(count,sizeof(*packets));CHECK(packets);
    for(unsigned i=0;i<count;i++) {
        Packet *p=packets+i;p->index=i;
        CHECK(fread(&p->bytes,4,1,file)==1 && fread(&p->key,4,1,file)==1 && fread(&p->pts,8,1,file)==1 && fread(&p->dts,8,1,file)==1 && p->bytes<64*1024*1024);
        p->data=malloc(p->bytes);CHECK(p->data && fread(p->data,1,p->bytes,file)==p->bytes);
    }
    fclose(file);CHECK(packets[0].key);
    CHECK(VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC));
    CFMutableDictionaryRef extensions=dictionary(),atoms=dictionary(),attributes=dictionary(),specification=dictionary();CHECK(extensions && atoms && attributes && specification);
    CFDataRef hvcc=CFDataCreate(NULL,extra,extra_size);CHECK(hvcc);free(extra);
    CFDictionarySetValue(atoms,CFSTR("hvcC"),hvcc);CFRelease(hvcc);
    CFDictionarySetValue(extensions,kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms,atoms);CFRelease(atoms);
    CFDictionarySetValue(specification,kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder,kCFBooleanTrue);
    CFDictionarySetValue(specification,kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder,kCFBooleanTrue);
    uint32_t type=bitDepth==10?(argc==3?kCVPixelFormatType_420YpCbCr10BiPlanarFullRange
                                      :kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange)
                              :kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange;
    CFNumberRef number=CFNumberCreate(NULL,kCFNumberSInt32Type,&type);CHECK(number);CFDictionarySetValue(attributes,kCVPixelBufferPixelFormatTypeKey,number);CFRelease(number);
    CMVideoFormatDescriptionRef format=NULL;CHECK(!CMVideoFormatDescriptionCreate(NULL,kCMVideoCodecType_HEVC,width,height,extensions,&format));CFRelease(extensions);
    Context context={.caller=pthread_self(),.width=width,.height=height,.packed=malloc(frameBytes),
                     .pixelFormat=type,.sampleBytes=sampleBytes};CHECK(context.packed);
    mine_decode_transfer_stats(NULL,&context.initialDownloads,NULL,NULL,NULL);
    VTDecompressionOutputCallbackRecord callback={output,&context};VTDecompressionSessionRef session=NULL;
    CHECK(!VTDecompressionSessionCreate(NULL,format,specification,attributes,&callback,&session));
    CHECK(VTDecompressionSessionCanAcceptFormatDescription(session,format));
    for(unsigned i=0;i<count;i++)CHECK(!feed(session,format,packets+i) && !context.failed);
    CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(session) && context.count==count);
    /* Seek to the prior IDR within the same session, retaining original PTS. */
    context.phase=1;
    for(unsigned i=0;i<32;i++)CHECK(!feed(session,format,packets+i) && !context.failed);
    CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(session) && context.count==count+32);
    VTDecompressionSessionInvalidate(session);
    CHECK(!VTDecompressionSessionCanAcceptFormatDescription(session,format));CFRelease(session);session=NULL;
    CHECK(context.held && !CVPixelBufferLockBaseAddress(context.held,kCVPixelBufferLock_ReadOnly) && CVPixelBufferGetBaseAddressOfPlane(context.held,0));
    CHECK(!CVPixelBufferUnlockBaseAddress(context.held,kCVPixelBufferLock_ReadOnly));CVPixelBufferRelease(context.held);context.held=NULL;
    mine_cv_plane retained;CHECK(!mine_cv_surface_get_plane(context.surface,0,&retained) &&
        !memcmp(retained.data,&context.first_pixel,context.sampleBytes));
    CHECK(IOSurfaceGetPlaneCount(context.surface)==2 && IOSurfaceGetWidth(context.surface)==width && IOSurfaceGetHeight(context.surface)==height &&
        IOSurfaceGetWidthOfPlane(context.surface,1)==width/2 && IOSurfaceGetHeightOfPlane(context.surface,1)==height/2 &&
        IOSurfaceGetBytesPerElementOfPlane(context.surface,1)==2*sampleBytes && IOSurfaceGetPixelFormat(context.surface)==type &&
        IOSurfaceGetBaseAddress(context.surface)==retained.data && IOSurfaceGetAllocSize(context.surface)>=frameBytes);
    CFRelease(context.surface);context.surface=NULL;
    CHECK(!VTDecompressionSessionCreate(NULL,format,specification,attributes,&callback,&session));context.phase=2;
    for(unsigned i=0;i<64;i++)CHECK(!feed(session,format,packets+i) && !context.failed);
    CHECK(!VTDecompressionSessionWaitForAsynchronousFrames(session) && context.count==count+96);
    VTDecompressionSessionInvalidate(session);CFRelease(session);CVPixelBufferRelease(context.held);CFRelease(context.surface);
    CFRelease(attributes);CFRelease(specification);CFRelease(format);
    for(unsigned i=0;i<count;i++)free(packets[i].data);free(packets);free(context.packed);
    CHECK(!fflush(stdout));fprintf(stderr,"videotoolbox-hevc: depth=%u hardware%u=ok seek32=ok rebuild64=ok callbacks=%u guest-thread=ok token-pts=ok retained-frame=ok retained-surface=ok lazy-transfer=ok\n",bitDepth,count,context.count);
    return 0;
}
