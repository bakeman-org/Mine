/* SPDX-License-Identifier: MIT -- explicit offscreen pixels, never UI readback presentation. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#include <string.h>
@interface NSGraphicsContext (GPUImageProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
- (void)mineSetView:(NSView *)view;
@end
@interface NSImage (GPUImageProbe)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface GPUImageFlippedView : NSView @end
@implementation GPUImageFlippedView
- (BOOL)isFlipped { return YES; }
@end
static const uint32_t background=0xff27394b;
static unsigned maximumError;
static NSData *render(NSImage *image,uint64_t gpu,NSUInteger scale,BOOL flip,BOOL respect,
                      NSUInteger geometry,NSUInteger style,NSCompositingOperation operation,CGFloat alpha) {
    NSUInteger width=48*scale,height=40*scale;
    uint32_t *pixels=NULL;
    if(gpu)CHECK(!mine_ui_gpu_begin(gpu,background));
    else { pixels=malloc(width*height*sizeof(*pixels));CHECK(pixels);for(NSUInteger i=0;i<width*height;i++)pixels[i]=background; }
    NSGraphicsContext *context=gpu ? [NSGraphicsContext mineContextWithGPU:gpu width:width height:height backingScale:scale]
        : [NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];
    @try {
        if(flip)[context mineSetView:[[[GPUImageFlippedView alloc] initWithFrame:NSMakeRect(0,0,48,40)] autorelease]];
        NSAffineTransformStruct transform={1,0,0,1,0,0};
        if(geometry==2){transform.m11=-1;transform.tX=48;}
        [context mineSetTransform:transform append:NO];
        // Exercise both ordinary fractional interpolation and the exact
        // pixel-center boundary ties at 2x (geometry 3).
        NSRect destination=geometry ? NSMakeRect(4.2,5.2,23.6,19.6) : NSMakeRect(4,5,24,20);
        if(geometry==3)destination=NSMakeRect(4.25,5.25,23.5,19.5);
        NSRect source=NSZeroRect;
        if(style==0)source=NSMakeRect(.5,.25,5,3.5);
        if(style==1)source=NSMakeRect(-1,-1,6,5); // Partly outside the bitmap must crop the target.
        image.capInsets=style>=3 && style<=6 ? (style==5 ? NSEdgeInsetsMake(2,3,2,3) : style==6 ? NSEdgeInsetsMake(.5,.5,.5,.5) : NSEdgeInsetsMake(1,1,1,1)) : NSEdgeInsetsZero;
        image.resizingMode=style==2 || style==4 || style==6 ? NSImageResizingModeTile : NSImageResizingModeStretch;
        if(style==4) {
            // Uses an actual retained GPU path mask on GPU, a CPU path mask on CPU.
            [[NSBezierPath bezierPathWithRect:NSMakeRect(8,8,24,20)] addClip];
        }
        [image drawInRect:destination fromRect:source operation:operation fraction:alpha respectFlipped:respect hints:nil];
        CHECK(!context.mineGPUFailure);
        if(gpu) {
            pixels=malloc(width*height*sizeof(*pixels));CHECK(pixels);
            CHECK(!mine_ui_gpu_readback(gpu,pixels,width*height));
        }
        NSData *result=[NSData dataWithBytes:pixels length:width*height*sizeof(*pixels)];
        if(gpu)free(pixels);
        return result;
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
}
static BOOL compare(NSData *cpu,NSData *gpu,NSUInteger *bad) {
    CHECK(cpu.length==gpu.length);
    const uint32_t *a=cpu.bytes,*b=gpu.bytes;
    for(NSUInteger i=0;i<cpu.length/4;i++)for(unsigned shift=0;shift<32;shift+=8) {
        unsigned x=(a[i]>>shift)&255,y=(b[i]>>shift)&255,error=x>y ? x-y : y-x;
        if(error>maximumError)maximumError=error;
        if(error>2){*bad=i;return NO;}
    }
    return YES;
}
static void largeTile(void) {
    const NSUInteger side=512,count=side*side;
    uint64_t gpu=mine_ui_gpu_create(side,side,1);CHECK(gpu);
    uint32_t texels[16];for(unsigned i=0;i<16;i++)texels[i]=0xff000000|((i*13)<<16)|((i*7)<<8)|(i*11);
    NSImage *image=[NSImage mineImageWithPremultipliedPixels:texels width:4 height:4];
    image.capInsets=NSEdgeInsetsMake(1,1,1,1);image.resizingMode=NSImageResizingModeTile;
    uint32_t *cpu=malloc(count*sizeof(*cpu)),*actual=malloc(count*sizeof(*actual));CHECK(cpu && actual);
    for(NSUInteger i=0;i<count;i++)cpu[i]=background;
    NSGraphicsContext *software=[NSGraphicsContext mineContextWithPixels:cpu width:side height:side backingScale:1];
    NSGraphicsContext *hardware=[NSGraphicsContext mineContextWithGPU:gpu width:side height:side backingScale:1];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:software];
    [image drawInRect:NSMakeRect(0,0,side,side)];
    CHECK(!mine_ui_gpu_begin(gpu,background));[NSGraphicsContext setCurrentContext:hardware];
    [image drawInRect:NSMakeRect(0,0,side,side)];CHECK(!hardware.mineGPUFailure);
    struct mine_ui_gpu_stats stats;CHECK(!mine_ui_gpu_get_stats(gpu,&stats));
    CHECK(stats.images==1 && stats.draw_calls==1 && stats.upload_bytes==sizeof(texels) && !stats.readbacks);
    CHECK(!mine_ui_gpu_readback(gpu,actual,count));
    NSUInteger bad=0;CHECK(compare([NSData dataWithBytes:cpu length:count*4],[NSData dataWithBytes:actual length:count*4],&bad));
    [NSGraphicsContext restoreGraphicsState];free(actual);CHECK(!mine_ui_gpu_destroy(gpu));
}
static void cacheAndMutation(void) {
    uint64_t gpu=mine_ui_gpu_create(24,24,1);CHECK(gpu);
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithGPU:gpu width:24 height:24 backingScale:1];
    uint32_t original[]={0xffa02040,0xff20a040,0xff4020a0,0xffa08020};
    NSImage *image=[NSImage mineImageWithPremultipliedPixels:original width:2 height:2];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];
    CHECK(!mine_ui_gpu_begin(gpu,background));[image drawInRect:NSMakeRect(0,0,8,8)];
    struct mine_ui_gpu_stats first,second;CHECK(!mine_ui_gpu_get_stats(gpu,&first));CHECK(first.upload_bytes==16 && first.images==1);
    CHECK(!mine_ui_gpu_begin(gpu,background));[image drawInRect:NSMakeRect(0,0,8,8)];
    CHECK(!mine_ui_gpu_get_stats(gpu,&second) && second.upload_bytes==first.upload_bytes);
    NSImage *copy=[[image copy] autorelease];[copy drawInRect:NSMakeRect(10,0,8,8)];
    CHECK(!mine_ui_gpu_get_stats(gpu,&second) && second.upload_bytes==first.upload_bytes+16);
    [image lockFocus];[NSColor.redColor setFill];NSRectFill(NSMakeRect(0,0,2,2));[image unlockFocus];
    CHECK(!mine_ui_gpu_begin(gpu,background));[image drawInRect:NSMakeRect(0,0,8,8)];[copy drawInRect:NSMakeRect(10,0,8,8)];
    CHECK(!mine_ui_gpu_get_stats(gpu,&second) && second.upload_bytes==first.upload_bytes+32);
    uint32_t pixels[24*24];CHECK(!mine_ui_gpu_readback(gpu,pixels,24*24));
    CHECK(pixels[20*24+3]==0xffff0000 && pixels[20*24+13]!=0xffff0000);
    uint64_t before=second.upload_bytes;[image recache];[image drawInRect:NSMakeRect(0,0,8,8)];
    CHECK(!mine_ui_gpu_get_stats(gpu,&second) && second.upload_bytes==before+16);
    __block NSUInteger paints=0;__block BOOL green=NO;
    NSImage *painted=[NSImage imageWithSize:NSMakeSize(2,2) flipped:NO drawingHandler:^BOOL(NSRect rect){
        paints++;[(green ? NSColor.greenColor : NSColor.blueColor) setFill];NSRectFill(rect);return YES;
    }];
    [painted drawInRect:NSMakeRect(0,10,4,4)];CHECK(paints==1);
    [painted drawInRect:NSMakeRect(0,10,4,4)];CHECK(paints==1);
    green=YES;[painted recache];[painted drawInRect:NSMakeRect(0,10,4,4)];CHECK(paints==2);
    CHECK(!context.mineGPUFailure);
    [NSGraphicsContext restoreGraphicsState];CHECK(!mine_ui_gpu_destroy(gpu));
}
int main(void) {
    @try { @autoreleasepool {
        uint32_t source[24];
        for(unsigned y=0;y<4;y++)for(unsigned x=0;x<6;x++) {
            unsigned a=(x+y)%3 ? 255 : 128;
            source[y*6+x]=(a<<24)|(((x*37+y*19)%(a+1))<<16)|(((x*11+y*43)%(a+1))<<8)|((x*29+y*7)%(a+1));
        }
        NSImage *image=[NSImage mineImageWithPremultipliedPixels:source width:6 height:4];NSUInteger count=0;
        for(NSUInteger scale=1;scale<=2;scale++) {
            uint64_t gpu=mine_ui_gpu_create(48*scale,40*scale,1);
            if(!gpu){fputs("SKIP: offscreen EGL UI renderer unavailable\n",stderr);return 77;}
            for(NSUInteger flip=0;flip<2;flip++)for(NSUInteger respect=0;respect<2;respect++)
            for(NSUInteger geometry=0;geometry<4;geometry++)for(NSUInteger style=0;style<8;style++)
            for(NSUInteger operation=NSCompositeClear;operation<=NSCompositeSourceOver;operation++)
            for(NSUInteger half=0;half<2;half++) { @autoreleasepool {
                NSData *cpu=render(image,0,scale,flip,respect,geometry,style,operation,half ? .5 : 1);
                NSData *actual=render(image,gpu,scale,flip,respect,geometry,style,operation,half ? .5 : 1);
                NSUInteger bad=0;
                if(!compare(cpu,actual,&bad)) {
                    fprintf(stderr,"GPU image mismatch scale=%lu flip=%lu respect=%lu geometry=%lu style=%lu operation=%lu half=%lu pixel=%lu cpu=%08x gpu=%08x max=%u\n",
                        (unsigned long)scale,(unsigned long)flip,(unsigned long)respect,(unsigned long)geometry,(unsigned long)style,(unsigned long)operation,(unsigned long)half,(unsigned long)bad,
                        ((const uint32_t *)cpu.bytes)[bad],((const uint32_t *)actual.bytes)[bad],maximumError);return 1;
                }
                count++;
            }}
            struct mine_ui_gpu_stats stats;CHECK(!mine_ui_gpu_get_stats(gpu,&stats));
            CHECK(stats.upload_bytes==sizeof(source) && stats.images==768 && stats.readbacks==768);
            CHECK(!mine_ui_gpu_destroy(gpu));
        }
        CHECK(count==1536);largeTile();cacheAndMutation();
        printf("gpu-images:1536 CPU/GPU pixel comparisons 1x/2x flip source crop fractional caps tiles mask copy clear alpha; 512-square tile one quad; version cache focus recache copy independent (max channel error %u)\n",maximumError);
    }} @catch(NSException *exception){fprintf(stderr,"%s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 1;}
    return 0;
}
