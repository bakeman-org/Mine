/* SPDX-License-Identifier: MIT -- real drawable resources over existing Metal
 * IOSurface targets; no alternative application renderer or fake completion.
 */
#import <QuartzCore/CAMetalLayer.h>
#import <IOSurface/IOSurface.h>
#import "CAAnimationPrivate.h"
#include <dispatch/dispatch.h>
#include <mine/metal_abi.h>
#include <pthread.h>
#include <time.h>
#include <unistd.h>
#include <stdlib.h>
#include <math.h>
#include <stdio.h>
typedef struct {
 pthread_mutex_t lock;
 pthread_cond_t available;
 id pendingSurface;
 BOOL publicationScheduled;
 BOOL failed;
} DrawableSync;
@interface NSObject (MineDrawableSurfaceProducer)
- (id)mineCopyMetalProducer;
- (uint64_t)mineSurfaceMetalCommand;
@end
static void invalid(NSString*s){[[NSException exceptionWithName:NSInvalidArgumentException reason:s userInfo:nil]raise];}
@interface CAMetalLayer (MineDrawable)
- (void)mineReturnTexture:(MTLTexture*)texture extent:(CGSize)extent format:(NSUInteger)format identifier:(NSUInteger)identifier composited:(BOOL)composited;
- (void)mineFailDrawablePool;
- (void)minePresentSurface:(id)surface;
- (void)mineEnqueuePresentationSurface:(id)surface;
- (void)mineCommitPendingPresentation;
@end
@interface MineCAMetalDrawable:NSObject <CAMetalDrawable> {
 CAMetalLayer *_layer;MTLTexture *_texture;NSUInteger _identifier;BOOL _presented,_returned,_retirementStarted;
 CGSize _retiredExtent;NSUInteger _retiredFormat;
}
- (instancetype)initWithLayer:(CAMetalLayer*)layer texture:(MTLTexture*)texture identifier:(NSUInteger)identifier;
- (BOOL)mineDrawableIsPresented;
- (void)mineSubmitPresentation;
- (void)mineRetireOnGPUCompletion;
- (CGSize)mineExtent;
- (NSUInteger)mineFormat;
@end
@implementation MineCAMetalDrawable
- (instancetype)initWithLayer:(CAMetalLayer*)layer texture:(MTLTexture*)texture identifier:(NSUInteger)identifier {
 if((self=[super init])){_layer=[layer retain];_texture=[texture retain];_identifier=identifier;
  _retiredExtent=(CGSize){texture.width,texture.height};_retiredFormat=texture.pixelFormat;}return self;
}
- (CGSize)mineExtent{return _retiredExtent;}
- (NSUInteger)mineFormat{return _retiredFormat;}
- (CAMetalLayer*)layer{return _layer;}
- (MTLTexture*)texture{return _texture;}
- (NSUInteger)drawableID{return _identifier;}
/* No Wayland presentation-time protocol is exposed by this slice. Zero means
 * no verified presentation timestamp, never a fabricated GPU/display time. */
- (double)presentedTime{return 0;}
- (BOOL)mineDrawableIsPresented{@synchronized(self){return _presented;}}
- (void)mineRetireOnGPUCompletion {
 @synchronized(self){if(_retirementStarted)return;_retirementStarted=YES;_returned=YES;}
 // The drawable's public lifetime ends at the present/commit boundary. Only
 // the layer and the texture lease stay alive until the producer fence is
 // observed, so a weak reference to a committed drawable clears immediately.
 CAMetalLayer *layer=[_layer retain];
 BOOL composited=[layer mineIsComposited];
 // An offscreen layer has no compositor import to preserve. Retaining the
 // texture until the GPU fence would extend the IOSurface's public lifetime
 // past commit for no benefit, so only a composited layer's texture is held.
 MTLTexture *texture=composited?[_texture retain]:nil;
 CGSize extent=_retiredExtent;
 NSUInteger format=_retiredFormat, identifier=_identifier;
 id surface=(id)[_texture iosurface];
 id producer=[surface respondsToSelector:@selector(mineCopyMetalProducer)]?[surface mineCopyMetalProducer]:nil;
 @try {
  if([producer respondsToSelector:@selector(mineSurfaceMetalCommand)]&&[producer mineSurfaceMetalCommand]) {
   uint64_t command=[producer mineSurfaceMetalCommand];
   // Retirement observes the same producer fence as the backend reaper, but
   // polls its published state instead of blocking in vkWaitForFences. This
   // keeps completion off the caller's fence accounting and off the main
   // queue; the reaper thread advances the command state.
   [producer retain];[layer retain];if(texture)[texture retain];
   dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
    @autoreleasepool {
     char diagnostic[512]={0};
     for(;;) {
      char stateText[64]={0};
      int stateStatus=mine_metal_command_state(command,stateText,sizeof(stateText));
      unsigned state=stateStatus?UINT_MAX:(unsigned)strtoul(stateText,NULL,10);
      if(stateStatus) {
       [layer mineFailDrawablePool];
       snprintf(diagnostic,sizeof(diagnostic),"command state unavailable");
       fprintf(stderr,"mine: Metal drawable pool failed without a terminal producer fence: %s\n",diagnostic);
       break;
      }
      if(state==MINE_METAL_COMMAND_COMPLETED)break;
      if(state==MINE_METAL_COMMAND_FAILED) {
       fprintf(stderr,"mine: Metal drawable producer failed before retirement\n");
       break;
      }
      if(state==MINE_METAL_COMMAND_ENCODING) {
       // The producer is published only after submission, so an encoding
       // command cannot be waited on and must not recycle its slot.
       [layer mineFailDrawablePool];
       fprintf(stderr,"mine: Metal drawable pool failed without a terminal producer fence: command not submitted\n");
       break;
      }
      usleep(200);
     }
     [layer mineReturnTexture:texture extent:extent format:format identifier:identifier composited:composited];
     [producer release];[texture release];[layer release];
    }
   });
  } else [layer mineReturnTexture:texture extent:extent format:format identifier:identifier composited:composited]; // No submitted GPU producer owns this surface.
 } @finally { [producer release];[texture release];[layer release]; }
}
- (void)mineSubmitPresentation {
 @try { [_layer mineEnqueuePresentationSurface:(id)_texture.iosurface]; }
 @finally { [self mineRetireOnGPUCompletion]; }
}
- (void)present {
 @synchronized(self){if(_presented){invalid(@"Metal drawable may be presented once");return;}_presented=YES;}
 @try {
  if(_layer.presentsWithTransaction)
   mineCAAddTransactionCommitAction(^{[self mineSubmitPresentation];});
  else [self mineSubmitPresentation];
 } @catch(id exception) { [self mineRetireOnGPUCompletion];@throw; }
 // A transaction action retains this drawable until the real commit boundary.
 // UI publication retains only the latest surface; the producer independently
 // retains its actual allocation/fence until GPU completion retires this lease.
}
- (void)presentAtTime:(double)t {if(t!=0){invalid(@"Mine Metal timed presentation is not implemented");return;}[self present];}
- (void)presentAfterMinimumDuration:(double)t {if(t!=0){invalid(@"Mine Metal duration-based presentation is not implemented");return;}[self present];}
- (void)dealloc {@synchronized(self){if(!_returned){_returned=YES;[_layer mineReleaseDrawableSlot];}}if(getenv("MINE_TRACE_METAL_DRAWABLE"))fprintf(stderr,"mine: drawable dealloc id=%lu\n",(unsigned long)_identifier);[_texture release];[_layer release];[super dealloc];}
@end

@implementation CAMetalLayer
@synthesize wantsExtendedDynamicRangeContent=_wantsExtendedDynamicRangeContent;
@synthesize EDRMetadata=_edrMetadata;
- (instancetype)init {
 if((self=[super init])){
  _metalPixelFormat=MTLPixelFormatBGRA8Unorm;_framebufferOnly=YES;_maximumDrawableCount=3;
  _allowsNextDrawableTimeout=YES;_displaySyncEnabled=YES;
  DrawableSync*s=calloc(1,sizeof(*s));if(!s){[self release];return nil;}
  if(pthread_mutex_init(&s->lock,NULL)){free(s);[self release];return nil;}
  if(pthread_cond_init(&s->available,NULL)){pthread_mutex_destroy(&s->lock);free(s);[self release];return nil;}
  _drawableSynchronization=s;self.opaque=YES;
 }return self;
}
- (id<MTLDevice>)device{@synchronized(self){return [[_metalDevice retain]autorelease];}}
- (void)setDevice:(id<MTLDevice>)device {
 if(device&&![device respondsToSelector:@selector(newTextureWithDescriptor:iosurface:plane:)]){invalid(@"CAMetalLayer requires a Metal device");return;}
 @synchronized(self){if(device!=_metalDevice){[_metalDevice release];_metalDevice=[device retain];}}
}
- (NSUInteger)pixelFormat{return _metalPixelFormat;}
- (CGColorSpaceRef)colorspace {
 @synchronized(self) { return (CGColorSpaceRef)[[(id)_metalColorspace retain] autorelease]; }
}
- (void)setColorspace:(CGColorSpaceRef)colorspace {
 @synchronized(self) {
  if (colorspace==_metalColorspace) return;
  CGColorSpaceRetain(colorspace);
  CGColorSpaceRelease(_metalColorspace);
  _metalColorspace=colorspace;
  id surface=self.contents;
  if([surface respondsToSelector:@selector(minePixelWidth)])
   IOSurfaceSetValue((IOSurfaceRef)surface,kIOSurfaceColorSpace,CGColorSpaceGetName(colorspace));
 }
 [self setNeedsDisplay];
}
- (void)setPixelFormat:(NSUInteger)format {
 if(format!=MTLPixelFormatBGRA8Unorm&&format!=MTLPixelFormatRGBA8Unorm&&format!=MTLPixelFormatRGBA16Float){invalid(@"Unsupported CAMetalLayer color pixel format");return;}_metalPixelFormat=format;
}
- (CGSize)drawableSize {return _explicitDrawableSize?_metalDrawableSize:(CGSize){self.bounds.size.width*self.contentsScale,self.bounds.size.height*self.contentsScale};}
- (void)setDrawableSize:(CGSize)size {
 if(!isfinite(size.width)||!isfinite(size.height)||size.width<0||size.height<0){invalid(@"CAMetalLayer drawable size must be finite and nonnegative");return;}_explicitDrawableSize=YES;_metalDrawableSize=size;
}
- (BOOL)framebufferOnly{return _framebufferOnly;}
- (void)setFramebufferOnly:(BOOL)v{_framebufferOnly=v;}
- (BOOL)allowsNextDrawableTimeout{return _allowsNextDrawableTimeout;}
- (void)setAllowsNextDrawableTimeout:(BOOL)v{_allowsNextDrawableTimeout=v;}
- (BOOL)displaySyncEnabled{return _displaySyncEnabled;}
- (void)setDisplaySyncEnabled:(BOOL)v {if(!v){invalid(@"Mine Wayland Metal presentation currently requires display synchronization");return;}_displaySyncEnabled=YES;}
- (BOOL)presentsWithTransaction{@synchronized(self){return _presentsWithTransaction;}}
- (void)setPresentsWithTransaction:(BOOL)v {@synchronized(self){_presentsWithTransaction=v;}}
- (NSUInteger)maximumDrawableCount {
 DrawableSync*s=_drawableSynchronization;pthread_mutex_lock(&s->lock);NSUInteger n=_maximumDrawableCount;pthread_mutex_unlock(&s->lock);return n;
}
- (void)setMaximumDrawableCount:(NSUInteger)n {
 if(n!=2&&n!=3){invalid(@"CAMetalLayer maximum drawable count must be2 or3");return;}
 DrawableSync*s=_drawableSynchronization;pthread_mutex_lock(&s->lock);_maximumDrawableCount=n;pthread_cond_broadcast(&s->available);pthread_mutex_unlock(&s->lock);
}
- (void)mineFailDrawablePool {
 DrawableSync*s=_drawableSynchronization;
 pthread_mutex_lock(&s->lock);
 s->failed=YES;
 id pending=s->pendingSurface;s->pendingSurface=nil;
 pthread_cond_broadcast(&s->available);
 pthread_mutex_unlock(&s->lock);
 [pending release];
}
- (void)mineReleaseDrawableSlot {
 DrawableSync*s=_drawableSynchronization;pthread_mutex_lock(&s->lock);if(_activeDrawables)_activeDrawables--;pthread_cond_broadcast(&s->available);pthread_mutex_unlock(&s->lock);
}
- (void)mineReturnTexture:(MTLTexture*)texture extent:(CGSize)extent format:(NSUInteger)format identifier:(NSUInteger)identifier composited:(BOOL)composited {
 DrawableSync*s=_drawableSynchronization;
 pthread_mutex_lock(&s->lock);
 if(_activeDrawables)_activeDrawables--;
 if(texture&&!s->failed&&composited){
  if(!_retiredTextures){_retiredTextures=[[NSMutableArray alloc]init];_retiredDrawableSize=extent;_retiredDrawableFormat=format;}
  else if(!CGSizeEqualToSize(_retiredDrawableSize,extent)||_retiredDrawableFormat!=format){
   // A resize/format switch invalidates every retired slot, not just this one.
   [(NSMutableArray*)_retiredTextures removeAllObjects];
   _retiredDrawableSize=extent;_retiredDrawableFormat=format;
  }
  if([(NSMutableArray*)_retiredTextures count]<_maximumDrawableCount)
   [(NSMutableArray*)_retiredTextures addObject:texture];
 }
 pthread_cond_broadcast(&s->available);
 pthread_mutex_unlock(&s->lock);
 if(getenv("MINE_TRACE_METAL_DRAWABLE"))fprintf(stderr,"mine: Metal drawable return id=%lu pool=%zu active=%lu\n",
   (unsigned long)identifier,(unsigned long)[(NSMutableArray*)_retiredTextures count],(unsigned long)_activeDrawables);
}
- (void)minePresentSurface:(id)surface {
 CFStringRef name=CGColorSpaceGetName(self.colorspace);
 IOSurfaceSetValue((IOSurfaceRef)surface,kIOSurfaceColorSpace,name);
 self.contents=surface;
}
- (void)mineEnqueuePresentationSurface:(id)surface {
 if(!surface)return;
 DrawableSync*s=_drawableSynchronization;
 [surface retain];
 pthread_mutex_lock(&s->lock);
 if(s->failed){pthread_mutex_unlock(&s->lock);[surface release];return;}
 id previous=s->pendingSurface;
 s->pendingSurface=surface;
 BOOL schedule=!s->publicationScheduled;
 s->publicationScheduled=YES;
 pthread_mutex_unlock(&s->lock);
 [previous release];
 // One queued publication per layer, even when its main thread is waiting on
 // the renderer. Superseded surfaces keep their own GPU producer lifetimes.
 if(schedule) {
  if([NSThread isMainThread])[self mineCommitPendingPresentation];
  else dispatch_async(dispatch_get_main_queue(),^{[self mineCommitPendingPresentation];});
 }
}
- (void)mineCommitPendingPresentation {
 DrawableSync*s=_drawableSynchronization;
 pthread_mutex_lock(&s->lock);
 id surface=s->pendingSurface;
 s->pendingSurface=nil;
 s->publicationScheduled=NO;
 pthread_mutex_unlock(&s->lock);
 if(!surface)return;
 // CALayer mutation stays on the main thread. Disabling implicit contents
 // cross-fades is scoped to this publication, independent of other UI actions.
 [CATransaction begin];[CATransaction setDisableActions:YES];
 @try { [self minePresentSurface:surface]; }
 @finally { @try{[CATransaction commit];}@finally{[surface release];} }
}
- (id<CAMetalDrawable>)nextDrawable {
 id<MTLDevice>device=[self.device retain];CGSize size=self.drawableSize;
 NSUInteger format=_metalPixelFormat;
 if(!device||!isfinite(size.width)||!isfinite(size.height)||size.width<=0||size.height<=0){[device release];return nil;}
 if(size.width>16384||size.height>16384){fprintf(stderr,"mine: Metal drawable exceeds current IOSurface extent limit\n");[device release];return nil;}
 NSUInteger width=(NSUInteger)ceil(size.width),height=(NSUInteger)ceil(size.height);
 NSUInteger usage=MTLTextureUsageRenderTarget;
 if(!_framebufferOnly)usage|=MTLTextureUsageShaderRead|MTLTextureUsageShaderWrite;
 DrawableSync*s=_drawableSynchronization;pthread_mutex_lock(&s->lock);struct timespec deadline;
 if(clock_gettime(CLOCK_REALTIME,&deadline)){pthread_mutex_unlock(&s->lock);[device release];return nil;}deadline.tv_sec++;
 while(!s->failed&&_activeDrawables>=_maximumDrawableCount){
  int rc=_allowsNextDrawableTimeout?pthread_cond_timedwait(&s->available,&s->lock,&deadline):pthread_cond_wait(&s->available,&s->lock);
  if(rc){pthread_mutex_unlock(&s->lock);[device release];return nil;}
 }
 if(s->failed){pthread_mutex_unlock(&s->lock);[device release];return nil;}
 _activeDrawables++;NSUInteger identifier=++_nextDrawableID;
 // A slot from before a resize or device change can retire in the meantime.
 // Reuse only allocations matching the requested drawable descriptor.
 MTLTexture*recycledTexture=nil;
 NSMutableArray*retired=(NSMutableArray*)_retiredTextures;
 while([retired count]&&!recycledTexture){
  MTLTexture*candidate=[retired lastObject];
  if(candidate.width==width&&candidate.height==height&&candidate.pixelFormat==format&&
     candidate.device==device&&candidate.usage==usage)
   recycledTexture=[candidate retain];
  [retired removeLastObject];
 }
 pthread_mutex_unlock(&s->lock);
 if(recycledTexture){
  // Reuse the IOSurface-backed texture and its compositor import, but hand out
  // a fresh drawable object so public drawable lifetimes end with the frame.
  MineCAMetalDrawable*d=[[MineCAMetalDrawable alloc]initWithLayer:self texture:recycledTexture identifier:identifier];
  [recycledTexture release];
  if(!d){[self mineReleaseDrawableSlot];[device release];return nil;}
  if(getenv("MINE_TRACE_METAL_DRAWABLE"))fprintf(stderr,"mine: Metal drawable id=%lu recycled texture\n",(unsigned long)identifier);
  [device release];
  return [d autorelease];
 }
 if(getenv("MINE_TRACE_METAL_DRAWABLE"))fprintf(stderr,"mine: Metal drawable id=%lu new %lux%lu\n",(unsigned long)identifier,(unsigned long)width,(unsigned long)height);
 NSUInteger bytesPerPixel=format==MTLPixelFormatRGBA16Float?8:4;
 uint32_t surfaceFormat=format==MTLPixelFormatBGRA8Unorm?0x42475241u:
    format==MTLPixelFormatRGBA16Float?0x52476841u:0x52474241u;
 IOSurfaceRef surface=IOSurfaceCreate((CFDictionaryRef)@{@"IOSurfaceWidth":@(width),@"IOSurfaceHeight":@(height),@"IOSurfaceBytesPerElement":@(bytesPerPixel),@"IOSurfacePixelFormat":@(surfaceFormat)});
 if(!surface){[self mineReleaseDrawableSlot];[device release];return nil;}
 MTLTextureDescriptor*descriptor=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:width height:height mipmapped:NO];descriptor.usage=usage;
 MTLTexture*texture=[device newTextureWithDescriptor:descriptor iosurface:surface plane:0];[(id)surface release];[device release];
 if(!texture){[self mineReleaseDrawableSlot];return nil;}
 MineCAMetalDrawable*d=[[MineCAMetalDrawable alloc]initWithLayer:self texture:texture identifier:identifier];[texture release];
 if(!d){[self mineReleaseDrawableSlot];return nil;}return [d autorelease];
}
- (void)dealloc {
 [_metalDevice release];[_edrMetadata release];[_retiredTextures release];CGColorSpaceRelease(_metalColorspace);DrawableSync*s=_drawableSynchronization;if(s){[s->pendingSurface release];pthread_cond_destroy(&s->available);pthread_mutex_destroy(&s->lock);free(s);}[super dealloc];
}
@end
