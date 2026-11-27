/* SPDX-License-Identifier: MIT -- rich text hard breaks share LF line layout. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
@interface NSGraphicsContext (HardBreakProbe)
+ (instancetype)mineContextWithPixels:(uint32_t*)p width:(NSUInteger)w height:(NSUInteger)h backingScale:(CGFloat)scale;
- (void)mineSetView:(NSView*)view;
@end
@interface NSTextView (HardBreakProbe)
- (NSUInteger)mineIndexAtPoint:(NSPoint)point;
@end
static unsigned checks;
#define CHECK(x)do{checks++;if(!(x)){fprintf(stderr,"hard-break:%d %s\n",__LINE__,#x);abort();}}while(0)
@interface FlippedBreakView:NSView @end
@implementation FlippedBreakView
- (BOOL)isFlipped{return YES;}
@end
static NSAttributedString *text(BOOL soft){return [[[NSAttributedString alloc]initWithString:soft?@"A\u2028BB\u2029CCC":@"A\nBB\nCCC" attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:16],NSForegroundColorAttributeName:NSColor.blueColor}]autorelease];}
static NSData *render(NSUInteger mode,BOOL soft,NSUInteger scale,BOOL flip){
 NSUInteger width=160*scale,height=120*scale;uint32_t *pixels=calloc(width*height,4);CHECK(pixels);NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:pixels width:width height:height backingScale:scale];NSView *view=[[[(flip?FlippedBreakView.class:NSView.class)alloc]initWithFrame:NSMakeRect(0,0,160,120)]autorelease];
 [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:context];[context mineSetView:view];
 if(mode==0)[text(soft) drawAtPoint:NSMakePoint(10,flip?10:65)];
 else if(mode==1){NSTextFieldCell *cell=[[[NSTextFieldCell alloc]initTextCell:@""]autorelease];cell.bezeled=NO;cell.bordered=NO;cell.drawsBackground=NO;cell.usesSingleLineMode=NO;cell.wraps=NO;cell.lineBreakMode=NSLineBreakByClipping;cell.attributedStringValue=text(soft);[cell drawWithFrame:NSMakeRect(10,10,140,100)inView:view];}
 else{NSTextView *editor=[[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,160,120)]autorelease];editor.drawsBackground=NO;editor.textContainerInset=NSZeroSize;[editor.textStorage setAttributedString:text(soft)];[context mineSetView:editor];[editor drawRect:editor.bounds];}
 [NSGraphicsContext restoreGraphicsState];return[NSData dataWithBytes:pixels length:width*height*4];
}
int main(void){@try{@autoreleasepool{[NSApplication sharedApplication];NSSize a=text(YES).size,b=text(NO).size;CHECK(NSEqualSizes(a,b));NSFont *font=[NSFont systemFontOfSize:16];CHECK(a.height==3*ceil(font.ascender-font.descender+font.leading));for(NSUInteger scale=1;scale<=2;scale++)for(NSUInteger flip=0;flip<2;flip++)for(NSUInteger mode=0;mode<3;mode++){CHECK([render(mode,YES,scale,flip)isEqual:render(mode,NO,scale,flip)]);}
 NSTextView *soft=[[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,160,120)]autorelease],*lf=[[[NSTextView alloc]initWithFrame:NSMakeRect(0,0,160,120)]autorelease];soft.textContainerInset=lf.textContainerInset=NSZeroSize;[soft.textStorage setAttributedString:text(YES)];[lf.textStorage setAttributedString:text(NO)];for(NSUInteger y=0;y<95;y+=7)for(NSUInteger x=0;x<90;x+=11)CHECK([soft mineIndexAtPoint:NSMakePoint(x,y)]==[lf mineIndexAtPoint:NSMakePoint(x,y)]);puts("text-hard-breaks:LF line-separator paragraph-separator sizing 1x2x pixels field view caret indexing");}}@catch(NSException *e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}return 0;}
