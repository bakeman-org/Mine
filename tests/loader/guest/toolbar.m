/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
@interface ToolbarDelegate : NSObject <NSToolbarDelegate, NSToolbarItemValidation>
@property int calls, creations;
@property BOOL valid;
@property(retain) NSView *custom;
@end
@implementation ToolbarDelegate
- (NSArray *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return @[@"One",NSToolbarFlexibleSpaceItemIdentifier,@"Custom",@"Two"];
}
- (NSArray *)toolbarSelectableItemIdentifiers:(NSToolbar *)toolbar { return @[@"One",@"Two"]; }
- (NSToolbarItem *)toolbar:(NSToolbar *)toolbar itemForItemIdentifier:(NSString *)identifier
  willBeInsertedIntoToolbar:(BOOL)inserted {
    CHECK(inserted); ++_creations;
    NSToolbarItem *item=[[[NSToolbarItem alloc] initWithItemIdentifier:identifier] autorelease];
    item.label=identifier; item.target=self; item.action=@selector(invoke:); item.tag=7;
    if ([identifier isEqual:@"Custom"]) {
        item.view=self.custom; item.minSize=NSMakeSize(60,20); item.maxSize=NSMakeSize(100,32);
    }
    return item;
}
- (BOOL)validateToolbarItem:(NSToolbarItem *)item { return _valid; }
- (void)invoke:(NSToolbarItem *)item { CHECK(item.tag==7); ++_calls; }
- (void)dealloc { [_custom release]; [super dealloc]; }
@end
static void click(NSWindow *window,NSPoint point) {
    for (NSUInteger i=0;i<2;++i)
        [window sendEvent:[NSEvent mouseEventWithType:i ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDown
            location:point modifierFlags:0 timestamp:i+1 windowNumber:window.windowNumber
            context:nil eventNumber:i+1 clickCount:1 pressure:i ? 0 : 1]];
}
int main(void) {
    @autoreleasepool {
        ToolbarDelegate *delegate=[ToolbarDelegate new]; delegate.valid=YES;
        delegate.custom=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,80,24)] autorelease];
        NSToolbar *toolbar=[[NSToolbar alloc] initWithIdentifier:@"Test preferences"];
        toolbar.delegate=delegate;
        NSWindow *window=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,400,180)
            styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
        window.releasedWhenClosed=NO; window.toolbar=toolbar;
        CHECK(delegate.creations==3 && toolbar.items.count==4 && toolbar.visibleItems.count==4);
        CHECK(toolbar.items[0].toolbar==toolbar && delegate.custom.window==window);
        CHECK(NSEqualSizes(window.contentLayoutRect.size,NSMakeSize(400,180)));
        CGFloat height=NSHeight(window.frame)-NSHeight(window.contentLayoutRect)-28;
        CHECK(height>32 && delegate.custom.frame.size.width>=60);
        [window display];
        click(window,NSMakePoint(24,180+height/2));
        CHECK(delegate.calls==1 && [toolbar.selectedItemIdentifier isEqual:@"One"]);
        delegate.valid=NO; [toolbar validateVisibleItems]; CHECK(!toolbar.items[0].enabled);
        click(window,NSMakePoint(24,180+height/2)); CHECK(delegate.calls==1);
        delegate.valid=YES; toolbar.selectedItemIdentifier=@"Two";
        CHECK([toolbar.selectedItemIdentifier isEqual:@"Two"]);
        toolbar.displayMode=NSToolbarDisplayModeLabelOnly;
        CHECK(NSEqualSizes(window.contentLayoutRect.size,NSMakeSize(400,180)) && NSHeight(window.frame)<180+height+28);
        [window toggleToolbarShown:nil]; CHECK(!toolbar.visible && !toolbar.visibleItems.count);
        CHECK(NSEqualSizes(window.frame.size,NSMakeSize(400,208)));
        [window toggleToolbarShown:nil]; CHECK(toolbar.visible);
        [window setContentSize:NSMakeSize(500,200)];
        CHECK(NSEqualSizes(window.contentView.frame.size,NSMakeSize(500,200)));
        NSToolbarItem *removed=[toolbar.items[0] retain]; [toolbar removeItemAtIndex:0];
        CHECK(!removed.toolbar && toolbar.items.count==3); [removed release];
        [toolbar insertItemWithItemIdentifier:@"One" atIndex:0]; CHECK(toolbar.items.count==4);
        NSWindow *other=[[NSWindow alloc] init]; other.releasedWhenClosed=NO;
        other.toolbar=toolbar; CHECK(!window.toolbar && delegate.custom.window==other);
        CHECK(NSEqualSizes(window.frame.size,NSMakeSize(500,228)));
        other.toolbar=nil; CHECK(!delegate.custom.window);
        CHECK(NSEqualSizes(other.frame.size,NSMakeSize(500,428)));
        [window release]; [other release]; [toolbar release]; [delegate release];

        NSStepper *stepper=[[NSStepper alloc] initWithFrame:NSMakeRect(0,0,19,27)];
        stepper.minValue=2; stepper.maxValue=4; stepper.increment=.5; stepper.doubleValue=4;
        [stepper performClick:nil]; CHECK(stepper.doubleValue==2);
        stepper.valueWraps=NO; stepper.doubleValue=4; [stepper performClick:nil]; CHECK(stepper.doubleValue==4);
        NSStepperCell *copy=[stepper.cell copy];
        CHECK(copy.minValue==2 && copy.maxValue==4 && copy.increment==.5 && !copy.valueWraps && copy.doubleValue==4);
        stepper.doubleValue=3; stepper.enabled=NO; [stepper performClick:nil]; CHECK(stepper.doubleValue==3);
        [copy release]; [stepper release];
    }
    puts("toolbar:delegate items window layout selection validation actions and stepper bounds");
    return 0;
}
