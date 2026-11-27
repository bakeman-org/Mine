/* SPDX-License-Identifier: MIT -- authored disclosure geometry/content probe. */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <mine/ui_gpu_abi.h>
#include <stdint.h>
#include <string.h>
@interface NSGraphicsContext (DisclosureProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
+ (instancetype)mineContextWithGPU:(uint64_t)gpu width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@property(readonly) NSString *mineGPUFailure;
- (void)mineSetView:(NSView *)view;
@end
@interface NSImage (DisclosureProbe)
+ (instancetype)mineImageWithPremultipliedPixels:(const uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height;
@end
@interface DisclosureFlippedView : NSView @end
@implementation DisclosureFlippedView
- (BOOL)isFlipped{return YES;}
@end
@interface DisclosureReceiver : NSObject
@property NSUInteger actions;
- (void)clicked:(id)sender;
@end
@implementation DisclosureReceiver
- (void)clicked:(id)sender{++_actions;}
@end
static const unsigned side=32;
static NSUInteger cases;
static NSData *renderWithView(NSButtonCell *cell,NSUInteger scale,BOOL flipped,uint64_t gpu,BOOL standalone) {
    NSUInteger pixelsCount=side*side*scale*scale;uint32_t *pixels=NULL;
    if(gpu)CHECK(!mine_ui_gpu_begin(gpu,0xffffffff));
    else {pixels=malloc(pixelsCount*4);CHECK(pixels);for(NSUInteger i=0;i<pixelsCount;i++)pixels[i]=0xffffffff;}
    NSGraphicsContext *ctx=gpu?[NSGraphicsContext mineContextWithGPU:gpu width:side*scale height:side*scale backingScale:scale]:[NSGraphicsContext mineContextWithPixels:pixels width:side*scale height:side*scale backingScale:scale];
    NSView *view=[[[flipped?DisclosureFlippedView.class:NSView.class alloc] initWithFrame:NSMakeRect(0,0,side,side)] autorelease];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:ctx];
    [ctx mineSetView:view];[cell drawWithFrame:NSMakeRect(9.5,9.5,13,13) inView:standalone?nil:view];
    CHECK(!ctx.mineGPUFailure);
    if(gpu){pixels=malloc(pixelsCount*4);CHECK(pixels);CHECK(!mine_ui_gpu_readback(gpu,pixels,pixelsCount));}
    NSData *result=[NSData dataWithBytes:pixels length:pixelsCount*4];if(gpu)free(pixels);
    [NSGraphicsContext restoreGraphicsState];++cases;return result;
}
static NSData *render(NSButtonCell *cell,NSUInteger scale,BOOL flipped,uint64_t gpu){return renderWithView(cell,scale,flipped,gpu,NO);}
static void direction(NSData *data,NSUInteger scale,BOOL opened,BOOL rtl) {
    const uint32_t *p=data.bytes;unsigned width=side*scale;uint64_t left=0,right=0,top=0,bottom=0;
    for(unsigned y=0;y<width;y++)for(unsigned x=0;x<width;x++){
        uint32_t c=p[y*width+x];unsigned ink=765-((c>>16)&255)-((c>>8)&255)-(c&255);
        if(x<width/2)left+=ink;else right+=ink;if(y<width/2)top+=ink;else bottom+=ink;
    }
    CHECK(left+right>100*scale*scale);
    if(opened){CHECK(top>bottom*3/2);CHECK(left>right*3/4 && right>left*3/4);}
    else if(rtl)CHECK(right>left*3/2);else CHECK(left>right*3/2);
}
static void allWhite(NSData *data){const uint32_t *p=data.bytes;for(NSUInteger i=0;i<data.length/4;i++)CHECK(p[i]==0xffffffff);}
static void pixels(BOOL useGPU) {
    const uint32_t transparent=0,red[4]={0xffff0000,0xffff0000,0xffff0000,0xffff0000},blue[4]={0xff0000ff,0xff0000ff,0xff0000ff,0xff0000ff};
    NSImage *placeholder=[NSImage mineImageWithPremultipliedPixels:&transparent width:1 height:1];
    NSImage *normal=[NSImage mineImageWithPremultipliedPixels:red width:2 height:2],*alternate=[NSImage mineImageWithPremultipliedPixels:blue width:2 height:2];
    for(NSUInteger scale=1;scale<=2;scale++) {
        uint64_t gpu=useGPU?mine_ui_gpu_create(side*scale,side*scale,4):0;
        if(useGPU&&!gpu){fputs("SKIP: offscreen EGL UI renderer unavailable\n",stderr);exit(77);}
        for(NSUInteger rtl=0;rtl<2;rtl++)for(NSUInteger state=0;state<2;state++)for(NSUInteger enabled=0;enabled<2;enabled++){@autoreleasepool{
            NSButtonCell *cell=[[[NSButtonCell alloc] initTextCell:@""] autorelease];cell.buttonType=NSButtonTypeToggle;cell.bezelStyle=NSDisclosureBezelStyle;cell.bordered=YES;cell.imagePosition=NSImageOnly;cell.state=state;cell.enabled=enabled;cell.userInterfaceLayoutDirection=rtl;
            NSData *unflipped=nil;
            for(NSUInteger flip=0;flip<2;flip++) {
                cell.image=nil;NSData *bare=render(cell,scale,flip,gpu);direction(bare,scale,state,rtl);
                cell.image=placeholder;NSData *withPlaceholder=render(cell,scale,flip,gpu);
                CHECK(cell.image==placeholder && [bare isEqual:withPlaceholder]);direction(withPlaceholder,scale,state,rtl);
                CHECK([withPlaceholder isEqual:renderWithView(cell,scale,flip,gpu,YES)]);
                if(!flip)unflipped=withPlaceholder;else CHECK([unflipped isEqual:withPlaceholder]);
                cell.image=normal;cell.alternateImage=alternate;NSData *withImage=render(cell,scale,flip,gpu);
                const uint32_t *p=withImage.bytes;uint32_t center=p[(16*scale-1)*(side*scale)+(16*scale-1)];
                CHECK(state ? ((center&255)>((center>>16)&255)) : (((center>>16)&255)>(center&255)));
                CHECK(cell.image==normal && cell.alternateImage==alternate);
                cell.image=placeholder;cell.alternateImage=nil;cell.bordered=NO;allWhite(render(cell,scale,flip,gpu));
                cell.bordered=YES;cell.transparent=YES;allWhite(render(cell,scale,flip,gpu));cell.transparent=NO;
            }
        }}
        if(gpu)CHECK(!mine_ui_gpu_destroy(gpu));
    }
}
static void actions(void) {
    for(NSButtonType type=NSButtonTypePushOnPushOff;type<=NSButtonTypeToggle;type++) {
        DisclosureReceiver *receiver=[[[DisclosureReceiver alloc] init] autorelease];NSButton *button=[NSButton buttonWithTitle:@"" target:receiver action:@selector(clicked:)];
        button.buttonType=type;button.bezelStyle=NSDisclosureBezelStyle;
        [button performClick:nil];CHECK(button.state==NSControlStateValueOn && receiver.actions==1);
        [button performClick:nil];CHECK(button.state==NSControlStateValueOff && receiver.actions==2);
        button.enabled=NO;[button performClick:nil];CHECK(button.state==NSControlStateValueOff && receiver.actions==2);
    }
}
int main(int argc,char **argv){@try{@autoreleasepool{[NSApplication sharedApplication];pixels(argc>1&&!strcmp(argv[1],"gpu"));actions();}}
@catch(NSException *error){fprintf(stderr,"disclosure:%s %s\n",error.name.UTF8String,error.reason.UTF8String);return 1;}
printf("disclosure:%lu pixel renders off-on LTR-RTL flipped 1x2x placeholder real alternate images disabled borderless transparent toggle actions\n",(unsigned long)cases);return 0;}
