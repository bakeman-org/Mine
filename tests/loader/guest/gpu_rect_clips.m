/* SPDX-License-Identifier: MIT -- subdividing a straight edge preserves clip coverage. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
static NSBezierPath *rectangle(NSRect r,BOOL subdivide) {
    NSBezierPath *p=[NSBezierPath bezierPath];[p moveToPoint:r.origin];
    if(subdivide)[p lineToPoint:NSMakePoint(NSMidX(r),NSMinY(r))];
    [p lineToPoint:NSMakePoint(NSMaxX(r),NSMinY(r))];
    [p lineToPoint:NSMakePoint(NSMaxX(r),NSMaxY(r))];
    [p lineToPoint:NSMakePoint(NSMinX(r),NSMaxY(r))];[p closePath];return p;
}
static NSBezierPath *triangle(void) {
    NSBezierPath *p=[NSBezierPath bezierPath];[p moveToPoint:NSMakePoint(3,2)];
    [p lineToPoint:NSMakePoint(60,7)];[p lineToPoint:NSMakePoint(31,53)];[p closePath];return p;
}
static NSData *render(uint64_t gpu,unsigned scale,unsigned scene,BOOL subdivide) {
    CHECK(!mine_ui_gpu_begin(gpu,0xff17395b));
    NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithGPU:gpu width:64*scale height:56*scale backingScale:scale];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:ctx];
    @try {
        if(scene==2){NSAffineTransform *t=[NSAffineTransform transform];[t rotateByDegrees:13];[t concat];}
        if(scene==8){NSAffineTransform *t=[NSAffineTransform transform];[t translateXBy:64 yBy:56];[t scaleXBy:-1 yBy:-1];[t concat];}
        if(scene==3||scene==4||scene==5)[triangle() addClip];
        NSBezierPath *clip=rectangle(scene==1?NSMakeRect(8.25,9.25,32.5,22.5):NSMakeRect(8,9,32,22),subdivide);
        if(scene==6){clip=[NSBezierPath bezierPath];[clip moveToPoint:NSMakePoint(8,9)];[clip lineToPoint:NSMakePoint(40,31)];[clip lineToPoint:NSMakePoint(8,31)];[clip lineToPoint:NSMakePoint(40,9)];[clip closePath];}
        if(scene==7){[clip appendBezierPathWithRect:NSMakeRect(15,15,10,10)];clip.windingRule=NSEvenOddWindingRule;}
        if(scene==5)[ctx saveGraphicsState];
        if(scene==4)[clip setClip];else[clip addClip];
        NSGradient *g=[[[NSGradient alloc] initWithStartingColor:[NSColor colorWithSRGBRed:.1 green:.7 blue:.3 alpha:.6] endingColor:[NSColor colorWithSRGBRed:.8 green:.2 blue:.4 alpha:.9]] autorelease];
        [g drawInBezierPath:rectangle(NSMakeRect(0,0,64,56),subdivide) angle:23];
        if(scene==5){[ctx restoreGraphicsState];[NSColor.blueColor setFill];NSRectFill(NSMakeRect(0,0,7,56));}
        CHECK(!ctx.mineGPUFailure);uint32_t pixels[64*56*4];
        CHECK(!mine_ui_gpu_readback(gpu,pixels,64*56*scale*scale));
        return [NSData dataWithBytes:pixels length:64*56*scale*scale*4];
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
}
int main(void){@autoreleasepool {
    unsigned cases=0;
    for(unsigned scale=1;scale<=2;scale++) {
        uint64_t gpu=mine_ui_gpu_create(64*scale,56*scale,4);
        if(!gpu){fputs("SKIP: offscreen EGL UI renderer unavailable\n",stderr);return 77;}
        for(unsigned scene=0;scene<9;scene++){@autoreleasepool{
            NSData *a=render(gpu,scale,scene,NO),*b=render(gpu,scale,scene,YES);
            CHECK([a isEqual:b]);cases++;
        }}
        CHECK(!mine_ui_gpu_begin(gpu,0));struct mine_ui_gpu_stats before,after;
        CHECK(!mine_ui_gpu_get_stats(gpu,&before));
        NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithGPU:gpu width:64*scale height:56*scale backingScale:scale];
        [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:ctx];
        [[NSBezierPath bezierPathWithRect:NSMakeRect(4,5,40,30)] addClip];
        [[NSBezierPath bezierPathWithRect:NSMakeRect(6,7,20,20)] addClip];
        [NSColor.redColor setFill];NSRectFill(NSMakeRect(0,0,64,56));
        CHECK(!ctx.mineGPUFailure && !mine_ui_gpu_get_stats(gpu,&after));
        CHECK(after.paths==before.paths && after.readbacks==before.readbacks);
        [NSGraphicsContext restoreGraphicsState];CHECK(!mine_ui_gpu_destroy(gpu));
    }
    printf("gpu-rect-clips:%u exact edge-subdivision comparisons nested replace restore fractional rotated holes 1x2x; aligned clips allocate no path masks\n",cases);
}return 0;}
