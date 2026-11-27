/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <math.h>
#include <stdint.h>
#include <string.h>
@interface NSGraphicsContext (PopupPixels)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)width height:(NSUInteger)height backingScale:(CGFloat)scale;
@end
static uint32_t *render(NSPopUpButtonCell *cell,NSUInteger scale) {
    NSUInteger width=84*scale,height=34*scale,count=width*height;
    uint32_t *buffer=malloc(count*4);CHECK(buffer);for(NSUInteger i=0;i<count;i++)buffer[i]=0xffabcdef;
    // The private bitmap context takes ownership of its pixel allocation.
    NSGraphicsContext *ctx=[NSGraphicsContext mineContextWithPixels:buffer width:width height:height backingScale:scale];
    [NSGraphicsContext saveGraphicsState];[NSGraphicsContext setCurrentContext:ctx];
    [cell drawWithFrame:NSMakeRect(4,4,76,26) inView:nil];[NSGraphicsContext restoreGraphicsState];
    uint32_t *copy=malloc(count*4);CHECK(copy);memcpy(copy,buffer,count*4);return copy;
}
static void pixels(void) {
    NSPopUpButtonCell *cell=[[NSPopUpButtonCell alloc]initTextCell:@"Camera: a long input device name" pullsDown:NO];
    cell.font=[NSFont systemFontOfSize:13];
    for(NSUInteger scale=1;scale<=2;scale++) {
        NSUInteger width=84*scale,height=34*scale,count=width*height;
        uint32_t *title=render(cell,scale);[cell removeAllItems];uint32_t *empty=render(cell,scale);
        NSUInteger ink=0;
        for(NSUInteger y=0;y<height;y++)for(NSUInteger x=0;x<width;x++) {
            NSUInteger i=(height-1-y)*width+x;
            if(x<6*scale || x>=77*scale || y<7*scale || y>=30*scale)CHECK(title[i]==0xffabcdef);
            if(x>=60*scale)CHECK(title[i]==empty[i]);
            if(title[i]!=empty[i])ink++;
        }
        CHECK(ink>30*scale*scale);
        [cell addItemWithTitle:@"Camera: a long input device name"];free(title);free(empty);
    }
}
static void independentCaption(void) {
    NSPopUpButtonCell *cell=[[NSPopUpButtonCell alloc]initTextCell:@"A" pullsDown:NO];
    [cell addItemWithTitle:@"B"];
    cell.usesItemFromMenu=NO;
    CHECK(cell.menuItem && cell.menuItem!=cell.selectedItem && [cell.title isEqual:@"A"]);
    NSMenuItem *caption=[[NSMenuItem alloc]initWithTitle:@"Custom caption" action:NULL keyEquivalent:@""];
    cell.menuItem=caption;
    [cell selectItemAtIndex:1];
    CHECK(cell.selectedItem==[cell itemAtIndex:1] && [cell.title isEqual:@"Custom caption"]);
    cell.title=@"Updated caption";
    [cell synchronizeTitleAndSelectedItem];
    CHECK([caption.title isEqual:@"Updated caption"] && [cell.title isEqual:@"Updated caption"]);
    CHECK([[cell itemTitleAtIndex:0] isEqual:@"A"] && [[cell itemTitleAtIndex:1] isEqual:@"B"]);
    caption.title=@"Direct caption mutation";
    CHECK([cell.title isEqual:caption.title]);
    NSPopUpButtonCell *copy=[cell copy];
    CHECK(copy.menuItem!=caption && [copy.title isEqual:caption.title] && copy.indexOfSelectedItem==1);
    copy.title=@"Copy caption";
    CHECK([cell.title isEqual:@"Direct caption mutation"] && [copy.menuItem.title isEqual:@"Copy caption"]);
    // The bitmap renderer reads the same live item title as the public getter.
    uint32_t *before=render(cell,2);
    caption.title=@"Different display";
    uint32_t *after=render(cell,2);
    CHECK(memcmp(before,after,84*34*4*4));free(before);free(after);
    cell.usesItemFromMenu=YES;
    CHECK([cell.title isEqual:@"B"]);
    cell.usesItemFromMenu=NO;
    CHECK(cell.menuItem!=cell.selectedItem && [cell.title isEqual:@"B"]);
    [cell removeAllItems];[cell addItemWithTitle:@"Replacement choice"];
    CHECK([cell.title isEqual:@"B"] && [cell.titleOfSelectedItem isEqual:@"Replacement choice"]);
}
@interface Receiver : NSObject
@property NSInteger count, lastTag, defaults;
- (void)accept:(id)sender;
@end
@implementation Receiver
- (void)pick:(NSPopUpButton *)sender {
    self.count++;
    self.lastTag = sender.selectedTag;
}
- (void)accept:(id)sender { self.defaults++; }
@end
static NSEvent *key(NSWindow *w, unsigned code) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown
                            location:NSZeroPoint
                       modifierFlags:0
                           timestamp:1
                        windowNumber:w.windowNumber
                             context:nil
                          characters:@""
         charactersIgnoringModifiers:@""
                           isARepeat:NO
                             keyCode:code];
}
int main(void) {
    @try {
        @autoreleasepool {
            [NSApplication sharedApplication];
            pixels();
            independentCaption();
            NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 240, 180)
                                                      styleMask:NSWindowStyleMaskTitled
                                                        backing:NSBackingStoreBuffered
                                                          defer:YES];
            w.releasedWhenClosed = NO;
            Receiver *receiver = [Receiver new];
            // The default action is deliberately visited before the popup.
            // Tracking Return must win even in modal key-equivalent dispatch.
            NSButton *defaultButton=[[NSButton alloc] initWithFrame:NSMakeRect(140,12,80,24)];
            defaultButton.title=@"OK";defaultButton.keyEquivalent=@"\r";defaultButton.keyEquivalentModifierMask=0;
            defaultButton.target=receiver;defaultButton.action=@selector(accept:);[w.contentView addSubview:defaultButton];
            NSPopUpButton *p = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(12, 90, 120, 24)
                                                          pullsDown:NO];
            [w.contentView addSubview:p];
            [p addItemsWithTitles:@[ @"Tea", @"Coffee", @"Water" ]];
            static const NSEdgeInsets insets[]={{0,2,3,3},{1,3,3,3},{0,1,1,2},{5,4,5,4}};
            static const CGFloat heights[]={22,18,15,30},raw[]={25,22,16,40},first[]={15,13,11,19},last[]={7,5,4,11};
            for(NSUInteger size=0;size<4;size++) {
                p.controlSize=size;NSEdgeInsets got=p.alignmentRectInsets;
                CHECK(got.top==insets[size].top && got.left==insets[size].left && got.bottom==insets[size].bottom && got.right==insets[size].right);
                CHECK(p.intrinsicContentSize.height==heights[size] && p.cell.cellSize.height==raw[size]);
                CHECK(p.firstBaselineOffsetFromTop==first[size] && p.lastBaselineOffsetFromBottom==last[size]);
            }
            p.controlSize=NSControlSizeRegular;
            w.contentView.needsLayout=NO;[p addItemWithTitle:@"A newly discovered input device"];
            CHECK(w.contentView.needsLayout);[p removeItemAtIndex:3];
            CHECK([p.titleOfSelectedItem isEqual:@"Tea"] && p.numberOfItems == 3 &&
                  p.selectedItem == [p itemAtIndex:0]);
            [p itemAtIndex:1].enabled = NO;
            [p itemAtIndex:2].tag = 42;
            p.target = receiver;
            p.action = @selector(pick:);
            [p performClick:nil];
            CHECK(w.firstResponder != w && w.contentView.subviews.count == 3);
            [w sendEvent:key(w, 125)];
            NSEvent *enter=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:1
                windowNumber:w.windowNumber context:nil characters:@"\r" charactersIgnoringModifiers:@"\r" isARepeat:NO keyCode:36];
            CHECK([w performKeyEquivalent:enter]);
            CHECK(receiver.count == 1 && receiver.lastTag == 42 && [p.title isEqual:@"Water"] &&
                  w.contentView.subviews.count == 2 && w.firstResponder == w && !receiver.defaults);
            [p performClick:nil];
            [w sendEvent:key(w, 53)];
            CHECK(receiver.count == 1 && w.contentView.subviews.count == 2);
            [w makeKeyWindow];[p performClick:nil];[w orderOut:nil];
            CHECK(w.contentView.subviews.count==2 && w.firstResponder==w);
            p.pullsDown = YES;
            CHECK([p.title isEqual:@"Tea"] && [p.titleOfSelectedItem isEqual:@"Water"]);
            [p removeItemWithTitle:@"Water"];
            CHECK(p.numberOfItems == 2 && p.indexOfSelectedItem == 0);
            [p performClick:nil];
            [w close];
            CHECK(w.contentView.subviews.count == 2);
        }
    } @catch (NSException *e) {
        fprintf(stderr, "%s %s\n", e.name.UTF8String, e.reason.UTF8String);
        return 1;
    }
    puts("appkit-popup:menu model keyboard selection disabled items cancel close");
    return 0;
}
