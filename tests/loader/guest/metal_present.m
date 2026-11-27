/* SPDX-License-Identifier: MIT -- independent actual MTK triangle/presentation oracle. */
#import <MetalKit/MetalKit.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#include <IOSurface/IOSurface.h>
#include <mine_gfx.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
static unsigned checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;fprintf(stderr,"FAIL %d %s\n",__LINE__,#x);}}while(0)
@interface NSObject (MineGPUStats)
- (BOOL)mineGetGraphicsStats:(mine_gfx_stats*)stats;
- (BOOL)mineGetGraphicsInteropStats:(mine_gfx_interop_stats*)stats;
@end
@interface TriangleRenderer:NSObject <MTKViewDelegate> {
@public id<MTLCommandQueue>queue;MTLRenderPipelineState*pipeline;MTLBuffer*vertices;NSUInteger frames;IOSurfaceRef surface;
}
@end
@implementation TriangleRenderer
- (void)mtkView:(MTKView*)view drawableSizeWillChange:(CGSize)size{}
- (void)drawInMTKView:(MTKView*)view{@autoreleasepool{
 id<CAMetalDrawable>d=view.currentDrawable;MTLRenderPassDescriptor*p=view.currentRenderPassDescriptor;CHECK(d&&p&&d.texture.pixelFormat==80);if(!d||!p)return;
 p.colorAttachments[0].clearColor=MTLClearColorMake(.125,.25,.75,1);
 MTLCommandBuffer*c=[queue commandBuffer];MTLRenderCommandEncoder*e=[c renderCommandEncoderWithDescriptor:p];CHECK(e!=nil);
 [e setRenderPipelineState:pipeline];[e setVertexBuffer:vertices offset:0 atIndex:0];float color[]={frames?.1f:1.f,frames?1.f:.1f,.25f,1};
 [e setFragmentBytes:color length:sizeof(color) atIndex:0];[e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];[e endEncoding];[c presentDrawable:d];[c commit];[c waitUntilScheduled];CHECK(c.error==nil);
 [(id)surface release];surface=(IOSurfaceRef)[(id)d.texture.iosurface retain];frames++;
}}
- (void)dealloc{[(id)surface release];[queue release];[pipeline release];[vertices release];[super dealloc];}
@end
static void transferStats(id device,const char*stage,BOOL cpu){
 mine_gfx_interop_stats stats={0};CHECK([device mineGetGraphicsInteropStats:&stats]);CHECK(stats.exports>=1&&stats.exports==stats.consumer_releases&&stats.cpu_readbacks==(cpu?1:0)&&stats.cpu_readback_bytes==(cpu?384*256*4:0));
 fprintf(stdout,"{\"stage\":\"%s\",\"exports\":%llu,\"consumerReleases\":%llu,\"cpuReadbacks\":%llu,\"cpuReadbackBytes\":%llu}\n",stage,stats.exports,stats.consumer_releases,stats.cpu_readbacks,stats.cpu_readback_bytes);fflush(stdout);
}
@interface NSView (OwnedCPUComposition)
- (void)mineDrawTreeInContext:(NSGraphicsContext*)context;
@end
static void fallbackCPU(MTKView*view){
 NSImage*image=[[NSImage alloc]initWithSize:NSMakeSize(384,256)];[image lockFocus];
 NSGraphicsContext*context=NSGraphicsContext.currentContext;MineCanvas c=context.mineCanvas;CHECK(!c.gpu&&c.pixels&&c.width==384&&c.height==256);
 for(NSUInteger i=0;i<c.width*c.height;i++)c.pixels[i]=0xff112233;
 [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(30,30,250,180)]addClip];CHECK(context.mineCanvas.mask!=NULL);
 [view mineDrawTreeInContext:context];c=context.mineCanvas;NSUInteger bad=0,tested=0,drawn=0;
 for(NSUInteger y=0;y<c.height;y++)for(NSUInteger x=0;x<c.width;x++){
  double px=x+.5,py=y+.5,rx=(px-155)/125,ry=(256-py-120)/90,ellipse=rx*rx+ry*ry;
  double ax=38.4,ay=224,bx=345.6,by=224,cx=192,cy=25.6;
  double e0=(bx-ax)*(py-ay)-(by-ay)*(px-ax),e1=(cx-bx)*(py-by)-(cy-by)*(px-bx),e2=(ax-cx)*(py-cy)-(ay-cy)*(px-cx);
  BOOL inside=e0< -2&&e1< -2&&e2< -2,outside=e0>2||e1>2||e2>2;
  if(ellipse>.96&&ellipse<1.04)continue;if(!inside&&!outside)continue;
  uint32_t want=ellipse>1?0xff112233:inside?0xff1aff40:0xff2040bf,pixel=c.pixels[y*c.width+x];BOOL ok=YES;
  for(unsigned shift=0;shift<32;shift+=8){int a=(pixel>>shift)&255,b=(want>>shift)&255;if(a-b>1||b-a>1)ok=NO;}
  if(!ok)bad++;if(ellipse<.96&&inside)drawn++;tested++;
 }
 CHECK(bad==0&&tested>90000&&drawn>10000);fprintf(stdout,"{\"stage\":\"cpu_mask_fallback\",\"checked\":%lu,\"triangleInterior\":%lu,\"mismatches\":%lu}\n",tested,drawn,bad);fflush(stdout);
 [image unlockFocus];[image release];
}
static void explicitCPU(TriangleRenderer*r){
 unsigned char*p=IOSurfaceGetBaseAddress(r->surface);CHECK(p!=NULL);if(!p)return;size_t width=IOSurfaceGetWidth(r->surface),height=IOSurfaceGetHeight(r->surface),row=IOSurfaceGetBytesPerRow(r->surface),bad=0,interior=0;
 for(size_t y=0;y<height;y++)for(size_t x=0;x<width;x++){
  double px=x+.5,py=y+.5,ax=.1*width,ay=.875*height,bx=.9*width,by=ay,cx=.5*width,cy=.1*height;
  double e0=(bx-ax)*(py-ay)-(by-ay)*(px-ax),e1=(cx-bx)*(py-by)-(cy-by)*(px-bx),e2=(ax-cx)*(py-cy)-(ay-cy)*(px-cx);
  BOOL inside=e0< -2&&e1< -2&&e2< -2,outside=e0>2||e1>2||e2>2;unsigned char*q=p+y*row+x*4;
  BOOL drawn=q[0]>=63&&q[0]<=65&&q[1]>=254&&q[2]>=25&&q[2]<=27&&q[3]==255;if(drawn)interior++;if((inside||outside)&&(inside!=drawn))bad++;
 }
 CHECK(bad==0&&interior>width*height/4);fprintf(stdout,"{\"stage\":\"explicit_cpu\",\"pixelCount\":%lu,\"interior\":%lu,\"mismatches\":%lu}\n",width*height,interior,bad);fflush(stdout);
}
int main(int argc,char**argv){@autoreleasepool{
 CHECK(argc==2);if(argc!=2)return 2;[NSApplication sharedApplication];id<MTLDevice>device=MTLCreateSystemDefaultDevice();CHECK(device!=nil);if(!device)return 2;
 NSError*error=nil;NSString*source=[NSString stringWithContentsOfFile:[NSString stringWithUTF8String:argv[1]] encoding:NSUTF8StringEncoding error:&error];CHECK(source!=nil);
 MTLCompileOptions*options=[MTLCompileOptions new];id<MTLLibrary>library=[device newLibraryWithSource:source options:options error:&error];CHECK(library&&!error);if(!library)return 2;
 id<MTLFunction>vertex=[library newFunctionWithName:@"graphicsVertex"],fragment=[library newFunctionWithName:@"graphicsFragment"];
 MTLRenderPipelineDescriptor*descriptor=[MTLRenderPipelineDescriptor new];descriptor.vertexFunction=vertex;descriptor.fragmentFunction=fragment;descriptor.vertexStride=16;[descriptor mineSetVertexAttributeLocation:0 components:4 offset:0];descriptor.colorAttachments[0].pixelFormat=80;
 TriangleRenderer*renderer=[TriangleRenderer new];renderer->queue=[device newCommandQueue];renderer->pipeline=[device newRenderPipelineStateWithDescriptor:descriptor error:&error];CHECK(renderer->pipeline&&!error);
 renderer->vertices=[device newBufferWithLength:48 options:MTLResourceStorageModeShared];float triangle[]={-.8f,-.75f,0,1,.8f,-.75f,0,1,0,.8f,0,1};memcpy(renderer->vertices.contents,triangle,sizeof(triangle));
 [descriptor release];[vertex release];[fragment release];[library release];[options release];
 MTKView*view=[[MTKView alloc]initWithFrame:NSMakeRect(0,0,384,256) device:device];view.paused=YES;view.delegate=renderer;
 NSWindow*w=[[NSWindow alloc]initWithContentRect:NSMakeRect(120,140,384,256) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];w.releasedWhenClosed=NO;w.title=@"Mine zero-copy MTK triangle";w.contentView=view;
 NSAutoreleasePool*renderPool=[NSAutoreleasePool new];[view draw];[w makeKeyAndOrderFront:nil];[NSApp updateWindows];
 mine_gfx_stats first={0};CHECK([(id)device mineGetGraphicsStats:&first]);CHECK(first.queue_submits==1&&first.fence_waits==0&&first.validation_errors==0);
 fprintf(stdout,"{\"stage\":\"window_ready\",\"device\":\"%s\",\"submits\":%llu,\"fenceWaits\":%llu,\"buffers\":%llu}\n",device.name.UTF8String,first.queue_submits,first.fence_waits,first.buffer_creates);fflush(stdout);
 transferStats(device,"first_transfers",NO);BOOL updated=NO,cpu=NO;NSDate*deadline=[NSDate dateWithTimeIntervalSinceNow:8];
 while(deadline.timeIntervalSinceNow>0){
  if(!updated&&deadline.timeIntervalSinceNow<5){updated=YES;[view draw];CHECK(renderer->frames==2);[NSApp updateWindows];mine_gfx_stats s={0};CHECK([(id)device mineGetGraphicsStats:&s]);CHECK(s.queue_submits==2&&s.fence_waits==0&&s.validation_errors==0);fprintf(stdout,"{\"stage\":\"updated\",\"submits\":%llu,\"fenceWaits\":%llu,\"buffers\":%llu}\n",s.queue_submits,s.fence_waits,s.buffer_creates);fflush(stdout);}
  if(!cpu&&deadline.timeIntervalSinceNow<2){transferStats(device,"presentation_transfers",NO);cpu=YES;fallbackCPU(view);explicitCPU(renderer);view.needsDisplay=YES;[NSApp updateWindows];}
  NSEvent*event=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:[NSDate dateWithTimeIntervalSinceNow:.03] inMode:NSDefaultRunLoopMode dequeue:YES];if(event)[NSApp sendEvent:event];[NSApp updateWindows];
 }
 transferStats(device,"after_cpu_transfers",YES);mine_gfx_stats last={0};CHECK([(id)device mineGetGraphicsStats:&last]);CHECK(last.queue_submits==3&&last.fence_waits==1&&last.validation_errors==0);[renderPool drain];view.delegate=nil;[renderer release];[w close];w.contentView=nil;[view release];[w release];[device release];
 fprintf(stdout,"{\"stage\":\"complete\",\"checks\":%u,\"failures\":%u,\"submits\":%llu,\"fenceWaits\":%llu,\"validationErrors\":%u}\n",checks,failures,last.queue_submits,last.fence_waits,last.validation_errors);fflush(stdout);
 }uint64_t live[6]={0};char diagnostic[256];BOOL empty=NO;for(unsigned retry=0;retry<200;retry++){if(mine_host_metal_live_objects(live,6,diagnostic,sizeof(diagnostic)))break;empty=YES;for(unsigned i=0;i<6;i++)if(live[i])empty=NO;if(empty)break;usleep(5000);}
 CHECK(empty);fprintf(stdout,"{\"stage\":\"lifetime\",\"checks\":%u,\"failures\":%u,\"live\":[%llu,%llu,%llu,%llu,%llu,%llu]}\n",checks,failures,live[0],live[1],live[2],live[3],live[4],live[5]);return failures?1:0;
}
