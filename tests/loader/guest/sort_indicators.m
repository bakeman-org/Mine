/* SPDX-License-Identifier: MIT -- authored named symbol and header pixels. */
#import <AppKit/AppKit.h>
#import "../../../src/frameworks/AppKit/AppKitPrivate.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"sort-indicators:%d %s\n",__LINE__,#x);exit(1);}}while(0)
static uint32_t *paint(NSImage *image,NSUInteger scale){
    uint32_t *pixels=calloc(16*16*scale*scale,4);CHECK(pixels);
    NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];[NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:pixels width:16*scale height:16*scale backingScale:scale]];
    [image drawInRect:NSMakeRect(0,0,16,16) fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1 respectFlipped:NO hints:nil];[NSGraphicsContext setCurrentContext:old];[old release];uint32_t *copy=malloc(16*16*scale*scale*4);CHECK(copy);memcpy(copy,pixels,16*16*scale*scale*4);return copy;
}
static unsigned coverage(uint32_t *pixels,NSUInteger scale,NSUInteger first,NSUInteger last){unsigned result=0;for(NSUInteger y=first*scale;y<last*scale;y++)for(NSUInteger x=0;x<16*scale;x++)result+=pixels[y*16*scale+x]>>24;return result;}
int main(void){@autoreleasepool{
    NSImage *up=[NSImage imageNamed:@"NSAscendingSortIndicator"],*down=[NSImage imageNamed:@"NSDescendingSortIndicator"];
    CHECK(up&&down&&up!=down);CHECK([up isTemplate]&&[down isTemplate]);CHECK(up==[NSImage imageNamed:@"NSAscendingSortIndicator"]);CHECK(down==[NSImage imageNamed:@"NSDescendingSortIndicator"]);CHECK(NSEqualSizes(up.size,NSMakeSize(16,16)));CHECK(NSEqualSizes(down.size,up.size));
    for(NSUInteger scale=1;scale<=2;scale++){
        uint32_t *a=paint(up,scale),*b=paint(down,scale);CHECK(memcmp(a,b,16*16*scale*scale*4)!=0);
        CHECK(coverage(a,scale,4,8)<coverage(a,scale,8,12));CHECK(coverage(b,scale,4,8)>coverage(b,scale,8,12));
        CHECK(coverage(a,scale,0,4)==0&&coverage(a,scale,12,16)==0);CHECK(coverage(b,scale,0,4)==0&&coverage(b,scale,12,16)==0);free(a);free(b);
        NSTableView *table=[[[NSTableView alloc]initWithFrame:NSMakeRect(0,0,80,40)]autorelease];NSTableColumn *col=[[[NSTableColumn alloc]initWithIdentifier:@"Title"]autorelease];col.width=80;[table addTableColumn:col];table.headerView.frame=NSMakeRect(0,0,80,20);[table setHighlightedTableColumn:col];
        uint32_t *p=calloc(80*20*scale*scale,4),*q=calloc(80*20*scale*scale,4);CHECK(p&&q);
        NSGraphicsContext *old=[NSGraphicsContext.currentContext retain];[table setIndicatorImage:up inTableColumn:col];CHECK([table indicatorImageInTableColumn:col]==up);
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:p width:80*scale height:20*scale backingScale:scale]];[table.headerView mineDrawTreeInContext:NSGraphicsContext.currentContext];
        [table setIndicatorImage:down inTableColumn:col];CHECK([table indicatorImageInTableColumn:col]==down);[NSGraphicsContext setCurrentContext:[NSGraphicsContext mineContextWithPixels:q width:80*scale height:20*scale backingScale:scale]];[table.headerView mineDrawTreeInContext:NSGraphicsContext.currentContext];[NSGraphicsContext setCurrentContext:old];[old release];
        CHECK(memcmp(p,q,80*20*scale*scale*4)!=0);BOOL sameLeft=YES;for(NSUInteger y=0;y<20*scale;y++)if(memcmp(p+y*80*scale,q+y*80*scale,60*scale*4))sameLeft=NO;CHECK(sameLeft);/* Contexts own p and q until the autorelease pool drains. */
    }
    printf("sort-indicators:%u checks named owned symbols up down and header switch pixels 1x2x\n",checks);
}return 0;}
