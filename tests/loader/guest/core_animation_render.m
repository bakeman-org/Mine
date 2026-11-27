/* SPDX-License-Identifier: MIT -- drawing probes for shared CA/CG implementations. */
#include "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#import "../../../src/frameworks/QuartzCore/CAAnimationPrivate.h"
#include <math.h>
#include <MineSwiftUIHosting/MineHosting.h>
@interface NSView (MineCARenderProbe)
- (void)mineDrawTreeInContext:(NSGraphicsContext *)context;
@end
@interface NSGraphicsContext (MineCARenderProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
@interface CATileObserver:NSObject
@property int draws;
@property BOOL invalidatesOnDraw;
@end
@implementation CATileObserver
- (void)drawLayer:(CALayer *)layer inContext:(CGContextRef)c{++_draws;CGContextSetRGBFillColor(c,0,1,0,1);CGContextFillRect(c,layer.bounds);if(_invalidatesOnDraw)[layer.modelLayer setNeedsDisplay];}
@end
static CGContextRef bitmap(unsigned w,unsigned h){CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();CGContextRef c=CGBitmapContextCreate(NULL,w,h,8,w*4,space,kCGImageAlphaPremultipliedFirst|kCGBitmapByteOrder32Little);CGColorSpaceRelease(space);CHECK(c);return c;}
static uint32_t at(CGContextRef c,unsigned x,unsigned y){return ((uint32_t *)CGBitmapContextGetData(c))[(CGBitmapContextGetHeight(c)-1-y)*CGBitmapContextGetWidth(c)+x];}
static void hostingDraw(void *raw,double width,double height){(void)raw;[NSColor.redColor setFill];NSRectFill(NSMakeRect(0,0,width,height));}
static void rasterization(void) {
    CALayer *root=[CALayer layer],*child=[CALayer layer];
    CHECK(!root.shouldRasterize && root.rasterizationScale==1);
    CHECK([[CALayer defaultValueForKey:@"rasterizationScale"] doubleValue]==1);
    CATileObserver *observer=[[[CATileObserver alloc] init] autorelease];
    root.delegate=observer;root.bounds=CGRectMake(5,9,8,6);root.contentsScale=3;
    root.shouldRasterize=YES;root.rasterizationScale=2;root.opacity=.5;
    child.frame=CGRectMake(7,10,3,3);CGColorRef blue=CGColorCreateGenericRGB(0,0,1,1);
    child.backgroundColor=blue;[root addSublayer:child];CGColorRelease(blue);
    CGRect bounds;CGImageRef first=mineCACopyRasterizedLayer(root.presentationLayer,&bounds);
    CHECK(first && CGImageGetWidth(first)==16 && CGImageGetHeight(first)==12 && CGRectEqualToRect(bounds,root.bounds));
    CHECK(observer.draws==1 && root.contentsScale==3);
    CGImageRef repeat=mineCACopyRasterizedLayer(root.presentationLayer,&bounds);
    CHECK(first==repeat && observer.draws==1);CGImageRelease(repeat);
    root.opacity=.25;root.position=CGPointMake(40,50);
    repeat=mineCACopyRasterizedLayer(root.presentationLayer,&bounds);
    CHECK(first==repeat && observer.draws==1);CGImageRelease(repeat);
    CGContextRef context=bitmap(20,20);[root renderInContext:context];
    CHECK((at(context,6,12)>>24)==64 && (at(context,8,11)>>24)==64);
    CHECK((at(context,6,12)&0xffffff)==0x004000 && (at(context,8,11)&0xffffff)==0x000040);
    CGContextRelease(context);
    CGColorRef red=CGColorCreateGenericRGB(1,0,0,1);child.backgroundColor=red;CGColorRelease(red);
    repeat=mineCACopyRasterizedLayer(root.presentationLayer,&bounds);
    CHECK(observer.draws==2 && repeat!=first);CGImageRelease(first);CGImageRelease(repeat);
    root.rasterizationScale=.5;
    repeat=mineCACopyRasterizedLayer(root.presentationLayer,&bounds);
    CHECK(CGImageGetWidth(repeat)==4 && CGImageGetHeight(repeat)==3 && observer.draws==3);CGImageRelease(repeat);
    CALayer *copy=[[[CALayer alloc] initWithLayer:root] autorelease];
    CHECK(copy.shouldRasterize && copy.rasterizationScale==.5 && copy.contentsScale==3);
    NSData *archive=[NSKeyedArchiver archivedDataWithRootObject:root];
    copy=[NSKeyedUnarchiver unarchiveObjectWithData:archive];
    CHECK(copy.shouldRasterize && copy.rasterizationScale==.5 && copy.contentsScale==3);
    child.frame=CGRectMake(14,9,4,4);root.rasterizationScale=1;
    repeat=mineCACopyRasterizedLayer(root.presentationLayer,&bounds);
    CHECK(CGRectContainsRect(bounds,child.frame) && bounds.size.width==13);CGImageRelease(repeat);
    root.masksToBounds=YES;
    repeat=mineCACopyRasterizedLayer(root.presentationLayer,&bounds);
    CHECK(CGRectEqualToRect(bounds,root.bounds) && CGImageGetWidth(repeat)==8);CGImageRelease(repeat);
    CALayer *shadow=[CALayer layer];shadow.bounds=CGRectMake(0,0,4,4);shadow.shouldRasterize=YES;
    shadow.backgroundColor=CGColorCreateGenericRGB(1,0,0,1);
    CGColorRelease(shadow.backgroundColor);shadow.shadowColor=CGColorCreateGenericRGB(0,0,0,1);
    CGColorRelease(shadow.shadowColor);shadow.shadowOpacity=1;shadow.shadowOffset=CGSizeMake(4,0);shadow.shadowRadius=0;shadow.opacity=.5;
    repeat=mineCACopyRasterizedLayer(shadow.presentationLayer,&bounds);
    CHECK(CGRectEqualToRect(bounds,CGRectMake(0,0,8,4)));CGImageRelease(repeat);
    context=bitmap(12,8);[shadow renderInContext:context];
    CHECK(at(context,1,1)==0x80800000 && at(context,6,1)==0x80000000);CGContextRelease(context);
    CAFilter *filter=[CAFilter filterWithType:kCAFilterColorMonochrome];
    [filter setValue:(id)CGColorGetConstantColor(kCGColorBlack) forKey:@"inputColor"];
    shadow.shadowOpacity=0;shadow.filters=@[filter];
    context=bitmap(8,8);[shadow renderInContext:context];CHECK(at(context,1,1)==0x80000000);CGContextRelease(context);
    [filter setValue:@0 forKey:@"inputAmount"];
    context=bitmap(8,8);[shadow renderInContext:context];CHECK(at(context,1,1)==0x80800000);CGContextRelease(context);
    CALayer *outer=[CALayer layer],*middle=[CALayer layer],*leaf=[CALayer layer];
    outer.bounds=middle.frame=leaf.frame=CGRectMake(0,0,4,4);middle.opacity=leaf.opacity=.5;
    leaf.backgroundColor=shadow.backgroundColor;[outer addSublayer:middle];[middle addSublayer:leaf];
    outer.shouldRasterize=YES;
    context=bitmap(4,4);[outer renderInContext:context];CHECK(at(context,1,1)==0x40400000);CGContextRelease(context);
    outer.shouldRasterize=NO;
    context=bitmap(4,4);[outer renderInContext:context];CHECK(at(context,1,1)==0x40400000);CGContextRelease(context);
    CALayer *mutating=[CALayer layer];mutating.bounds=CGRectMake(0,0,4,4);mutating.shouldRasterize=YES;
    mutating.delegate=observer;observer.invalidatesOnDraw=YES;int before=observer.draws;
    repeat=mineCACopyRasterizedLayer(mutating.presentationLayer,&bounds);CGImageRelease(repeat);
    repeat=mineCACopyRasterizedLayer(mutating.presentationLayer,&bounds);CGImageRelease(repeat);
    CHECK(observer.draws==before+2);observer.invalidatesOnDraw=NO;
    repeat=mineCACopyRasterizedLayer(mutating.presentationLayer,&bounds);CGImageRelease(repeat);
    repeat=mineCACopyRasterizedLayer(mutating.presentationLayer,&bounds);CGImageRelease(repeat);
    CHECK(observer.draws==before+3);
    puts("quartz-raster: independent scale, static cache, composition opacity, child invalidation, coding, overflow, clipping, shadow, mutable filters");
}
static void rasterizationGPU(uint64_t renderer) {
    NSView *view=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,8,4)] autorelease];view.wantsLayer=YES;
    CALayer *root=view.layer,*child=[CALayer layer];root.shouldRasterize=YES;root.rasterizationScale=2;
    CGColorRef red=CGColorCreateGenericRGB(1,0,0,1),blue=CGColorCreateGenericRGB(0,0,1,1);
    root.backgroundColor=red;child.backgroundColor=blue;child.frame=CGRectMake(4,0,4,4);[root addSublayer:child];
    CGColorRelease(red);CGColorRelease(blue);
    uint32_t pixels[96*64];struct mine_ui_gpu_stats first,second;
    NSGraphicsContext *context=[NSGraphicsContext mineContextWithGPU:renderer width:96 height:64 backingScale:1];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];
    CHECK(!mine_ui_gpu_begin(renderer,0));[view mineDrawTreeInContext:context];CHECK(!context.mineGPUFailure);
    CHECK(!mine_ui_gpu_readback(renderer,pixels,96*64));
    CHECK(pixels[62*96+1]==0xffff0000 && pixels[62*96+6]==0xff0000ff);
    CHECK(!mine_ui_gpu_get_stats(renderer,&first));
    CHECK(!mine_ui_gpu_begin(renderer,0));[view mineDrawTreeInContext:context];CHECK(!context.mineGPUFailure);
    CHECK(!mine_ui_gpu_get_stats(renderer,&second));
    CHECK(second.upload_bytes==first.upload_bytes && second.readbacks==first.readbacks);
    CGColorRef green=CGColorCreateGenericRGB(0,1,0,1);child.backgroundColor=green;CGColorRelease(green);
    CHECK(!mine_ui_gpu_begin(renderer,0));[view mineDrawTreeInContext:context];
    CHECK(!mine_ui_gpu_readback(renderer,pixels,96*64));CHECK(pixels[62*96+6]==0xff00ff00);
    CGContextRef bitmapSource=bitmap(2,1);uint32_t *source=CGBitmapContextGetData(bitmapSource);
    source[0]=0xffff0000;source[1]=0xff0000ff;CGImageRef image=CGBitmapContextCreateImage(bitmapSource);
    NSImage *sample=[[[NSImage alloc] initWithCGImage:image size:NSMakeSize(2,1)] autorelease];
    CGImageRelease(image);CGContextRelease(bitmapSource);
    NSDictionary *nearest=@{NSImageHintInterpolation:@(NSImageInterpolationNone)};
    CHECK(!mine_ui_gpu_begin(renderer,0));
    [sample drawInRect:NSMakeRect(0,0,8,1) fromRect:NSZeroRect operation:NSCompositeCopy fraction:1 respectFlipped:NO hints:nearest];
    CHECK(!mine_ui_gpu_readback(renderer,pixels,96*64));
    for (unsigned i=0;i<8;i++) CHECK(pixels[63*96+i]==(i<4?0xffff0000:0xff0000ff));
    uint32_t *cpu=calloc(8,4);CHECK(cpu);
    NSGraphicsContext *cpuContext=[NSGraphicsContext mineContextWithPixels:cpu width:8 height:1 backingScale:1];
    [NSGraphicsContext setCurrentContext:cpuContext];
    [sample drawInRect:NSMakeRect(0,0,8,1) fromRect:NSZeroRect operation:NSCompositeCopy fraction:1 respectFlipped:NO hints:nearest];
    for (unsigned i=0;i<8;i++) CHECK(cpu[i]==(i<4?0xffff0000:0xff0000ff));
    [NSGraphicsContext restoreGraphicsState];
    puts("quartz-raster GPU: cached texture reused without upload/readback, child update visible, nearest image hints CPU/GPU");
}
int main(void){@autoreleasepool{@try{
 rasterization();
 uint32_t borrowed[16]={0};@autoreleasepool{NSGraphicsContext *context=[NSGraphicsContext mineContextWithBorrowedPixels:borrowed width:4 height:4 backingScale:1];CHECK(context.mineCanvas.pixels==borrowed);[NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];[NSColor.redColor setFill];NSRectFill(NSMakeRect(0,0,4,4));[NSGraphicsContext restoreGraphicsState];}CHECK(borrowed[0]==0xffff0000);borrowed[0]=0;
 uint32_t snapshot[64]={0};@autoreleasepool{MineHostingCallbacks callbacks={hostingDraw,NULL,NULL};void *surface=mine_hosting_surface_create(NULL,callbacks);mine_hosting_surface_snapshot(surface,snapshot,8,8);mine_hosting_surface_release(surface);}CHECK(snapshot[0]==0xffff0000&&snapshot[63]==0xffff0000);
 CGColorRef red=CGColorCreateGenericRGB(1,0,0,1),blue=CGColorCreateGenericRGB(0,0,1,1),black=CGColorCreateGenericGray(0,1);
 CAGradientLayer *g=[CAGradientLayer layer];g.bounds=(CGRect){{0,0},{32,16}};g.startPoint=(CGPoint){0,0};g.endPoint=(CGPoint){1,0};g.colors=@[(id)red,(id)blue];g.locations=@[@0,@1];CGContextRef c=bitmap(32,16);[g renderInContext:c];CHECK(((at(c,0,7)>>16)&255)>245&&(at(c,0,7)&255)<10);CHECK((at(c,31,7)&255)>245&&((at(c,31,7)>>16)&255)<10);CGContextRelease(c);
 CAShapeLayer *shape=[CAShapeLayer layer];shape.bounds=(CGRect){{0,0},{32,32}};CGMutablePathRef path=CGPathCreateMutable();CGPathAddRect(path,NULL,(CGRect){{3,3},{26,26}});CGPathAddRect(path,NULL,(CGRect){{10,10},{12,12}});shape.path=path;shape.fillRule=kCAFillRuleEvenOdd;shape.fillColor=red;c=bitmap(32,32);[shape renderInContext:c];CHECK(at(c,5,5)==0xffff0000);CHECK(at(c,16,16)==0);CGContextRelease(c);shape.strokeColor=blue;shape.lineWidth=2;shape.lineDashPattern=@[@4,@2];shape.strokeStart=.1;shape.strokeEnd=.8;c=bitmap(32,32);[shape renderInContext:c];unsigned bluePixels=0;for(unsigned i=0;i<1024;++i)bluePixels+=(((uint32_t *)CGBitmapContextGetData(c))[i]&255)>100;CHECK(bluePixels>20);CGContextRelease(c);CGPathRelease(path);
 CGColorRef translucent=CGColorCreateGenericRGB(1,0,0,.5);CAShapeLayer *cached=[CAShapeLayer layer];cached.bounds=(CGRect){{0,0},{16,16}};CGPathRef box=CGPathCreateWithRect(cached.bounds,NULL);cached.path=box;cached.fillColor=translucent;[cached display];c=bitmap(16,16);[cached renderInContext:c];CHECK(((at(c,8,8)>>24)&255)==128);CGContextRelease(c);CGPathRelease(box);CGColorRelease(translucent);
 CATextLayer *text=[CATextLayer layer];text.bounds=(CGRect){{0,0},{120,48}};text.string=@"Mine GPU";text.fontSize=18;text.foregroundColor=black;text.alignmentMode=kCAAlignmentCenter;c=bitmap(120,48);[text renderInContext:c];unsigned ink=0;for(unsigned i=0;i<120*48;++i)ink+=(((uint32_t *)CGBitmapContextGetData(c))[i]>>24)>0;CHECK(ink>50);CGContextRelease(c);text.wrapped=YES;text.string=@"line one line two line three";c=bitmap(120,48);[text renderInContext:c];ink=0;for(unsigned i=0;i<120*48;++i)ink+=(((uint32_t *)CGBitmapContextGetData(c))[i]>>24)>0;CHECK(ink>100);CGContextRelease(c);
 CALayer *root=[CALayer layer],*child=[CALayer layer];root.bounds=(CGRect){{0,0},{200,100}};child.frame=(CGRect){{0,0},{5,5}};root.layoutManager=[CAConstraintLayoutManager layoutManager];[root addSublayer:child];[child addConstraint:[CAConstraint constraintWithAttribute:kCAConstraintMinX relativeTo:@"superlayer" attribute:kCAConstraintMinX offset:10]];[child addConstraint:[CAConstraint constraintWithAttribute:kCAConstraintMaxX relativeTo:@"superlayer" attribute:kCAConstraintMaxX offset:-10]];[child addConstraint:[CAConstraint constraintWithAttribute:kCAConstraintHeight relativeTo:@"superlayer" attribute:kCAConstraintHeight scale:0 offset:24]];[child addConstraint:[CAConstraint constraintWithAttribute:kCAConstraintMidY relativeTo:@"superlayer" attribute:kCAConstraintMidY]];[root layoutIfNeeded];CHECK(child.frame.origin.x==10&&child.frame.size.width==180&&child.frame.origin.y==38&&child.frame.size.height==24);
 CAScrollLayer *scroll=[CAScrollLayer layer];scroll.bounds=(CGRect){{0,0},{40,30}};[scroll scrollToRect:(CGRect){{100,80},{5,5}}];CHECK(scroll.bounds.origin.x==65&&scroll.bounds.origin.y==55);scroll.scrollMode=kCAScrollHorizontally;[scroll scrollToPoint:(CGPoint){9,8}];CHECK(scroll.bounds.origin.x==9&&scroll.bounds.origin.y==55);
 CATiledLayer *tiles=[CATiledLayer layer];tiles.bounds=(CGRect){{0,0},{40,40}};tiles.tileSize=(CGSize){20,20};CATileObserver *observer=[[[CATileObserver alloc]init]autorelease];tiles.delegate=observer;c=bitmap(40,40);[tiles renderInContext:c];CHECK(observer.draws==4);CHECK(at(c,1,1)==0xff00ff00&&at(c,39,39)==0xff00ff00);CGContextRelease(c);
 puts("quartz-render: gradient shape evenodd dash trim real CoreText constraint scroll tiled drawing");
 NSView *view=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,96,64)]autorelease];view.wantsLayer=YES;g.frame=(CGRect){{3,3},{32,16}};[view.layer addSublayer:g];shape.frame=(CGRect){{3,25},{32,32}};[view.layer addSublayer:shape];text.frame=(CGRect){{40,3},{54,52}};text.fontSize=14;text.wrapped=YES;text.string=@"Mine GPU";[view.layer addSublayer:text];
 uint32_t *cpu=calloc(96*64,4),*gpu=calloc(96*64,4);CHECK(cpu&&gpu);[NSGraphicsContext saveGraphicsState];NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:cpu width:96 height:64 backingScale:1];NSGraphicsContext *cpuContext=context;[NSGraphicsContext setCurrentContext:context];[view mineDrawTreeInContext:context];uint64_t renderer=mine_ui_gpu_create(96,64,4);if(!renderer){puts("quartz-render: EGL unavailable, GPU cases skipped");[NSGraphicsContext restoreGraphicsState];free(gpu);CGColorRelease(red);CGColorRelease(blue);CGColorRelease(black);return 0;}CHECK(!mine_ui_gpu_begin(renderer,0));context=[NSGraphicsContext mineContextWithGPU:renderer width:96 height:64 backingScale:1];[NSGraphicsContext setCurrentContext:context];[view mineDrawTreeInContext:context];if(context.mineGPUFailure)fprintf(stderr,"CA GPU failure: %s\n",context.mineGPUFailure.UTF8String);CHECK(!context.mineGPUFailure);CHECK(!mine_ui_gpu_readback(renderer,gpu,96*64));const unsigned points[][2]={{4,10},{18,10},{33,10},{8,30},{19,41},{38,35}};for(unsigned i=0;i<sizeof(points)/sizeof(points[0]);++i){unsigned index=(63-points[i][1])*96+points[i][0];for(unsigned shift=0;shift<32;shift+=8){int error=abs((int)((cpu[index]>>shift)&255)-(int)((gpu[index]>>shift)&255));if(error>2)fprintf(stderr,"CA CPU/GPU pixel %u,%u: %08x %08x\n",points[i][0],points[i][1],cpu[index],gpu[index]);CHECK(error<=2);}}
 struct mine_ui_gpu_stats stats;CHECK(!mine_ui_gpu_get_stats(renderer,&stats));CHECK(stats.paths>=2&&stats.draw_calls>3&&stats.readbacks==1);CHECK(!mine_ui_gpu_begin(renderer,0));[view mineDrawTreeInContext:context];struct mine_ui_gpu_stats next;CHECK(!mine_ui_gpu_get_stats(renderer,&next));/* Small streamed gradient parameters remain; the text image must stay cached. */CHECK(next.upload_bytes-stats.upload_bytes<54*52*4);rasterizationGPU(renderer);[NSGraphicsContext setCurrentContext:cpuContext];CHECK(!mine_ui_gpu_destroy(renderer));[NSGraphicsContext restoreGraphicsState];free(gpu);CGColorRelease(red);CGColorRelease(blue);CGColorRelease(black);puts("quartz-render: live GPU gradient shape text composition presentation cache without repeated upload");
 }@catch(NSException *e){fprintf(stderr,"CA RENDER EXCEPTION %s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 2;}}return 0;}
