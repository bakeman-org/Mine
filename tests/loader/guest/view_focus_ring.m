/* SPDX-License-Identifier: MIT -- authored focus policy storage regression. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static int checks;
#define CHECK(v) do{checks++;if(!(v)){fprintf(stderr,"focus-ring check%d line%d: %s\n",checks,__LINE__,#v);exit(1);}}while(0)
@interface FocusPaintView:NSView { @public int paints; }
@end
@implementation FocusPaintView
- (BOOL)acceptsFirstResponder{return YES;}
- (void)drawRect:(NSRect)rect{paints++;[[NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1] setFill];NSRectFill(NSInsetRect(self.bounds,3,3));}
@end
int main(void){@autoreleasepool{
 NSView *a=[[[NSView alloc] initWithFrame:NSMakeRect(3,4,20,18)] autorelease],*b=[[[NSView alloc] initWithFrame:NSMakeRect(6,7,20,18)] autorelease];
 CHECK(a.focusRingType==NSFocusRingTypeDefault&&b.focusRingType==NSFocusRingTypeDefault);
 for(Class c in @[NSView.class,NSControl.class,NSButton.class,NSTextField.class,NSTableView.class,NSOutlineView.class])CHECK([c defaultFocusRingType]==NSFocusRingTypeExterior);
 NSRect frame=a.frame,bounds=a.bounds;
 for(NSInteger type=0;type<=2;type++){a.focusRingType=type;CHECK(a.focusRingType==type);CHECK(NSEqualRects(a.frame,frame)&&NSEqualRects(a.bounds,bounds));}
 a.focusRingType=NSFocusRingTypeNone;b.focusRingType=NSFocusRingTypeExterior;CHECK(a.focusRingType==NSFocusRingTypeNone&&b.focusRingType==NSFocusRingTypeExterior);
 NSTableView *table=[[[NSTableView alloc] initWithFrame:NSMakeRect(0,0,100,70)] autorelease];NSOutlineView *outline=[[[NSOutlineView alloc] initWithFrame:NSMakeRect(0,0,100,70)] autorelease];table.focusRingType=NSFocusRingTypeNone;outline.focusRingType=NSFocusRingTypeNone;CHECK(table.focusRingType==NSFocusRingTypeNone&&outline.focusRingType==NSFocusRingTypeNone);
 for(int scale=1;scale<=2;scale++){@autoreleasepool{NSUInteger size=24*scale;uint32_t *pixels=calloc(size*size,4);CHECK(pixels);NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:pixels width:size height:size backingScale:scale];[NSGraphicsContext setCurrentContext:ctx];[[NSColor colorWithSRGBRed:0 green:1 blue:0 alpha:1] setFill];NSRectFill(NSMakeRect(0,0,24,24));FocusPaintView *v=[[[FocusPaintView alloc] initWithFrame:NSMakeRect(0,0,24,24)] autorelease];v.focusRingType=NSFocusRingTypeNone;[v mineDrawTreeInContext:ctx];CHECK(v->paints==1);for(NSUInteger y=0;y<size;y++)for(NSUInteger x=0;x<size;x++){uint32_t expected=x>=3*scale&&x<21*scale&&y>=3*scale&&y<21*scale?0xffff0000:0xff00ff00;CHECK(pixels[y*size+x]==expected);}[NSGraphicsContext setCurrentContext:nil];}}
 printf("view-focus-ring: %d checks; state, table/outline inheritance, geometry and None pixels 1x/2x passed; Exterior renderer outside scope\n",checks);
}return 0;}
