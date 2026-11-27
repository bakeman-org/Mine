/* SPDX-License-Identifier: MIT -- appearance-aware alternating rows, real view cells and compositing. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#import "../../../src/frameworks/AppKit/MineCanvas.h"
#include <stdio.h>
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"table-alternating:%d %s\n",__LINE__,#x);exit(1);}}while(0)
@interface RowLabel:NSView { @public BOOL dark; }
@end
@implementation RowLabel
- (void)drawRect:(NSRect)r{[@"HH" drawAtPoint:NSMakePoint(4,2) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13],NSForegroundColorAttributeName:dark?NSColor.whiteColor:NSColor.blackColor}];}
@end
@interface Rows:NSObject<NSTableViewDataSource,NSTableViewDelegate>{ @public BOOL dark; }
@end
@implementation Rows
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table{return 3;}
- (NSView *)tableView:(NSTableView *)table viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row{RowLabel *v=[[[RowLabel alloc]initWithFrame:NSZeroRect]autorelease];v->dark=dark;return v;}
@end
@interface Background:NSView{ @public BOOL dark; }
@end
@implementation Background
- (BOOL)isFlipped{return YES;}
- (void)drawRect:(NSRect)r{[[NSColor colorWithCalibratedWhite:dark?32./255:1 alpha:1]setFill];NSRectFill(r);}
@end
static uint32_t pixelAt(const uint32_t *pixels,NSUInteger width,NSUInteger height,CGFloat x,CGFloat y,NSUInteger scale){return pixels[(NSUInteger)(y*scale)*width+(NSUInteger)(x*scale)];}
static void scene(NSUInteger scale,NSInteger mode,BOOL alternating,BOOL selected,BOOL gpu){
 const NSUInteger width=80*scale,height=60*scale;uint32_t *pixels=gpu?NULL:calloc(width*height,4);uint64_t handle=gpu?mine_ui_gpu_create(width,height,1):0;if(gpu&&!handle){puts("SKIP table-alternating GPU unavailable");exit(77);}CHECK(gpu||pixels);if(gpu)CHECK(!mine_ui_gpu_begin(handle,0));
 @autoreleasepool{
 NSGraphicsContext *ctx=gpu?[NSGraphicsContext mineContextWithGPU:handle width:width height:height backingScale:scale]:[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];[NSGraphicsContext setCurrentContext:ctx];
 Background *root=[[[Background alloc]initWithFrame:NSMakeRect(0,0,80,60)]autorelease];root->dark=mode!=0;root.appearance=[NSAppearance appearanceNamed:mode==0?NSAppearanceNameAqua:mode==1?NSAppearanceNameDarkAqua:NSAppearanceNameVibrantDark];
 // Deliberately opposite app appearance proves resolution uses the drawing view.
 NSApp.appearance=[NSAppearance appearanceNamed:mode==0?NSAppearanceNameDarkAqua:NSAppearanceNameAqua];
 NSTableView *table=[[[NSTableView alloc]initWithFrame:root.bounds]autorelease];table.headerView=nil;table.rowHeight=18;table.intercellSpacing=NSMakeSize(0,0);table.backgroundColor=NSColor.clearColor;table.usesAlternatingRowBackgroundColors=alternating;
 NSTableColumn *column=[[[NSTableColumn alloc]initWithIdentifier:@"value"]autorelease];column.width=80;[table addTableColumn:column];Rows *rows=[[[Rows alloc]init]autorelease];rows->dark=mode!=0;table.dataSource=rows;table.delegate=rows;[root addSubview:table];[table reloadData];if(selected)[table selectRowIndexes:[NSIndexSet indexSetWithIndex:1] byExtendingSelection:NO];[root mineDrawTreeInContext:ctx];CHECK(!ctx.mineGPUFailure);
 if(gpu){pixels=malloc(width*height*4);CHECK(pixels);CHECK(!mine_ui_gpu_readback(handle,pixels,width*height));}
 uint32_t base=mode?0xff202020:0xffffffff;uint32_t stripe=mode?0xff292929:0xfff2f2f2;uint32_t selection=0xff3870c2;uint32_t expected=selected?selection:alternating?stripe:base;
 // The entire right-hand band is outside the real literal-white/black glyphs.
 for(NSUInteger y=20*scale;y<34*scale;y++)for(NSUInteger x=55*scale;x<76*scale;x++)CHECK(pixels[y*width+x]==expected);
 CHECK(pixelAt(pixels,width,height,70,8,scale)==base);CHECK(pixelAt(pixels,width,height,70,44,scale)==base);CHECK(pixelAt(pixels,width,height,70,58,scale)==base);
 // Preserve literal colors; a dark stripe must leave real white glyph contrast.
 if(mode&&alternating&&!selected){NSUInteger ink=0;for(NSUInteger y=18*scale;y<36*scale;y++)for(NSUInteger x=2*scale;x<32*scale;x++)if((pixels[y*width+x]&255)>180)ink++;CHECK(ink>10*scale);}
 [ctx mineSetView:table];NSArray *colors=NSColor.alternatingContentBackgroundColors;CHECK(colors.count==2);CHECK(((NSColor *)colors[1]).minePixel==stripe);CHECK(((NSColor *)colors[0]).alphaComponent==1);
 [NSGraphicsContext setCurrentContext:old];[old release];
 }
 // Bitmap contexts own their supplied pixel buffer; GPU readback is separate.
 if(gpu){CHECK(!mine_ui_gpu_destroy(handle));free(pixels);}
}
int main(int argc,char **argv){@try{@autoreleasepool{[NSApplication sharedApplication];BOOL gpu=argc>1&&!strcmp(argv[1],"gpu");for(NSUInteger scale=1;scale<=2;scale++)for(NSInteger i=0;i<3;i++){NSInteger mode=(NSInteger[]){1,0,2}[i];scene(scale,mode,YES,NO,gpu);scene(scale,mode,YES,YES,gpu);scene(scale,mode,NO,NO,gpu);}printf("table-alternating:%u checks light/dark/vibrant literal text contrast 1x2x context selection transparent base %s\n",checks,gpu?"GPU":"CPU");}return 0;}@catch(NSException *e){fprintf(stderr,"table-alternating exception: %s %s\n",e.name.UTF8String,e.reason.UTF8String);return 2;}}
