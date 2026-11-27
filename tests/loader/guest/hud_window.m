/* SPDX-License-Identifier: MIT -- native-backed HUD defaults and background composition. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
#include <string.h>
static int checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"hud-window:%d %s\n",__LINE__,#x);exit(1);}}while(0)
@interface ClearSampler:NSView { @public uint32_t seen,expected;NSUInteger width,height; }
@end
@implementation ClearSampler
- (void)drawRect:(NSRect)rect{MineCanvas c=NSGraphicsContext.currentContext.mineCanvas;width=c.width;height=c.height;seen=c.pixels[(c.height/2)*c.width+c.width/2];expected=NSColor.windowBackgroundColor.minePixel;}
@end
@interface SingleWindow:NSWindow @end
@implementation SingleWindow
- (CGFloat)backingScaleFactor{return 1;}
@end
@interface DoubleWindow:NSWindow @end
@implementation DoubleWindow
- (CGFloat)backingScaleFactor{return 2;}
@end
@interface GreenScene:NSView @end
@implementation GreenScene
- (void)drawRect:(NSRect)rect{[[NSColor colorWithSRGBRed:0 green:1 blue:0 alpha:1]setFill];NSRectFill(self.bounds);}
@end
static NSData *tablePixels(NSUInteger scale,CGFloat alpha,BOOL gpu){
 NSUInteger n=32*scale;uint32_t *pixels=gpu?NULL:calloc(n*n,4);uint64_t handle=gpu?mine_ui_gpu_create(n,n,1):0;if(gpu&&!handle)return nil;if(gpu)CHECK(!mine_ui_gpu_begin(handle,0));
 NSGraphicsContext *ctx=gpu?[NSGraphicsContext mineContextWithGPU:handle width:n height:n backingScale:scale]:[NSGraphicsContext mineContextWithPixels:pixels width:n height:n backingScale:scale];
 NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];[NSGraphicsContext setCurrentContext:ctx];GreenScene *scene=[[[GreenScene alloc]initWithFrame:NSMakeRect(0,0,32,32)]autorelease];NSTableView *table=[[[NSTableView alloc]initWithFrame:NSMakeRect(6,6,20,20)]autorelease];table.backgroundColor=[NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:alpha];[scene addSubview:table];[scene mineDrawTreeInContext:ctx];CHECK(!ctx.mineGPUFailure);
 if(gpu){pixels=malloc(n*n*4);CHECK(pixels);CHECK(!mine_ui_gpu_readback(handle,pixels,(uint32_t)(n*n)));}
 NSData *copy=[NSData dataWithBytes:pixels length:n*n*4];if(gpu){free(pixels);CHECK(!mine_ui_gpu_destroy(handle));}[NSGraphicsContext setCurrentContext:old];[old release];return copy;
}
static void windowDefaults(BOOL includeDefaults){
 NSApp.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];
 if(includeDefaults)for(NSInteger i=0;i<3;i++){@autoreleasepool{Class c=i?NSPanel.class:NSWindow.class;NSUInteger style=i==2?0x2017:7;NSWindow *w=[[c alloc]initWithContentRect:NSMakeRect(0,0,90,40) styleMask:style backing:NSBackingStoreBuffered defer:YES];w.releasedWhenClosed=NO;
 CHECK(w.styleMask==style&&w.appearance==nil);CHECK([w.effectiveAppearance.name isEqual:i==2?NSAppearanceNameVibrantDark:NSAppearanceNameAqua]);CHECK(w.level==(i==2?3:0)&&w.opaque==(i!=2));if(i==2){CHECK(fabs(w.backgroundColor.redComponent-32./255)<1e-6&&w.backgroundColor.alphaComponent==1);}
 w.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];CHECK([w.effectiveAppearance.name isEqual:NSAppearanceNameAqua]);w.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];CHECK([w.effectiveAppearance.name isEqual:NSAppearanceNameDarkAqua]);w.appearance=nil;CHECK([w.effectiveAppearance.name isEqual:i==2?NSAppearanceNameVibrantDark:NSAppearanceNameAqua]);[w release];}}
 for(NSInteger scale=1;scale<=2;scale++){@autoreleasepool{
  Class c=scale==2?DoubleWindow.class:SingleWindow.class;NSWindow *w=[[c alloc]initWithContentRect:NSMakeRect(0,0,60,40) styleMask:1 backing:NSBackingStoreBuffered defer:YES];w.releasedWhenClosed=NO;ClearSampler *view=[[[ClearSampler alloc]initWithFrame:NSZeroRect]autorelease];w.contentView=view;w.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
  uint32_t *foreignPixels=calloc(4,4);NSGraphicsContext *foreign=[NSGraphicsContext mineContextWithPixels:foreignPixels width:2 height:2];NSView *light=[[[NSView alloc]initWithFrame:NSMakeRect(0,0,2,2)]autorelease];light.appearance=[NSAppearance appearanceNamed:NSAppearanceNameAqua];[foreign mineSetView:light];[NSGraphicsContext setCurrentContext:foreign];[w display];CHECK(view->seen==view->expected);CHECK(view->width==60*scale&&view->height==68*scale);CHECK(NSGraphicsContext.currentContext==foreign);[NSGraphicsContext setCurrentContext:nil];[w release];}}
}
int main(int argc,char **argv){@autoreleasepool{[NSApplication sharedApplication];BOOL gpu=argc>1&&!strcmp(argv[1],"gpu");if(!gpu&&(argc==1||strcmp(argv[1],"paint")))windowDefaults(argc==1);unsigned maximumError=0;
 for(NSUInteger scale=1;scale<=2;scale++)for(int a=0;a<3;a++){@autoreleasepool{CGFloat alpha=a*.5;NSData *data=tablePixels(scale,alpha,gpu);if(!data){puts("SKIP hud-window GPU unavailable");return 77;}const uint32_t *pixels=data.bytes;NSUInteger n=32*scale;
  for(NSUInteger y=0;y<n;y++)for(NSUInteger x=0;x<n;x++){BOOL inside=x>=6*scale&&x<26*scale&&y>=6*scale&&y<26*scale;uint32_t expected=inside?(a==0?0xff00ff00:a==1?0xff807f00:0xffff0000):0xff00ff00;unsigned error=0;for(unsigned shift=0;shift<32;shift+=8){int d=((pixels[y*n+x]>>shift)&255)-((expected>>shift)&255);if(d<0)d=-d;if((unsigned)d>error)error=d;}if(error>maximumError)maximumError=error;CHECK(error<=(gpu?1:0));}
 }}
 printf("hud-window:%d checks native defaults context-specific clear and table source-over %s 1x2x maxerror%u\n",checks,gpu?"GPU":"CPU",maximumError);
}return 0;}
