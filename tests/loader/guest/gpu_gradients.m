/* SPDX-License-Identifier: MIT -- AppKit gradient sampling through the GPU bridge. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
@interface NSGraphicsContext (GPUGradientProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
- (void)mineSetView:(NSView *)view;
@end
@interface GPUGradientFlippedView : NSView @end
@implementation GPUGradientFlippedView
- (BOOL)isFlipped { return YES; }
@end
static const NSUInteger width=64,height=56;
static const uint32_t background=0xff17395b;
static NSGradient *gradient(NSUInteger style) {
    NSColor *a=[NSColor colorWithSRGBRed:.9 green:.1 blue:.3 alpha:.31];
    NSColor *b=[NSColor colorWithSRGBRed:.1 green:.8 blue:.2 alpha:.73];
    NSColor *c=[NSColor colorWithSRGBRed:.3 green:.2 blue:.95 alpha:1];
    if(style==0)return [[[NSGradient alloc] initWithColors:@[a,b,c]] autorelease];
    if(style==1)return [[[NSGradient alloc] initWithColorsAndLocations:a,0.,b,.5,c,.5,a,1.,nil] autorelease];
    return [[[NSGradient alloc] initWithStartingColor:NSColor.clearColor endingColor:b] autorelease];
}
static NSData *render(uint64_t gpu,NSUInteger scale,BOOL flipped,NSUInteger geometry,NSUInteger style,NSUInteger mode) {
    NSUInteger w=width*scale,h=height*scale;uint32_t *pixels=NULL;
    struct mine_ui_gpu_stats before={0};
    if(gpu){CHECK(!mine_ui_gpu_get_stats(gpu,&before));CHECK(!mine_ui_gpu_begin(gpu,background));}
    else { pixels=malloc(w*h*4);CHECK(pixels);for(NSUInteger i=0;i<w*h;i++)pixels[i]=background; }
    NSGraphicsContext *context=gpu ? [NSGraphicsContext mineContextWithGPU:gpu width:w height:h backingScale:scale]
        : [NSGraphicsContext mineContextWithPixels:pixels width:w height:h backingScale:scale];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];
    @try {
        if(flipped)[context mineSetView:[[[GPUGradientFlippedView alloc] initWithFrame:NSMakeRect(0,0,width,height)] autorelease]];
        NSAffineTransformStruct transform={1,0,0,1,0,0};
        if(geometry){transform.m11=-1;transform.tX=width;}
        [context mineSetTransform:transform append:NO];
        if(style==1)[[NSBezierPath bezierPathWithRect:NSMakeRect(8,9,32,22)] addClip];
        // Odd dimensions put real pixel centers exactly on a duplicate stop's
        // discontinuity, including the 90/135 degree arithmetic regressions.
        NSBezierPath *path=[NSBezierPath bezierPathWithRect:style==1 ? NSMakeRect(4,5,21,15) : NSMakeRect(4,5,56,40)];
        NSGradient *value=gradient(style);
        const CGFloat angles[]={0,23,45,90,135,180,270,-30};
        const NSPoint centers[]={{0,0},{.25,-.5},{-.75,.25}};
        if(mode<8)[value drawInBezierPath:path angle:angles[mode]];
        else [value drawInBezierPath:path relativeCenterPosition:centers[mode-8]];
        if(context.mineGPUFailure)fprintf(stderr,"gradient failure: %s\n",context.mineGPUFailure.UTF8String);
        CHECK(!context.mineGPUFailure);
        if(gpu) {
            struct mine_ui_gpu_stats stats;CHECK(!mine_ui_gpu_get_stats(gpu,&stats));
            CHECK(stats.draw_calls>before.draw_calls && stats.readbacks==before.readbacks);
            pixels=malloc(w*h*4);CHECK(pixels);CHECK(!mine_ui_gpu_readback(gpu,pixels,w*h));
        }
        NSData *result=[NSData dataWithBytes:pixels length:w*h*4];if(gpu)free(pixels);
        return result;
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
}
int main(void) { @autoreleasepool {
    NSUInteger cases=0;unsigned maximum=0;
    for(NSUInteger scale=1;scale<=2;scale++) {
        uint64_t gpu=mine_ui_gpu_create(width*scale,height*scale,4);
        if(!gpu){fputs("SKIP: offscreen EGL UI renderer unavailable\n",stderr);return 77;}
        for(NSUInteger flip=0;flip<2;flip++)for(NSUInteger geometry=0;geometry<2;geometry++)
        for(NSUInteger style=0;style<3;style++)for(NSUInteger mode=0;mode<11;mode++) { @autoreleasepool {
            NSData *cpu=render(0,scale,flip,geometry,style,mode),*actual=render(gpu,scale,flip,geometry,style,mode);
            const uint32_t *a=cpu.bytes,*b=actual.bytes;CHECK(cpu.length==actual.length);
            for(NSUInteger i=0;i<cpu.length/4;i++)for(unsigned shift=0;shift<32;shift+=8) {
                int error=abs((int)((a[i]>>shift)&255)-(int)((b[i]>>shift)&255));
                if((unsigned)error>maximum)maximum=error;
                if(error>2)fprintf(stderr,"gradient mismatch scale=%lu flip=%lu geom=%lu style=%lu mode=%lu pixel=%lu cpu=%08x gpu=%08x\n",(unsigned long)scale,(unsigned long)flip,(unsigned long)geometry,(unsigned long)style,(unsigned long)mode,(unsigned long)i,a[i],b[i]);
                CHECK(error<=2);
            }
            cases++;
        }}
        CHECK(!mine_ui_gpu_destroy(gpu));
    }
    printf("gpu-gradients:%lu CPU/GPU pixel comparisons linear radial duplicate stops alpha clip 1x2x flips (max channel error %u)\n",(unsigned long)cases,maximum);
}return 0; }
