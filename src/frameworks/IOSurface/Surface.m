/* SPDX-License-Identifier: MIT -- process-local IOSurface object.
 * External Metal producers use host-owned DMA-BUF leases for GPU composition.
 * CPU storage is materialized only by an explicit CPU access.
 */
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <CoreVideo/CoreVideo.h>
#include <IOKit/IOReturn.h>
#include <mine/half.h>
#include <mine/metal_abi.h>
#include <mine/pixel_abi.h>
#include <math.h>
#include <objc/runtime.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#define SurfaceReadbackTimeout UINT64_C(10000000000)
#define IOSURFACE_KEY(name) \
    const CFStringRef kIOSurface##name = (CFStringRef)@"IOSurface" #name; \
    IOSurfacePropertyKey const IOSurfacePropertyKey##name = @"IOSurface" #name
IOSURFACE_KEY(BytesPerElement);
IOSURFACE_KEY(PixelFormat);
IOSURFACE_KEY(Height);
IOSURFACE_KEY(Width);
IOSURFACE_KEY(BytesPerRow);
IOSURFACE_KEY(PixelSizeCastingAllowed);
#undef IOSURFACE_KEY
const CFStringRef kIOSurfaceAllocSize = (CFStringRef)@"IOSurfaceAllocSize";
const CFStringRef kIOSurfaceCacheMode = (CFStringRef)@"IOSurfaceCacheMode";
const CFStringRef kIOSurfaceIsGlobal = (CFStringRef)@"IOSurfaceIsGlobal";
const CFStringRef kIOSurfaceName = (CFStringRef)@"IOSurfaceName";
const CFStringRef kIOSurfaceColorSpace = (CFStringRef)@"IOSurfaceColorSpace";
const CFStringRef kIOSurfaceICCProfile = (CFStringRef)@"IOSurfaceICCProfile";
const CFStringRef kIOSurfaceElementWidth = (CFStringRef)@"IOSurfaceElementWidth";
const CFStringRef kIOSurfaceElementHeight = (CFStringRef)@"IOSurfaceElementHeight";
const CFStringRef kIOSurfaceOffset = (CFStringRef)@"IOSurfaceOffset";
#define PLANE_KEY(name) const CFStringRef kIOSurfacePlane##name=(CFStringRef)@"IOSurfacePlane" #name
PLANE_KEY(Info);PLANE_KEY(Width);PLANE_KEY(Height);PLANE_KEY(BytesPerElement);
PLANE_KEY(BytesPerRow);PLANE_KEY(Offset);PLANE_KEY(Size);
#undef PLANE_KEY
typedef struct MineSurfacePlane {mine_cv_plane info;size_t offset,size;} MineSurfacePlane;
static _Atomic uint32_t mine_iosurface_ids = 1;
enum { SurfaceBGRA = 'BGRA', SurfaceRGBA = 'RGBA', SurfaceRGBAHalf = 'RGhA', SurfaceRGBAFloat = 'RGfA' };
#include <dispatch/dispatch.h>
#include <mine/ui_gpu_abi.h>
@interface NSObject (MineSurfaceProducer)
- (BOOL)mineCopySurfaceBytes:(void *)bytes length:(NSUInteger)length;
- (int)mineCopySurfaceToHostMemory:(mine_metal_handle)memory;
- (void)mineSurfaceContentsChanged;
- (BOOL)mineZeroCopySurface;
- (BOOL)mineSurfaceReadable;
- (uint64_t)mineSurfaceExternalVersion;
- (uint64_t)mineSurfaceOpenGLCommand;
- (BOOL)mineDrawSurfaceGPU:(uint64_t)renderer state:(const struct mine_ui_gpu_state *)state source:(const struct mine_ui_gpu_rect *)source destination:(const struct mine_ui_gpu_rect *)destination opacity:(float)opacity flip:(BOOL)flip transfer:(uint32_t)transfer;
@end
@interface NSObject (MineSurfaceQueries)
- (uint32_t)mineSurfaceID;
- (BOOL)mineAllowsPixelSizeCasting;
- (int)mineGetPixelPlane:(uint32_t)plane info:(mine_cv_plane *)out;
- (int)mineGetPixelPlane:(uint32_t)plane bytes:(mine_cv_plane *)out writable:(BOOL)writable;
- (int)mineLockExternalSurface:(BOOL)readOnly seed:(uint32_t *)seed;
- (int)mineUnlockExternalSurface:(BOOL)readOnly seed:(uint32_t *)seed;
- (void *)mineExternalSurfaceBaseAddressOfPlane:(uint32_t)plane;
- (uint32_t)mineExternalSurfaceSeed;
@end
@interface MineSurfaceObserver:NSObject {@public __weak id value;}
@end
@implementation MineSurfaceObserver
@end
@interface MineIOSurface : IOSurface {
@public NSUInteger width,height,stride,allocation,bytesPerElement;uint32_t format,surfaceID;NSMutableData *storage;
 MineSurfacePlane *planes;NSUInteger planeCount;
 NSUInteger hostAllocation;
 mine_metal_handle hostMemory;
 BOOL hostReadbackPending,hostReadbackFailed;
 NSUInteger hostPendingGeneration;
 uint64_t hostPendingExternalVersion;
 NSMutableDictionary *values,*resources;NSDictionary *surfaceProperties;NSMutableArray *observers;
 id producer;uint32_t seed;NSUInteger generation,cpuGeneration;BOOL synchronizing,cpuDirty;
 uint64_t synchronizedExternalVersion;unsigned writableLocks,readOnlyLocks,cvWritableMappings;
 IOSurfacePurgeabilityState purgeability;
}
- (BOOL)mineSynchronize;
- (BOOL)minePrepareCPULayer;
- (void)mineSetProducer:(id)value;
- (NSData *)mineCopyLayerPixels;
- (NSUInteger)minePixelVersion;
- (NSUInteger)minePixelWidth;
- (NSUInteger)minePixelHeight;
- (uint32_t)minePixelFormat;
- (NSUInteger)minePixelBytesPerRow;
- (void *)minePixelBaseAddress;
- (BOOL)mineHasGPUProducer;
- (uint64_t)mineSurfaceOpenGLCommand;
- (id)mineCopyMetalProducer;
@end
@implementation MineIOSurface
- (instancetype)init {
 if((self=[super init])){
  values=[NSMutableDictionary new];resources=[NSMutableDictionary new];observers=[NSMutableArray new];
  uint32_t next=atomic_fetch_add_explicit(&mine_iosurface_ids,1,memory_order_relaxed);
  surfaceID=next?next:atomic_fetch_add_explicit(&mine_iosurface_ids,1,memory_order_relaxed);
 }
 return self;
}
- (uint32_t)mineSurfaceID { return surfaceID; }
- (id)mineSharedBackingForKey:(id)key{return resources[key];}
- (void)mineSetSharedBacking:(id)value forKey:(id)key{resources[key]=value;}
- (void)mineAddContentsObserver:(id)value {@synchronized(self){for(MineSurfaceObserver *o in observers)if(o->value==value)return;MineSurfaceObserver *o=[MineSurfaceObserver new];o->value=value;[observers addObject:o];[o release];}}
- (void)mineRemoveContentsObserver:(id)value {@synchronized(self){for(MineSurfaceObserver *o in [[observers copy]autorelease])if(!o->value||o->value==value)[observers removeObjectIdenticalTo:o];}}
- (void)mineSetProducer:(id)value {
 NSArray *pending;@synchronized(self){if(value==producer)return;[producer release];producer=[value retain];cpuDirty=NO;synchronizedExternalVersion=0;seed++;generation++;pending=[observers copy];}
 for(MineSurfaceObserver *o in pending){__weak id target=o->value;if([NSThread isMainThread])[target mineSurfaceContentsChanged];else dispatch_async(dispatch_get_main_queue(),^{[target mineSurfaceContentsChanged];});}[pending release];
}
- (BOOL)mineSynchronize {
 @synchronized(self){
 if(!storage) {
    hostAllocation=0;
    if(format==SurfaceBGRA||format==SurfaceRGBA) {
        void *bytes=NULL;
        if(!mine_host_metal_surface_memory_create(allocation,&hostMemory,&bytes,&hostAllocation)) {
            storage=[[NSMutableData alloc]initWithBytesNoCopy:bytes length:allocation freeWhenDone:NO];
            if(!storage) {
                mine_host_metal_surface_memory_release(hostMemory);
                hostMemory=0;
                hostAllocation=0;
            }
        }
    }
    if(!storage)storage=[[NSMutableData alloc]initWithLength:allocation];
    if(purgeability==IOSurfacePurgeabilityStateEmpty)purgeability=IOSurfacePurgeabilityStateNonVolatile;
 }
 if(!storage)return NO;
 if(hostReadbackFailed)return NO;
 if([producer respondsToSelector:@selector(mineSurfaceReadable)]&&![producer mineSurfaceReadable])return NO;
 uint64_t externalVersion=[producer respondsToSelector:@selector(mineSurfaceExternalVersion)]?[producer mineSurfaceExternalVersion]:0;
 if(hostReadbackPending) {
    int result=mine_host_metal_surface_memory_wait(hostMemory,SurfaceReadbackTimeout);
    if(result) {
        if(result!=MINE_METAL_TIMEOUT)hostReadbackFailed=YES;
        return NO;
    }
    hostReadbackPending=NO;
    cpuGeneration=hostPendingGeneration;
    synchronizedExternalVersion=hostPendingExternalVersion;
 }
 if(!producer||(cpuGeneration==generation&&externalVersion==synchronizedExternalVersion))return YES;if(synchronizing)return NO;synchronizing=YES;
 BOOL ok=NO;
 @try {
    int result=MINE_METAL_UNSUPPORTED;
    if(hostMemory&&!writableLocks&&!readOnlyLocks&&!cvWritableMappings&&
       [producer respondsToSelector:@selector(mineCopySurfaceToHostMemory:)]) {
        result=[producer mineCopySurfaceToHostMemory:hostMemory];
        if(result==MINE_METAL_TIMEOUT) {
            hostReadbackPending=YES;
            hostPendingGeneration=generation;
            hostPendingExternalVersion=externalVersion;
        } else if(result!=MINE_METAL_OK&&result!=MINE_METAL_UNSUPPORTED)hostReadbackFailed=YES;
    }
    ok=result==MINE_METAL_OK||
       (result==MINE_METAL_UNSUPPORTED&&[producer mineCopySurfaceBytes:storage.mutableBytes length:storage.length]);
 }
 @finally{synchronizing=NO;}
 if(ok){cpuGeneration=generation;synchronizedExternalVersion=externalVersion;}
 return ok;
 }
}
- (BOOL)minePrepareCPULayer{return [self mineSynchronize];}
- (BOOL)mineHasGPUProducer {@synchronized(self){return [producer respondsToSelector:@selector(mineZeroCopySurface)]&&[producer mineZeroCopySurface];}}
- (uint64_t)mineSurfaceOpenGLCommand {
 @synchronized(self){return [producer respondsToSelector:_cmd]?[producer mineSurfaceOpenGLCommand]:0;}
}
- (id)mineCopyMetalProducer {
 @synchronized(self){return (writableLocks||cvWritableMappings) ? nil : [producer retain];}
}
- (void *)mineBeginCVWrite {
 @synchronized(self) {
    if(![self mineSynchronize])return NULL;
    cvWritableMappings++;
    return storage.mutableBytes;
 }
}
- (void)mineEndCVWrite {
 @synchronized(self) {
    cvWritableMappings--;
    [self mineMarkCPUPixelChanges];
 }
}
- (void)mineWithSharedPixelBytes:(void (^)(const void *, size_t))read {
 @synchronized(self) {
    // Read only the current, already materialized CPU allocation. The caller
    // finishes consuming it before releasing this lease to other aliases.
    if(!producer && !writableLocks && !cvWritableMappings && storage && hostAllocation)
        read(storage.bytes,hostAllocation);
 }
}
- (uint32_t)mineDisplayTransfer {
 id name=values[(id)kIOSurfaceColorSpace];
 if([name isEqual:@"kCGColorSpaceLinearSRGB"]||[name isEqual:@"kCGColorSpaceExtendedLinearSRGB"])
    return MINE_UI_IMAGE_LINEAR_SRGB;
 return MINE_UI_IMAGE_DISPLAY_ENCODED;
}
- (BOOL)mineDrawLayerGPU:(uint64_t)renderer state:(const struct mine_ui_gpu_state *)state source:(const struct mine_ui_gpu_rect *)source destination:(const struct mine_ui_gpu_rect *)destination opacity:(float)opacity flip:(BOOL)flip {
 @synchronized(self){return [self mineHasGPUProducer]&&[producer mineDrawSurfaceGPU:renderer state:state source:source destination:destination opacity:opacity flip:flip transfer:[self mineDisplayTransfer]];}
}
- (NSUInteger)minePixelVersion{@synchronized(self){return generation;}}
- (NSUInteger)minePixelWidth{return width;}
- (NSUInteger)minePixelHeight{return height;}
- (uint32_t)minePixelFormat{return format;}
- (NSUInteger)minePixelBytesPerRow{return stride;}
- (void *)minePixelBaseAddress{return [self mineSynchronize]?storage.mutableBytes:NULL;}
- (const void *)minePixelBytesForUpload:(NSUInteger *)version {
    if(!cpuDirty||!storage)return NULL;
    *version=cpuGeneration;
    return storage.bytes;
}
- (void)mineMarkCPUPixelChanges {
    @synchronized(self) {
        [producer release];
        producer=nil;
        seed++;
        cpuGeneration=++generation;
        cpuDirty=YES;
    }
}
- (int)mineGetPixelPlane:(uint32_t)plane info:(mine_cv_plane *)out {
    if(!out || (planeCount ? plane>=planeCount : plane!=0))return -1;
    if(planeCount) {*out=planes[plane].info;return 0;}
    *out=(mine_cv_plane){.width=width,.height=height,.bytes_per_row=stride,.bytes_per_element=bytesPerElement,.pixel_format=format};
    return 0;
}
- (int)mineGetPixelPlane:(uint32_t)plane bytes:(mine_cv_plane *)out writable:(BOOL)writable {
    if([self mineGetPixelPlane:plane info:out])return -1;
    @synchronized(self) {
        out->data=[self minePixelBaseAddress];
        if(!out->data)return -1;
        if(planeCount)out->data+=planes[plane].offset;
        if(writable)[self mineMarkCPUPixelChanges];
    }
    return 0;
}
static float halfComponent(uint16_t bits) {
 float value=mine_half_to_float(bits);
 return isnan(value)?0:value;
}
static float unitFloat(float value) {return fmaxf(0,fminf(1,value));}
static unsigned char displayByte(float value) {return (unsigned char)(unitFloat(value)*255+.5f);}
static unsigned char displayColor(float value,float alpha,BOOL linear) {
 if(!linear)return displayByte(value);
 if(alpha<=0)return 0;
 value=unitFloat(value/alpha);
 float encoded=value<=.0031308f ? 12.92f*value : 1.055f*powf(value,1.f/2.4f)-.055f;
 return displayByte(encoded*alpha);
}
- (NSData *)mineCopyLayerPixels {
 @synchronized(self){
 if(![self mineSynchronize])return nil;
 if(planeCount) {
    if(format!=kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange && format!=kCVPixelFormatType_420YpCbCr8BiPlanarFullRange &&
       format!=kCVPixelFormatType_420YpCbCr8Planar)return nil;
    NSMutableData *result=[NSMutableData dataWithLength:width*height*4];if(!result)return nil;
    unsigned char *dst=result.mutableBytes; const unsigned char *base=storage.bytes;
    BOOL full=format==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    for(NSUInteger row=0;row<height;row++) {
        const uint8_t *y=base+planes[0].offset+row*planes[0].info.bytes_per_row;
        const uint8_t *cb=base+planes[1].offset+(row/2)*planes[1].info.bytes_per_row;
        const uint8_t *cr=planeCount==3 ? base+planes[2].offset+(row/2)*planes[2].info.bytes_per_row : cb+1;
        for(NSUInteger col=0;col<width;col++) {
            NSUInteger chroma=(col/2)*(planeCount==3?1:2);
            float luma=full?y[col]/255.f:(y[col]-16)/219.f;
            float u=(cb[chroma]-128)/(full?255.f:224.f),v=(cr[chroma]-128)/(full?255.f:224.f);
            dst[0]=displayByte(luma+1.772f*u);dst[1]=displayByte(luma-.344136f*u-.714136f*v);
            dst[2]=displayByte(luma+1.402f*v);dst[3]=255;dst+=4;
        }
    }
    return [result copy];
 }
 NSMutableData *pixels=[NSMutableData dataWithLength:width*height*4];
 BOOL linear=[self mineDisplayTransfer]==MINE_UI_IMAGE_LINEAR_SRGB;
 for(NSUInteger y=0;y<height;y++){const unsigned char *src=(const unsigned char *)storage.bytes+y*stride;unsigned char *dst=(unsigned char *)pixels.mutableBytes+y*width*4;
  if(format==SurfaceBGRA&&!linear)memcpy(dst,src,width*4);
  else if(format==SurfaceRGBAHalf||format==SurfaceRGBAFloat)for(NSUInteger x=0;x<width;x++){
   float rgba[4];
   if(format==SurfaceRGBAFloat)memcpy(rgba,src+x*16,sizeof(rgba));
   else {uint16_t half[4];memcpy(half,src+x*8,sizeof(half));for(unsigned c=0;c<4;++c)rgba[c]=halfComponent(half[c]);}
   float alpha=unitFloat(rgba[3]);
   dst[x*4]=displayColor(rgba[2],alpha,linear);dst[x*4+1]=displayColor(rgba[1],alpha,linear);
   dst[x*4+2]=displayColor(rgba[0],alpha,linear);dst[x*4+3]=displayByte(alpha);
  }else {
   unsigned blue=0,green=1,red=2,alphaIndex=3;
   if(format==SurfaceRGBA){blue=2;red=0;}
   if(format==kCVPixelFormatType_32ARGB){blue=3;green=2;red=1;alphaIndex=0;}
   for(NSUInteger x=0;x<width;x++){
    const unsigned char *pixel=src+x*4;float alpha=pixel[alphaIndex]/255.f;
    dst[x*4]=displayColor(pixel[blue]/255.f,alpha,linear);dst[x*4+1]=displayColor(pixel[green]/255.f,alpha,linear);
    dst[x*4+2]=displayColor(pixel[red]/255.f,alpha,linear);dst[x*4+3]=pixel[alphaIndex];
   }
  }}
 return [pixels copy];
 }
}
- (void)dealloc {free(planes);[producer release];[storage release];if(hostMemory)mine_host_metal_surface_memory_release(hostMemory);[values release];[resources release];[surfaceProperties release];[observers release];[super dealloc];}
@end
static MineIOSurface *own(IOSurfaceRef s){return s&&[(id)s isKindOfClass:MineIOSurface.class]?(MineIOSurface *)s:nil;}
static BOOL isSurface(IOSurfaceRef s){return s&&[(id)s isKindOfClass:IOSurface.class];}
static NSUInteger number(NSDictionary *d,NSString *k){id n=d[k];return [n isKindOfClass:NSNumber.class]?[n unsignedLongLongValue]:0;}
IOSurfaceRef IOSurfaceCreate(CFDictionaryRef properties) {
 NSDictionary *d=(NSDictionary *)properties;if(![d isKindOfClass:NSDictionary.class])return NULL;
 NSUInteger w=number(d,@"IOSurfaceWidth"),h=number(d,@"IOSurfaceHeight"),bpe=number(d,@"IOSurfaceBytesPerElement"),row=number(d,@"IOSurfaceBytesPerRow"),size=number(d,@"IOSurfaceAllocSize");uint32_t fmt=number(d,@"IOSurfacePixelFormat");
 if(!w||!h||w>16384||h>16384)return NULL;
 NSArray *layout=d[(id)kIOSurfacePlaneInfo];
 MineIOSurface *s=[MineIOSurface new];if(!s)return NULL;
 if(layout) {
    NSUInteger count=[layout isKindOfClass:NSArray.class]?layout.count:0;
    if(!count||count>32){[s release];return NULL;}
    BOOL biplanar=fmt==kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || fmt==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    BOOL y420=biplanar||fmt==kCVPixelFormatType_420YpCbCr8Planar;
    if(y420 && count!=(biplanar?2u:3u)){[s release];return NULL;}
    s->planes=calloc(count,sizeof(*s->planes));if(!s->planes){[s release];return NULL;}
    s->planeCount=count;NSUInteger end=0;
    for(NSUInteger i=0;i<count;i++) {
        NSDictionary *v=layout[i];if(![v isKindOfClass:NSDictionary.class]){[s release];return NULL;}
        NSUInteger pw=number(v,(id)kIOSurfacePlaneWidth),ph=number(v,(id)kIOSurfacePlaneHeight);
        NSUInteger pb=number(v,(id)kIOSurfacePlaneBytesPerElement),pr=number(v,(id)kIOSurfacePlaneBytesPerRow);
        NSUInteger offset=v[(id)kIOSurfacePlaneOffset]?number(v,(id)kIOSurfacePlaneOffset):end;
        NSUInteger n=number(v,(id)kIOSurfacePlaneSize);
        if(!pw||!ph||pw>16384||ph>16384||!pb||pb>UINT32_MAX||
           (y420&&(pw!=(i?(w+1)/2:w)||ph!=(i?(h+1)/2:h)||pb!=(biplanar&&i?2u:1u)))){[s release];return NULL;}
        if(!pr)pr=pw*pb;
        if(pr<pw*pb||pr>UINT32_MAX||pr>268435456/ph){[s release];return NULL;}
        if(!n)n=pr*ph;
        if(n<pr*ph||n>268435456||offset>268435456-n){[s release];return NULL;}
        for(NSUInteger previous=0;previous<i;previous++) {
            MineSurfacePlane other=s->planes[previous];
            if(other.offset<offset+n && offset<other.offset+other.size){[s release];return NULL;}
        }
        s->planes[i]=(MineSurfacePlane){{NULL,pw,ph,pr,pb,fmt},offset,n};
        if(offset+n>end)end=offset+n;
    }
    if(!size)size=end;
    if(size<end||size>268435456){[s release];return NULL;}
    bpe=s->planes[0].info.bytes_per_element;row=s->planes[0].info.bytes_per_row;
 }else {
    if(!((bpe==4&&(fmt==SurfaceBGRA||fmt==SurfaceRGBA||fmt==kCVPixelFormatType_32ARGB))||
         (bpe==8&&fmt==SurfaceRGBAHalf)||(bpe==16&&fmt==SurfaceRGBAFloat))){[s release];return NULL;}
    if(!row)row=w*bpe;if(row<w*bpe||row>SIZE_MAX/h){[s release];return NULL;}
    if(!size)size=row*h;if(size<row*h||size>268435456){[s release];return NULL;}
 }
 s->width=w;s->height=h;s->stride=row;s->allocation=size;s->format=fmt;s->bytesPerElement=bpe;
 s->surfaceProperties=[d copy];[s->values addEntriesFromDictionary:d];
 return (IOSurfaceRef)s;
}
CFTypeID IOSurfaceGetTypeID(void) { return (CFTypeID)IOSurface.class; }
IOSurfaceID IOSurfaceGetID(IOSurfaceRef ref) {
 MineIOSurface *s=own(ref);
 if(s)return s->surfaceID;
 if(ref&&[(id)ref respondsToSelector:@selector(mineSurfaceID)])return [(id)ref mineSurfaceID];
 return 0;
}
Boolean IOSurfaceAllowsPixelSizeCasting(IOSurfaceRef ref) {
 MineIOSurface *s=own(ref);
 if(s){id v=s->surfaceProperties[(id)kIOSurfacePixelSizeCastingAllowed];if([v isKindOfClass:NSNumber.class])return [v boolValue];return YES;}
 if(ref&&[(id)ref respondsToSelector:@selector(mineAllowsPixelSizeCasting)])return [(id)ref mineAllowsPixelSizeCasting];
 return YES;
}
size_t IOSurfaceAlignProperty(CFStringRef property,size_t value) {
 if(!property)return value;NSUInteger alignment=[(id)property isEqual:@"IOSurfaceBytesPerRow"]?64:1;
 return value>SIZE_MAX-(alignment-1)?0:(value+alignment-1)&~(alignment-1);
}
void IOSurfaceSetValue(IOSurfaceRef ref,CFStringRef key,CFTypeRef value){
 if(!isSurface(ref)||!key)return;
 MineIOSurface *s=own(ref);
 @synchronized((id)ref){
    NSMutableDictionary *values=s?s->values:objc_getAssociatedObject((id)ref,@selector(allAttachments));
    if(!values&&value){values=[NSMutableDictionary dictionary];objc_setAssociatedObject((id)ref,@selector(allAttachments),values,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
    id previous=values[(id)key];
    if(previous==(id)value||[previous isEqual:(id)value])return;
    if(value)values[(id)key]=(id)value;else[values removeObjectForKey:(id)key];
    if(s&&[(id)key isEqual:(id)kIOSurfaceColorSpace]){
        if(s->cpuGeneration==s->generation)s->cpuGeneration++;
        s->generation++;
    }
 }
}
CFTypeRef IOSurfaceCopyValue(IOSurfaceRef ref,CFStringRef key){
    if(!isSurface(ref)||!key)return NULL;
    MineIOSurface *s=own(ref);
    @synchronized((id)ref){
        NSDictionary *values=s?s->values:objc_getAssociatedObject((id)ref,@selector(allAttachments));
        return (CFTypeRef)[values[(id)key]retain];
    }
}
static int plane(IOSurfaceRef surface,size_t index,mine_cv_plane *out){
    id object=(id)surface;
    return index>UINT32_MAX||![object respondsToSelector:@selector(mineGetPixelPlane:info:)] ? -1 :
        [object mineGetPixelPlane:(uint32_t)index info:out];
}
size_t IOSurfaceGetWidthOfPlane(IOSurfaceRef s,size_t i){mine_cv_plane p;return plane(s,i,&p)?0:p.width;}
size_t IOSurfaceGetHeightOfPlane(IOSurfaceRef s,size_t i){mine_cv_plane p;return plane(s,i,&p)?0:p.height;}
size_t IOSurfaceGetBytesPerRowOfPlane(IOSurfaceRef s,size_t i){mine_cv_plane p;return plane(s,i,&p)?0:p.bytes_per_row;}
size_t IOSurfaceGetBytesPerElementOfPlane(IOSurfaceRef s,size_t i){mine_cv_plane p;return plane(s,i,&p)?0:p.bytes_per_element;}
void *IOSurfaceGetBaseAddressOfPlane(IOSurfaceRef s,size_t i){
    MineIOSurface *a=own(s);
    if(a) {
        if(a->planeCount ? i>=a->planeCount : i!=0)return NULL;
        uint8_t *base=[a minePixelBaseAddress];
        return base && a->planeCount ? base+a->planes[i].offset : base;
    }
    id object=(id)s;
    if(i<=UINT32_MAX&&[object respondsToSelector:@selector(mineExternalSurfaceBaseAddressOfPlane:)])
        return [object mineExternalSurfaceBaseAddressOfPlane:(uint32_t)i];
    mine_cv_plane p;
    return i>UINT32_MAX||![object respondsToSelector:@selector(mineGetPixelPlane:bytes:writable:)]||
        [object mineGetPixelPlane:(uint32_t)i bytes:&p writable:YES] ? NULL : (void *)p.data;
}
size_t IOSurfaceGetPlaneCount(IOSurfaceRef s) {
    MineIOSurface *a=own(s);if(a)return a->planeCount;
    mine_cv_plane p;if(plane(s,0,&p))return 0;
    switch(p.pixel_format) {
    case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
    case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
    case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
    case kCVPixelFormatType_422YpCbCr10BiPlanarVideoRange:
    case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:return 2;
    case kCVPixelFormatType_420YpCbCr8Planar:return 3;
    default:return 0;
    }
}
size_t IOSurfaceGetWidth(IOSurfaceRef s){MineIOSurface *a=own(s);return a?a->width:IOSurfaceGetWidthOfPlane(s,0);}
size_t IOSurfaceGetHeight(IOSurfaceRef s){MineIOSurface *a=own(s);return a?a->height:IOSurfaceGetHeightOfPlane(s,0);}
size_t IOSurfaceGetBytesPerRow(IOSurfaceRef s){return IOSurfaceGetBytesPerRowOfPlane(s,0);}
size_t IOSurfaceGetBytesPerElement(IOSurfaceRef s){return IOSurfaceGetBytesPerElementOfPlane(s,0);}
size_t IOSurfaceGetAllocSize(IOSurfaceRef s){MineIOSurface *a=own(s);if(a)return a->allocation;size_t count=IOSurfaceGetPlaneCount(s);if(!count)return IOSurfaceGetBytesPerRow(s)*IOSurfaceGetHeight(s);size_t n=0;for(size_t i=0;i<count;i++)n+=IOSurfaceGetBytesPerRowOfPlane(s,i)*IOSurfaceGetHeightOfPlane(s,i);return n;}
uint32_t IOSurfaceGetPixelFormat(IOSurfaceRef s){MineIOSurface *a=own(s);if(a)return a->format;mine_cv_plane p;return plane(s,0,&p)?0:p.pixel_format;}
void *IOSurfaceGetBaseAddress(IOSurfaceRef s){MineIOSurface *a=own(s);return a?[a minePixelBaseAddress]:IOSurfaceGetBaseAddressOfPlane(s,0);}
int IOSurfaceLock(IOSurfaceRef s,uint32_t options,uint32_t *seed) {
    MineIOSurface *a=own(s);
    if(options&~1u)return kIOReturnUnsupported;
    if(!a) {
        if(![(id)s respondsToSelector:@selector(mineLockExternalSurface:seed:)])return kIOReturnUnsupported;
        return [(id)s mineLockExternalSurface:(options&1)!=0 seed:seed];
    }
    @synchronized(a) {
        if(![a mineSynchronize])return (int)0xe00002bc;
        if(options&1)a->readOnlyLocks++;else a->writableLocks++;
        if(seed)*seed=a->seed;
    }
    return 0;
}
int IOSurfaceUnlock(IOSurfaceRef s,uint32_t options,uint32_t *seed) {
    MineIOSurface *a=own(s);
    if(options&~1u)return kIOReturnUnsupported;
    if(!a) {
        if(![(id)s respondsToSelector:@selector(mineUnlockExternalSurface:seed:)])return kIOReturnUnsupported;
        return [(id)s mineUnlockExternalSurface:(options&1)!=0 seed:seed];
    }
    @synchronized(a) {
        if(options&1) {
            if(!a->readOnlyLocks)return kIOReturnBadArgument;
            a->readOnlyLocks--;
        } else {
            if(!a->writableLocks)return kIOReturnBadArgument;
            a->writableLocks--;
            [a mineMarkCPUPixelChanges];
        }
        if(seed)*seed=a->seed;
    }
    return 0;
}

void IOSurfaceRemoveValue(IOSurfaceRef ref,CFStringRef key){IOSurfaceSetValue(ref,key,NULL);}

int IOSurfaceSetPurgeable(IOSurfaceRef ref,uint32_t state,uint32_t *oldState) {
    if(!isSurface(ref))return kIOReturnBadArgument;
    IOSurfacePurgeabilityState previous;
    int status=[(IOSurface *)ref setPurgeable:(IOSurfacePurgeabilityState)state oldState:oldState?&previous:NULL];
    if(!status && oldState)*oldState=previous;return status;
}
static char surfaceUseCount;
int32_t IOSurfaceGetUseCount(IOSurfaceRef ref) {
    if(!ref)return 0;
    @synchronized((id)ref) {
        return [objc_getAssociatedObject((id)ref,&surfaceUseCount) intValue];
    }
}
static void changeUseCount(IOSurfaceRef ref,int delta) {
    if(!ref)return;
    @autoreleasepool {
        @synchronized((id)ref) {
            int32_t count=IOSurfaceGetUseCount(ref);
            if((delta>0&&count==INT32_MAX)||(delta<0&&!count))return;
            count+=delta;
            objc_setAssociatedObject((id)ref,&surfaceUseCount,count ? @(count) : nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}
void IOSurfaceIncrementUseCount(IOSurfaceRef ref) { changeUseCount(ref,1); }
void IOSurfaceDecrementUseCount(IOSurfaceRef ref) { changeUseCount(ref,-1); }
Boolean IOSurfaceIsInUse(IOSurfaceRef ref) { return IOSurfaceGetUseCount(ref)!=0; }
uint32_t IOSurfaceGetSeed(IOSurfaceRef ref) {
    MineIOSurface *surface=own(ref);
    if(!surface)return [(id)ref respondsToSelector:@selector(mineExternalSurfaceSeed)]?
        [(id)ref mineExternalSurfaceSeed]:0;
    @synchronized(surface) { return surface->seed; }
}

@implementation IOSurface
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithProperties:(NSDictionary<IOSurfacePropertyKey,id> *)properties {
    IOSurface *surface=(IOSurface *)IOSurfaceCreate((CFDictionaryRef)properties);
    [self release];
    return surface;
}
- (size_t)width { return IOSurfaceGetWidth((IOSurfaceRef)self); }
- (size_t)height { return IOSurfaceGetHeight((IOSurfaceRef)self); }
- (size_t)allocationSize { return IOSurfaceGetAllocSize((IOSurfaceRef)self); }
- (size_t)bytesPerRow { return IOSurfaceGetBytesPerRow((IOSurfaceRef)self); }
- (size_t)bytesPerElement { return IOSurfaceGetBytesPerElement((IOSurfaceRef)self); }
- (size_t)planeCount { return IOSurfaceGetPlaneCount((IOSurfaceRef)self); }
- (uint32_t)pixelFormat { return IOSurfaceGetPixelFormat((IOSurfaceRef)self); }
- (IOSurfaceID)surfaceID { return IOSurfaceGetID((IOSurfaceRef)self); }
- (BOOL)allowsPixelSizeCasting { return IOSurfaceAllowsPixelSizeCasting((IOSurfaceRef)self); }
- (BOOL)isInUse { return IOSurfaceIsInUse((IOSurfaceRef)self); }
- (BOOL)inUse { return self.isInUse; }
- (int32_t)localUseCount { return IOSurfaceGetUseCount((IOSurfaceRef)self); }
- (uint32_t)seed { return IOSurfaceGetSeed((IOSurfaceRef)self); }
- (void *)baseAddress { return IOSurfaceGetBaseAddress((IOSurfaceRef)self); }
- (size_t)widthOfPlaneAtIndex:(size_t)plane { return IOSurfaceGetWidthOfPlane((IOSurfaceRef)self,plane); }
- (size_t)heightOfPlaneAtIndex:(size_t)plane { return IOSurfaceGetHeightOfPlane((IOSurfaceRef)self,plane); }
- (size_t)bytesPerRowOfPlaneAtIndex:(size_t)plane { return IOSurfaceGetBytesPerRowOfPlane((IOSurfaceRef)self,plane); }
- (size_t)bytesPerElementOfPlaneAtIndex:(size_t)plane { return IOSurfaceGetBytesPerElementOfPlane((IOSurfaceRef)self,plane); }
- (void *)baseAddressOfPlaneAtIndex:(size_t)plane { return IOSurfaceGetBaseAddressOfPlane((IOSurfaceRef)self,plane); }
- (size_t)elementWidth {
    MineIOSurface *surface=own((IOSurfaceRef)self);
    return surface ? number(surface->surfaceProperties,(NSString *)kIOSurfaceElementWidth) ?: 1 : 1;
}
- (size_t)elementHeight {
    MineIOSurface *surface=own((IOSurfaceRef)self);
    return surface ? number(surface->surfaceProperties,(NSString *)kIOSurfaceElementHeight) ?: 1 : 1;
}
- (size_t)elementWidthOfPlaneAtIndex:(size_t)plane {
    return [self widthOfPlaneAtIndex:plane] ? (plane==0 ? self.elementWidth : 1) : 0;
}
- (size_t)elementHeightOfPlaneAtIndex:(size_t)plane {
    return [self heightOfPlaneAtIndex:plane] ? (plane==0 ? self.elementHeight : 1) : 0;
}
- (int)lockWithOptions:(IOSurfaceLockOptions)options seed:(uint32_t *)seed {
    return IOSurfaceLock((IOSurfaceRef)self,options,seed);
}
- (int)unlockWithOptions:(IOSurfaceLockOptions)options seed:(uint32_t *)seed {
    return IOSurfaceUnlock((IOSurfaceRef)self,options,seed);
}
- (void)incrementUseCount { IOSurfaceIncrementUseCount((IOSurfaceRef)self); }
- (void)decrementUseCount { IOSurfaceDecrementUseCount((IOSurfaceRef)self); }
- (id)attachmentForKey:(NSString *)key {
    return [(id)IOSurfaceCopyValue((IOSurfaceRef)self,(CFStringRef)key) autorelease];
}
- (void)setAttachment:(id)value forKey:(NSString *)key {
    if([key isKindOfClass:NSString.class])IOSurfaceSetValue((IOSurfaceRef)self,(CFStringRef)key,(CFTypeRef)value);
}
- (NSDictionary *)allAttachments {
    MineIOSurface *surface=own((IOSurfaceRef)self);
    @synchronized(self) {
        NSDictionary *values=surface?surface->values:objc_getAssociatedObject(self,@selector(allAttachments));
        return [[values copy] autorelease];
    }
}
- (void)setAllAttachments:(NSDictionary *)attachments {
    if(attachments&&![attachments isKindOfClass:NSDictionary.class])return;
    @synchronized(self) {
        NSDictionary *before=[self allAttachments];
        for(NSString *key in before)if(!attachments[key])[self removeAttachmentForKey:key];
        for(NSString *key in attachments)[self setAttachment:attachments[key] forKey:key];
    }
}
- (void)removeAttachmentForKey:(NSString *)key { [self setAttachment:nil forKey:key]; }
- (void)removeAllAttachments { [self setAllAttachments:nil]; }
- (int)setPurgeable:(IOSurfacePurgeabilityState)state oldState:(IOSurfacePurgeabilityState *)oldState {
    MineIOSurface *surface=own((IOSurfaceRef)self);
    if(!surface)return kIOReturnUnsupported;
    if(state>IOSurfacePurgeabilityStateKeepCurrent)return kIOReturnBadArgument;
    @synchronized(surface) {
        if(oldState)*oldState=surface->purgeability;
        if(state==IOSurfacePurgeabilityStateKeepCurrent)return 0;
        if(surface->producer||surface->writableLocks||surface->readOnlyLocks||
           surface->cvWritableMappings||surface->hostReadbackPending||self.isInUse)
            return kIOReturnUnsupported;

        surface->purgeability=state;
        if(state==IOSurfacePurgeabilityStateEmpty) {
            [surface->storage release];surface->storage=nil;
            if(surface->hostMemory) {
                mine_host_metal_surface_memory_release(surface->hostMemory);
                surface->hostMemory=0;
                surface->hostAllocation=0;
            }
            surface->cpuDirty=NO;
            surface->generation++;
            surface->seed++;
        }
    }
    return 0;
}
- (Class)classForCoder { return IOSurface.class; }
- (void)encodeWithCoder:(NSCoder *)coder {
    MineIOSurface *surface=own((IOSurfaceRef)self);
    if(!surface) { [coder encodeBool:NO forKey:@"MineIOSurface.storage"]; return; }
    @synchronized(surface) {
        BOOL readable=[surface mineSynchronize];
        [coder encodeBool:readable forKey:@"MineIOSurface.storage"];
        if(!readable)return;
        [coder encodeObject:surface->surfaceProperties forKey:@"MineIOSurface.properties"];
        [coder encodeObject:[self allAttachments] forKey:@"MineIOSurface.attachments"];
        [coder encodeObject:surface->storage forKey:@"MineIOSurface.bytes"];
    }
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if(![coder decodeBoolForKey:@"MineIOSurface.storage"]) { [self release];return nil; }
    NSSet *classes=[NSSet setWithObjects:NSDictionary.class,NSArray.class,NSString.class,NSNumber.class,NSData.class,nil];
    NSDictionary *properties=[coder decodeObjectOfClasses:classes forKey:@"MineIOSurface.properties"];
    NSDictionary *attachments=[coder decodeObjectOfClasses:classes forKey:@"MineIOSurface.attachments"];
    NSData *bytes=[coder decodeObjectOfClass:NSData.class forKey:@"MineIOSurface.bytes"];
    self=[self initWithProperties:properties];
    if(!self||!bytes||bytes.length!=self.allocationSize) { [self release];return nil; }
    void *destination=self.baseAddress;
    if(!destination) { [self release];return nil; }
    memcpy(destination,bytes.bytes,bytes.length);
    [(MineIOSurface *)self mineMarkCPUPixelChanges];
    [self setAllAttachments:attachments];
    return self;
}
@end

#include <pthread.h>
static pthread_mutex_t mine_port_lock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableArray *mine_port_registry;
static uint32_t mine_port_next = 0x10000;
static NSString *const mine_port_entry_token = @"minePortToken";
static NSString *const mine_port_entry_surface = @"minePortSurface";

mach_port_t IOSurfaceCreateMachPort(IOSurfaceRef buffer, CFDictionaryRef properties) {
    (void)properties;
    if (!isSurface(buffer)) return 0;
    pthread_mutex_lock(&mine_port_lock);
    if (!mine_port_registry) mine_port_registry = [NSMutableArray new];
    if (mine_port_next < 0x10000) mine_port_next = 0x10000;
    uint32_t token = mine_port_next++;
    [mine_port_registry addObject:@{mine_port_entry_token : @(token), mine_port_entry_surface : (id)buffer}];
    pthread_mutex_unlock(&mine_port_lock);
    CFRetain(buffer);
    return (mach_port_t)token;
}

IOSurfaceRef IOSurfaceLookupFromMachPort(mach_port_t port) {
    pthread_mutex_lock(&mine_port_lock);
    IOSurfaceRef result = NULL;
    for (NSDictionary *entry in mine_port_registry) {
        if ([entry[mine_port_entry_token] unsignedIntValue] == (uint32_t)port) {
            result = (IOSurfaceRef)CFRetain(entry[mine_port_entry_surface]);
            break;
        }
    }
    pthread_mutex_unlock(&mine_port_lock);
    return result;
}
