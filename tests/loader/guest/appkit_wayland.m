/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface PaintedRoot : NSView
@end
@implementation PaintedRoot
- (void)drawRect:(NSRect)r {
    [NSColor.redColor setFill];
    NSRectFill(self.bounds);
    NSMutableAttributedString *label = [[NSMutableAttributedString alloc]
        initWithString:@"AB"
            attributes:@{NSFontAttributeName : [NSFont systemFontOfSize:18]}];
    [label addAttribute:NSForegroundColorAttributeName
                  value:NSColor.greenColor
                  range:NSMakeRange(0, 1)];
    [label drawAtPoint:NSMakePoint(40, 36)];
    NSBezierPath *arch = [NSBezierPath bezierPath];
    [arch moveToPoint:NSMakePoint(42, 4)];
    [arch curveToPoint:NSMakePoint(58, 4)
         controlPoint1:NSMakePoint(42, 20)
         controlPoint2:NSMakePoint(58, 20)];
    [arch closePath];
    [[NSColor colorWithSRGBRed:1 green:0 blue:1 alpha:1] setFill];
    [arch fill];
    [NSGraphicsContext saveGraphicsState];
    NSBezierPath *ring = [NSBezierPath bezierPathWithRect:NSMakeRect(60, 0, 32, 20)];
    [ring appendBezierPathWithRect:NSMakeRect(68, 5, 12, 10)];
    ring.windingRule = NSEvenOddWindingRule;
    [ring addClip];
    [NSColor.greenColor setFill];
    NSRectFill(self.bounds);
    [NSGraphicsContext restoreGraphicsState];
    [NSGraphicsContext saveGraphicsState];
    NSAffineTransform *transform = [NSAffineTransform transform];
    [transform translateXBy:24 yBy:46];
    [transform rotateByDegrees:90];
    [transform concat];
    [NSColor.blueColor setFill];
    NSRectFill(NSMakeRect(0, 0, 9, 5));
    [NSGraphicsContext restoreGraphicsState];
    NSBezierPath *dashes = [NSBezierPath bezierPath];
    [dashes moveToPoint:NSMakePoint(5, 60)];
    [dashes lineToPoint:NSMakePoint(36, 60)];
    dashes.lineWidth = 3;
    CGFloat pattern[] = {4, 4};
    [dashes setLineDash:pattern count:2 phase:0];
    [NSColor.whiteColor setStroke];
    [dashes stroke];
}
@end
@interface VisibleController : NSViewController
@property NSUInteger appear, disappear;
@end
@implementation VisibleController
- (void)viewWillAppear {
    self.appear++;
}
- (void)viewDidAppear {
    CHECK(self.appear == 1);
    self.appear++;
}
- (void)viewWillDisappear {
    self.disappear++;
}
- (void)viewDidDisappear {
    CHECK(self.disappear == 1);
    self.disappear++;
}
@end
@interface PaintedChild : NSView
@property int received;
@property int scrollEvents;
@end
@implementation PaintedChild
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
- (void)drawRect:(NSRect)r {
    [NSColor.blueColor setFill];
    NSRectFill(self.bounds);
}
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)mouseDown:(NSEvent *)e {
    CHECK(e.window == self.window && NSApp.currentEvent == e && e.buttonNumber == 0 &&
          e.clickCount == 1);
    NSPoint local = [self convertPoint:e.locationInWindow fromView:nil];
    CHECK(NSEqualPoints(local, NSMakePoint(5, 5)));
    CHECK(NSCursor.currentCursor == NSCursor.pointingHandCursor);
    [NSCursor setHiddenUntilMouseMoves:YES];
    self.received |= 1;
}
- (BOOL)mouseDownCanMoveWindow { return NO; }
- (void)scrollWheel:(NSEvent *)event {
    CHECK(event.subtype == 0);
    if (!_scrollEvents)
        CHECK(event.scrollingDeltaY == -3 && event.isDirectionInvertedFromDevice && event.hasPreciseScrollingDeltas);
    else
        CHECK(event.scrollingDeltaX == -2 && !event.isDirectionInvertedFromDevice && !event.hasPreciseScrollingDeltas);
    ++_scrollEvents;
}
- (void)mouseDragged:(NSEvent *)e {
    CHECK(e.locationInWindow.x > NSMaxX(self.frame));
    CHECK(NSCursor.currentCursor == NSCursor.arrowCursor);
    self.received |= 2;
}
- (void)mouseUp:(NSEvent *)e {
    self.received |= 4;
}
- (void)keyDown:(NSEvent *)e {
    CHECK(NSApp.currentSystemPresentationOptions==NSApplicationPresentationFullScreen);
    CHECK(self.window.firstResponder == self && e.keyCode == 0 && [e.characters isEqual:@"a"]);
    CHECK(NSEqualPoints(self.window.mouseLocationOutsideOfEventStream,
                        NSMakePoint(50, NSHeight(self.window.frame) - 7)));
    self.received |= 8;
    CHECK(_scrollEvents == 2);
    CHECK(self.received == 15);
    CHECK(self.window.styleMask & NSWindowStyleMaskFullScreen);
    [self.window toggleFullScreen:nil];
    self.window.title = @"input received";
}
@end
@interface ColorCell : NSCell
@end
@implementation ColorCell
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    [[NSColor colorWithSRGBRed:self.integerValue == 0 green:1 blue:self.integerValue == 1
                         alpha:1] setFill];
    NSRectFill(frame);
}
@end
@interface WinDelegate : NSObject <NSWindowDelegate, NSTableViewDataSource>
@property BOOL resized, closed;
@property NSUInteger fullscreenExits;
@end
@implementation WinDelegate
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return 2;
}
- (id)tableView:(NSTableView *)table
    objectValueForTableColumn:(NSTableColumn *)column
                          row:(NSInteger)row {
    return @(row);
}
- (void)windowDidResize:(NSNotification *)note {
    NSWindow *w = note.object;
    if (NSEqualSizes(w.contentLayoutRect.size, NSMakeSize(96, 72)))
        self.resized = YES;
}
- (void)windowWillClose:(NSNotification *)note {
    CHECK(!([(NSWindow *)note.object styleMask] & NSWindowStyleMaskFullScreen) && _fullscreenExits==1);
    self.closed = YES;
    [NSApp stop:nil];
}
- (void)windowDidExitFullScreen:(NSNotification *)note { ++_fullscreenExits; }
@end
int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        NSWindow *window = [[NSWindow alloc]
            initWithContentRect:NSMakeRect(0, 0, 64, 48)
                      // The fixture's pixel and input oracle covers an undecorated client.
                      // window_chrome separately covers titled frame/content geometry.
                      styleMask:NSWindowStyleMaskResizable
                        backing:NSBackingStoreBuffered
                          defer:YES];
        WinDelegate *delegate = [WinDelegate new];
        window.delegate = delegate;
        window.releasedWhenClosed = NO;
        window.movableByWindowBackground=YES;
        window.contentMinSize=NSMakeSize(32,24);
        window.title = @"Mine Wayland probe";
        PaintedRoot *root = [[PaintedRoot alloc] initWithFrame:window.contentLayoutRect];
        VisibleController *controller = [VisibleController new];
        controller.view = root;
        window.contentViewController = controller;
        CHECK(root.nextResponder == controller && controller.nextResponder == window);
        PaintedChild *child = [[PaintedChild alloc] initWithFrame:NSMakeRect(10, 10, 20, 16)];
        [root addSubview:child];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(78, 48, 15, 20)];
        NSTableView *table = [[NSTableView alloc] initWithFrame:NSZeroRect];
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"color"];
        column.width = 15;
        column.dataCell = [ColorCell new];
        [table addTableColumn:column];
        table.headerView = nil;
        table.dataSource = delegate;
        scroll.documentView = table;
        [root addSubview:scroll];
        [scroll.contentView scrollToPoint:NSMakePoint(0, 16)];
        NSTimer *timeout =
            [NSTimer scheduledTimerWithTimeInterval:4
                                            repeats:NO
                                              block:^(NSTimer *t) {
                                                fprintf(stderr, "Wayland input timeout, mask %d\n",
                                                        child.received);
                                                abort();
                                              }];
        NSWindowController *presenter = [[NSWindowController alloc] initWithWindow:window];
        [presenter showWindow:nil];
        window.contentMinSize=NSMakeSize(40,30);
        CHECK(window.visible);
        [app run];
        [timeout invalidate];
        CHECK(delegate.resized && delegate.closed && !window.visible && child.received == 15);
        CHECK(NSApp.currentSystemPresentationOptions==NSApplicationPresentationDefault);
        CHECK(controller.appear == 2 && controller.disappear == 2 && presenter.window == window);
    }
    puts("appkit-wayland:xdg-configure shm-pixels resize hit drag keyboard close");
    return 0;
}
