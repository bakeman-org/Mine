/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#include <mine/ui_gpu_abi.h>
#include <string.h>
@interface NSGraphicsContext (GPUCanvasProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
@interface NSView (GPUCanvasProbe)
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
@end
@interface GPUCanvasScene : NSView
@end
@implementation GPUCanvasScene
- (void)drawRect:(NSRect)dirty {
    [NSColor.whiteColor setFill];NSRectFill(self.bounds);
    [NSColor.redColor setFill];NSRectFill(NSMakeRect(2,2,20,18));
    [NSColor.clearColor setFill];NSRectFill(NSMakeRect(7,7,5,5));
    [[NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:.5] setFill];
    [[NSBezierPath bezierPathWithRect:NSMakeRect(15,2,20,18)] fill];
    NSBezierPath *ring=[NSBezierPath bezierPathWithRect:NSMakeRect(40,2,30,22)];
    [ring appendBezierPathWithRect:NSMakeRect(48,8,12,8)];ring.windingRule=NSEvenOddWindingRule;
    [NSColor.greenColor setFill];[ring fill];
    [NSGraphicsContext saveGraphicsState];[ring addClip];
    [NSColor.blueColor setFill];NSRectFill(NSMakeRect(0,0,80,30));[NSGraphicsContext restoreGraphicsState];
    [@"GPU 桌面" drawAtPoint:NSMakePoint(3,65) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:NSColor.blackColor}];
}
@end
@interface GPUCanvasSolid : NSView
@property BOOL clear;
@end
@implementation GPUCanvasSolid
- (void)drawRect:(NSRect)dirty { [(self.clear ? NSColor.clearColor : NSColor.redColor) setFill];NSRectFill(self.bounds); }
@end
static uint32_t at(uint32_t *pixels,unsigned scale,unsigned x,unsigned y) {return pixels[(100*scale-1-y*scale)*180*scale+x*scale];}
int main(int argc,char **argv) { @autoreleasepool {
    GPUCanvasScene *scene=[[[GPUCanvasScene alloc] initWithFrame:NSMakeRect(0,0,180,100)] autorelease];
    GPUCanvasSolid *group=[[[GPUCanvasSolid alloc] initWithFrame:NSMakeRect(80,2,30,24)] autorelease];group.alphaValue=.5;[scene addSubview:group];
    GPUCanvasSolid *hole=[[[GPUCanvasSolid alloc] initWithFrame:NSMakeRect(5,5,8,8)] autorelease];hole.clear=YES;[group addSubview:hole];
    if(argc>1 && !strcmp(argv[1],"--window")) {
        NSWindow *window=[[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,360,200)
            styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable|NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:YES] autorelease];window.releasedWhenClosed=NO;
        window.title=@"Mine GPU UI";window.contentView=scene;scene.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [window makeKeyAndOrderFront:nil];
        [NSRunLoop.mainRunLoop performInModes:@[NSDefaultRunLoopMode] block:^{ [window display]; }];
        for(unsigned i=0;i<60;i++)[NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.1]];
        [window close];puts("gpu-canvas:Wayland GPU window closed");return 0;
    }
    uint64_t totalPaths=0,totalGlyphs=0;
    for(unsigned scale=1;scale<=2;scale++) {
        unsigned width=180*scale,height=100*scale;uint32_t *cpu=calloc(width*height,4),*gpu=calloc(width*height,4);CHECK(cpu && gpu);
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext *bitmap=[NSGraphicsContext mineContextWithPixels:cpu width:width height:height backingScale:scale];
        [NSGraphicsContext setCurrentContext:bitmap];[scene mineDrawTreeInContext:bitmap];
        uint64_t handle=mine_ui_gpu_create(width,height,4);
        if(!handle){puts("SKIP: no UI GPU context");return 77;}
        CHECK(!mine_ui_gpu_begin(handle,0));NSGraphicsContext *context=[NSGraphicsContext mineContextWithGPU:handle width:width height:height backingScale:scale];
        [NSGraphicsContext setCurrentContext:context];[scene mineDrawTreeInContext:context];
        if(context.mineGPUFailure)fprintf(stderr,"GPU failure: %s\n",context.mineGPUFailure.UTF8String);
        CHECK(!context.mineGPUFailure && !mine_ui_gpu_readback(handle,gpu,width*height));
        const unsigned points[][2]={{3,3},{8,8},{17,5},{29,5},{42,5},{52,12},{82,4},{87,9},{120,40}};
        for(unsigned i=0;i<sizeof(points)/sizeof(points[0]);i++) {
            uint32_t a=at(cpu,scale,points[i][0],points[i][1]),b=at(gpu,scale,points[i][0],points[i][1]);
            for(unsigned shift=0;shift<32;shift+=8)CHECK(abs((int)((a>>shift)&255)-(int)((b>>shift)&255))<=1);
        }
        // The actual font bridge uses the existing FT raster metrics. Full
        // text pixels must retain their baseline and density on GPU.
        unsigned ink=0;for(unsigned y=60*scale;y<90*scale;y++)for(unsigned x=0;x<140*scale;x++) {
            size_t p=(height-1-y)*width+x;
            for(unsigned shift=0;shift<32;shift+=8)CHECK(abs((int)((cpu[p]>>shift)&255)-(int)((gpu[p]>>shift)&255))<=1);
            ink+=gpu[p]!=0xffffffff;
        }
        CHECK(ink>50*scale);struct mine_ui_gpu_stats stats;CHECK(!mine_ui_gpu_get_stats(handle,&stats));
        CHECK(stats.rects>3 && stats.paths>=2 && stats.glyphs>3 && stats.groups==1 && stats.readbacks==1);
        totalPaths+=stats.paths;totalGlyphs+=stats.glyphs;
        CHECK(!mine_ui_gpu_begin(handle,0));[scene mineDrawTreeInContext:context];
        CHECK(!context.mineGPUFailure);struct mine_ui_gpu_stats redrawn;
        CHECK(!mine_ui_gpu_get_stats(handle,&redrawn));
        CHECK(redrawn.upload_bytes==stats.upload_bytes && redrawn.glyphs==2*stats.glyphs);
        [NSGraphicsContext setCurrentContext:bitmap];CHECK(!mine_ui_gpu_destroy(handle));
        [NSGraphicsContext restoreGraphicsState];free(gpu);
    }
    CHECK(totalPaths>=4 && totalGlyphs>6);
    puts("gpu-canvas:AppKit rectangles paths immutable clip text group alpha clear 1x2x native GPU");
}return 0; }
