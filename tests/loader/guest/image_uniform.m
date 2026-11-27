/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#include <string.h>
@interface NSGraphicsContext (UniformProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
- (void)mineSetView:(NSView *)view;
@end
@interface NSImage (UniformProbe)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface UniformFlippedView : NSView @end
@implementation UniformFlippedView
- (BOOL)isFlipped { return YES; }
@end
static uint32_t background(NSUInteger x,NSUInteger y) {
    unsigned a=160+(x+2*y)%96;
    return (a<<24)|(((x*7+y*3)%(a+1))<<16)|(((x*2+y*5)%(a+1))<<8)|((x*11+y)%(a+1));
}
static NSData *render(NSImage *image,NSUInteger density,NSUInteger style,NSUInteger geometry,NSCompositingOperation op,CGFloat alpha,BOOL masked) {
    NSUInteger width=64*density,height=48*density;
    uint32_t *pixels=malloc(width*height*sizeof(*pixels));CHECK(pixels);
    for(NSUInteger y=0;y<height;y++)for(NSUInteger x=0;x<width;x++)pixels[y*width+x]=background(x,y);
    NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:density];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:ctx];
    if(masked){
        NSMutableData *mask=[NSMutableData dataWithLength:width*height];memset(mask.mutableBytes,255,mask.length);
        [ctx mineInstallClip:mask bounds:NSMakeRect(0,0,width,height)];
    }
    BOOL flip=style==3 || style==4 || style==5;
    if(flip)[ctx mineSetView:[[[UniformFlippedView alloc] initWithFrame:NSMakeRect(0,0,64,48)] autorelease]];
    NSAffineTransformStruct transform={1,0,0,1,0,0};
    if(style==2 || style==4 || style==5){transform.m11=-1;transform.tX=64;}
    if(style==3 || style==4){transform.m22=-1;transform.tY=48;}
    if(style==6)transform.m12=.25; // Non-axis-aligned input must keep the general path.
    NSRect destination=NSMakeRect(5,4,28,22);
    if(geometry==1)destination=NSMakeRect(5.1,4.3,28.3,21.4);
    if(geometry==2)destination=NSMakeRect(5.5,4.5,27,21);
    if(geometry==3 || geometry==4){
        transform.tX+=.15;transform.tY+=.35;
        transform.m11*=geometry==3?1.125:.75;
        transform.m22*=geometry==3?.875:1.25;
    }
    if(geometry==4)destination=NSMakeRect(5.225,4.175,27.6,21.7);
    if(geometry==5){
        destination=NSMakeRect(-2.3,-1.7,31.1,24.8);
        transform.m11*=1.05;transform.m22*=.95;transform.tX+=.1;transform.tY+=.2;
    }
    [ctx mineSetTransform:transform append:NO];
    if(style==1 || style==3 || style==5)
        NSRectClip(geometry==4 ? NSMakeRect(7.375,6.125,19.6,14.3) : NSMakeRect(7,6,20,14));
    image.capInsets=(style==1 || style==3)?(NSEdgeInsets){.5,.5,.5,.5}:(NSEdgeInsets){0,0,0,0};
    image.resizingMode=(style==2 || style==4)?NSImageResizingModeTile:NSImageResizingModeStretch;
    [image drawInRect:destination fromRect:NSZeroRect operation:op fraction:alpha respectFlipped:YES hints:nil];
    NSData *result=[NSData dataWithBytes:pixels length:width*height*sizeof(*pixels)];
    if(geometry==5)CHECK(((const uint32_t *)result.bytes)[(height/2)*width+width/2]==background(width/2,height/2));
    else CHECK(((const uint32_t *)result.bytes)[0]==background(0,0));
    [NSGraphicsContext restoreGraphicsState];return result;
}
int main(void){@autoreleasepool{
    const uint32_t sourceColors[]={0xff2040a0,0x80402010,0};
    NSUInteger cases=0;
    for(NSUInteger source=0;source<3;source++)for(NSUInteger density=1;density<=2;density++)
    for(NSUInteger style=0;style<7;style++)for(NSUInteger geometry=0;geometry<6;geometry++)
    for(NSUInteger op=NSCompositeClear;op<=NSCompositeSourceOver;op++)
    for(NSUInteger half=0;half<2;half++){@autoreleasepool{
        uint32_t samples[6];for(unsigned i=0;i<6;i++)samples[i]=sourceColors[source];
        NSImage *image=[NSImage mineImageWithPremultipliedPixels:samples width:3 height:2];
        NSData *fast=render(image,density,style,geometry,op,half?.5:1,NO);
        NSData *reference=render(image,density,style,geometry,op,half?.5:1,YES);
        if(![fast isEqual:reference]){
            const uint32_t *a=fast.bytes,*b=reference.bytes;
            for(NSUInteger i=0;i<fast.length/4;i++)if(a[i]!=b[i]){
                fprintf(stderr,"uniform image source=%lu density=%lu style=%lu geometry=%lu op=%lu half=%lu pixel=%lu fast=%08x masked=%08x\n",(unsigned long)source,(unsigned long)density,(unsigned long)style,(unsigned long)geometry,(unsigned long)op,(unsigned long)half,(unsigned long)i,a[i],b[i]);break;
            }abort();
        }
        cases++;
    }}
    // A single different final source pixel must not become a constant fill.
    const uint32_t pattern[]={0xff102030,0xff102030,0xff102030,0xff102030,0xff102030,0xfff0e020};
    NSImage *nonuniform=[NSImage mineImageWithPremultipliedPixels:pattern width:3 height:2];
    NSData *drawn=render(nonuniform,2,0,0,NSCompositeCopy,1,NO),*reference=render(nonuniform,2,0,0,NSCompositeCopy,1,YES);
    CHECK([drawn isEqual:reference]);
    const uint32_t *pixels=drawn.bytes;uint32_t first=pixels[(96-1-10)*128+20];BOOL varied=NO;
    for(NSUInteger y=10;y<44;y++)for(NSUInteger x=20;x<60;x++)if(pixels[(96-1-y)*128+x]!=first)varied=YES;
    CHECK(varied);
    printf("image-uniform:%lu exact all255-mask comparisons fractional dst/transform opaque/translucent/clear stretch cap tile flips clips copy over half-alpha 1x/2x; nonuniform preserved\n",(unsigned long)cases);
}return 0;}
