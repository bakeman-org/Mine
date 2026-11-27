/* SPDX-License-Identifier: MIT -- real NSView + CAMetalLayer/Metal drawable view.
 * All rendering remains the caller's Metal command stream. No application
 * identity conditions, synthetic frame callbacks, or replacement renderer.
 */
#import <MetalKit/MetalKit.h>
#include <math.h>
@interface MTKView (MineScheduling)
- (void)mineUpdateTimer;
- (void)mineUpdateDrawableGeometry;
@end
@interface NSObject (MineDrawableState)
- (BOOL)mineDrawableIsPresented;
@end
@interface MineMTKTimerTarget:NSObject {@public __weak MTKView *view;}
- (void)tick:(NSTimer*)timer;
@end
@implementation MineMTKTimerTarget
- (void)tick:(NSTimer*)timer {
 MTKView*v=view;if(!v||v.paused||!v.window.visible)return;
 for(NSView*p=v;p;p=p.superview)if(p.hidden)return;
 [v draw];
}
@end
static void invalid(NSString*reason){[[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil]raise];}
@implementation MTKView
- (instancetype)init {return [self initWithFrame:NSZeroRect device:nil];}
- (instancetype)initWithFrame:(NSRect)frame {return [self initWithFrame:frame device:nil];}
- (instancetype)initWithFrame:(NSRect)frame device:(id<MTLDevice>)device {
 if((self=[super initWithFrame:frame])){
  _mtkAutoResizeDrawable=YES;_mtkPreferredFPS=60;_mtkColorPixelFormat=MTLPixelFormatBGRA8Unorm;
  _mtkSampleCount=1;_mtkClearColor=MTLClearColorMake(0,0,0,1);_mtkClearDepth=1;
  self.layer=[self makeBackingLayer];self.wantsLayer=YES;self.device=device;[self mineUpdateDrawableGeometry];
 }return self;
}
- (CALayer*)makeBackingLayer {return [CAMetalLayer layer];}
- (id<MTLDevice>)device{return _mtkDevice;}
- (void)setDevice:(id<MTLDevice>)device {
 [(CAMetalLayer*)self.layer setDevice:device];[device retain];[_mtkDevice release];_mtkDevice=device;[self releaseDrawables];
}
- (id<MTKViewDelegate>)delegate{return _mtkDelegate;}
- (void)setDelegate:(id<MTKViewDelegate>)delegate{_mtkDelegate=delegate;}
- (BOOL)isPaused{return _mtkPaused;}
- (void)setPaused:(BOOL)v{_mtkPaused=v;[self mineUpdateTimer];}
- (BOOL)enableSetNeedsDisplay{return _mtkEnableSetNeedsDisplay;}
- (void)setEnableSetNeedsDisplay:(BOOL)v{_mtkEnableSetNeedsDisplay=v;}
- (BOOL)autoResizeDrawable{return _mtkAutoResizeDrawable;}
- (void)setAutoResizeDrawable:(BOOL)v{_mtkAutoResizeDrawable=v;if(v)[self mineUpdateDrawableGeometry];}
- (NSInteger)preferredFramesPerSecond{return _mtkPreferredFPS;}
- (void)setPreferredFramesPerSecond:(NSInteger)n{
 if(n<=0||n>240){invalid(@"Mine MTKView timer supports preferred frame rates1..240");return;}_mtkPreferredFPS=n;[self mineUpdateTimer];
}
- (BOOL)framebufferOnly{return [(CAMetalLayer*)self.layer framebufferOnly];}
- (void)setFramebufferOnly:(BOOL)v{[(CAMetalLayer*)self.layer setFramebufferOnly:v];[self releaseDrawables];}
- (NSUInteger)colorPixelFormat{return _mtkColorPixelFormat;}
- (void)setColorPixelFormat:(NSUInteger)format{[(CAMetalLayer*)self.layer setPixelFormat:format];_mtkColorPixelFormat=format;[self releaseDrawables];}
- (NSUInteger)depthStencilPixelFormat{return _mtkDepthStencilPixelFormat;}
- (void)setDepthStencilPixelFormat:(NSUInteger)format{
 if(format){invalid(@"Mine MTKView public depth/stencil textures are not implemented");return;}_mtkDepthStencilPixelFormat=0;
}
- (NSUInteger)sampleCount{return _mtkSampleCount;}
- (void)setSampleCount:(NSUInteger)n{if(n!=1){invalid(@"Mine MTKView supports single-sample drawables only");return;}_mtkSampleCount=1;}
- (MTLClearColor)clearColor{return _mtkClearColor;}
- (void)setClearColor:(MTLClearColor)c{_mtkClearColor=c;_mtkRenderPass.colorAttachments[0].clearColor=c;}
- (double)clearDepth{return _mtkClearDepth;}
- (void)setClearDepth:(double)d{_mtkClearDepth=d;}
- (uint32_t)clearStencil{return _mtkClearStencil;}
- (void)setClearStencil:(uint32_t)s{_mtkClearStencil=s;}
- (CGSize)drawableSize{return [(CAMetalLayer*)self.layer drawableSize];}
- (void)setDrawableSize:(CGSize)size {
 CGSize old=self.drawableSize;[(CAMetalLayer*)self.layer setDrawableSize:size];
 if(old.width!=size.width||old.height!=size.height){
  [self releaseDrawables];id<MTKViewDelegate>d=_mtkDelegate;
  if([d respondsToSelector:@selector(mtkView:drawableSizeWillChange:)])[d mtkView:self drawableSizeWillChange:size];
 }
}
- (void)mineUpdateDrawableGeometry {
 CAMetalLayer*l=(id)self.layer;l.frame=self.bounds;
 l.contentsScale=self.window?self.window.backingScaleFactor:1;
 if(_mtkAutoResizeDrawable)self.drawableSize=[self convertSizeToBacking:self.bounds.size];
}
- (void)setFrame:(NSRect)frame{[super setFrame:frame];if(self.layer)[self mineUpdateDrawableGeometry];}
- (void)setBounds:(NSRect)bounds{[super setBounds:bounds];if(self.layer)[self mineUpdateDrawableGeometry];}
- (void)viewDidMoveToWindow{[super viewDidMoveToWindow];[self mineUpdateDrawableGeometry];[self mineUpdateTimer];}
- (void)viewDidChangeBackingProperties{[self mineUpdateDrawableGeometry];}
- (void)mineUpdateTimer {
 [_mtkTimer invalidate];[_mtkTimer release];_mtkTimer=nil;
 if(_mtkPaused||!self.window)return;
 MineMTKTimerTarget*t=[MineMTKTimerTarget new];t->view=self;
 _mtkTimer=[[NSTimer timerWithTimeInterval:1.0/(double)_mtkPreferredFPS target:t selector:@selector(tick:) userInfo:nil repeats:YES]retain];
 [[NSRunLoop mainRunLoop]addTimer:_mtkTimer forMode:NSRunLoopCommonModes];[t release];
}
- (id<CAMetalDrawable>)currentDrawable {
 if(_mtkCurrentDrawable&&[(id)_mtkCurrentDrawable mineDrawableIsPresented])[self releaseDrawables];
 if(!_mtkCurrentDrawable&&_mtkDevice)_mtkCurrentDrawable=[[(CAMetalLayer*)self.layer nextDrawable]retain];
 return _mtkCurrentDrawable;
}
- (MTLRenderPassDescriptor*)currentRenderPassDescriptor {
 id<CAMetalDrawable>d=self.currentDrawable;if(!d)return nil;
 if(!_mtkRenderPass){
  _mtkRenderPass=[[MTLRenderPassDescriptor renderPassDescriptor]retain];
  MTLRenderPassColorAttachmentDescriptor*a=_mtkRenderPass.colorAttachments[0];
  a.texture=d.texture;a.loadAction=MTLLoadActionClear;a.storeAction=MTLStoreActionStore;a.clearColor=_mtkClearColor;
 }return _mtkRenderPass;
}
- (MTLTexture*)depthStencilTexture{return nil;}
- (MTLTexture*)multisampleColorTexture{return nil;}
- (void)releaseDrawables{[_mtkRenderPass release];_mtkRenderPass=nil;[_mtkCurrentDrawable release];_mtkCurrentDrawable=nil;}
- (void)draw {
 if(_mtkDrawing)return;_mtkDrawing=YES;
 @try{
  id<MTKViewDelegate>d=_mtkDelegate;
  if([d respondsToSelector:@selector(drawInMTKView:)])[d drawInMTKView:self];
  else [self drawRect:self.bounds];
 }@finally{[self releaseDrawables];_mtkDrawing=NO;}
}
/* A Metal surface becoming available invalidates composition, not the app's
 * render loop. Preserve that distinction to avoid an endless redraw feedback. */
- (void)mineLayerNeedsDisplay{_mtkLayerPresentationInvalidation=YES;[super setNeedsDisplay:YES];}
- (void)setNeedsDisplay:(BOOL)v{if(v)_mtkLayerPresentationInvalidation=NO;[super setNeedsDisplay:v];}
- (void)drawRect:(NSRect)rect {
 BOOL surfaceOnly=_mtkLayerPresentationInvalidation;_mtkLayerPresentationInvalidation=NO;
 if(!_mtkDrawing&&!surfaceOnly&&_mtkEnableSetNeedsDisplay&&_mtkPaused)[self draw];
}
- (void)dealloc {
 [_mtkTimer invalidate];[_mtkTimer release];[self releaseDrawables];[_mtkDevice release];[super dealloc];
}
@end
