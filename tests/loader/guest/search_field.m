/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#include <stdint.h>
@interface NSGraphicsContext (SearchPixelProbe)
+ (instancetype)mineContextWithPixels:(uint32_t *)pixels width:(NSUInteger)w height:(NSUInteger)h;
- (void)mineSetView:(NSView *)view;
@end
@interface SearchListener : NSObject <NSTextFieldDelegate>
@property NSInteger actions, changes;
@property(copy) NSString *last;
@end
@implementation SearchListener
- (void)search:(NSSearchField *)field { ++_actions;self.last=field.stringValue; }
- (void)controlTextDidChange:(NSNotification *)note { ++_changes; }
- (void)dealloc { [_last release];[super dealloc]; }
@end
static NSUInteger menuPopups, categoryActions;
@interface SearchMenuProbe : NSMenu @end
@implementation SearchMenuProbe
- (BOOL)popUpMenuPositioningItem:(NSMenuItem *)item atLocation:(NSPoint)location inView:(NSView *)view {
    CHECK([view isKindOfClass:NSSearchField.class] && self.numberOfItems==1);
    ++menuPopups;[self performActionForItemAtIndex:0];return YES;
}
- (void)category:(id)sender { ++categoryActions; }
@end
static void drain(void) { [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.4]]; }
int main(void) {
    @autoreleasepool {
        uint32_t *pixels=malloc(40*20*sizeof(*pixels));CHECK(pixels);
        for(NSUInteger i=0;i<40*20;++i)pixels[i]=0xff203060;
        NSView *surface=[[[NSView alloc] initWithFrame:NSMakeRect(0,0,40,20)] autorelease];
        NSSearchFieldCell *bezel=[[[NSSearchFieldCell alloc] init] autorelease];
        bezel.drawsBackground=NO;
        [NSGraphicsContext saveGraphicsState];
        NSGraphicsContext *context=[NSGraphicsContext mineContextWithPixels:pixels width:40 height:20];
        [NSGraphicsContext setCurrentContext:context];[context mineSetView:surface];
        [bezel drawWithFrame:surface.bounds inView:surface];
        [NSGraphicsContext restoreGraphicsState];
        CHECK(!bezel.drawsBackground && pixels[10*40+25]==0xffffffff);
        CHECK(pixels[0]==0xff203060); // Rounded corner preserves the background below it.
        NSWindow *window=[[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,200,60) styleMask:0 backing:NSBackingStoreBuffered defer:YES] autorelease];
        window.releasedWhenClosed=NO;
        NSSearchField *field=[[[NSSearchField alloc] initWithFrame:NSMakeRect(5,5,180,26)] autorelease];
        [window.contentView addSubview:field];SearchListener *listener=[[[SearchListener alloc] init] autorelease];
        field.target=listener;field.action=@selector(search:);field.delegate=listener;
        CHECK([field.cell isKindOfClass:NSSearchFieldCell.class] && !field.sendsWholeSearchString && !field.sendsSearchStringImmediately);
        field.sendsSearchStringImmediately=YES;[field selectText:nil];
        NSTextView *editor=(NSTextView *)field.currentEditor;CHECK(editor);
        [editor insertText:@"one"];CHECK(listener.actions==1 && listener.changes==1 && [listener.last isEqual:@"one"]);
        field.sendsWholeSearchString=YES;[editor insertText:@" two"];drain();CHECK(listener.actions==1);
        [editor insertNewline:nil];CHECK(listener.actions==2 && [listener.last isEqual:@"one two"] && !field.currentEditor);
        field.sendsWholeSearchString=NO;field.sendsSearchStringImmediately=NO;
        [field selectText:nil];editor=(NSTextView *)field.currentEditor;
        [editor insertText:@"x"];[editor insertText:@"y"];CHECK(listener.actions==2 && [field.stringValue isEqual:@"xy"]);
        drain();CHECK(listener.actions==3 && [listener.last isEqual:@"xy"]);
        [editor insertText:@"z"];[field cancelOperation:nil];CHECK(listener.actions==4 && !listener.last.length && !editor.string.length);
        drain();CHECK(listener.actions==4);
        NSSearchFieldCell *cell=(NSSearchFieldCell *)field.cell;
        CHECK(NSIsEmptyRect([cell cancelButtonRectForBounds:field.bounds]));
        field.stringValue=@"clear me";editor.string=field.stringValue;
        NSRect cancel=[cell cancelButtonRectForBounds:field.bounds],text=[cell searchTextRectForBounds:field.bounds];
        CHECK(!NSIsEmptyRect(cancel) && NSMaxX(text)<NSMinX(cancel));
        NSPoint point=[field convertPoint:NSMakePoint(NSMidX(cancel),NSMidY(cancel)) toView:nil];
        NSEvent *click=[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0 timestamp:1 windowNumber:window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1];
        [field mouseDown:click];CHECK(listener.actions==5 && !field.stringValue.length && !editor.string.length);
        NSSearchFieldCell *copy=[[cell copy] autorelease];copy.cancelButtonCell=nil;
        copy.stringValue=@"query";CHECK(NSIsEmptyRect([copy cancelButtonRectForBounds:field.bounds]) && cell.cancelButtonCell);
        [copy resetCancelButtonCell];CHECK(copy.cancelButtonCell && copy.searchButtonCell!=cell.searchButtonCell && copy.searchButtonCell.target==copy);
        SearchMenuProbe *menu=[[[SearchMenuProbe alloc]initWithTitle:@"Search scope"]autorelease];
        NSMenuItem *category=[menu addItemWithTitle:@"Titles" action:@selector(category:) keyEquivalent:@""];category.target=menu;
        field.searchMenuTemplate=menu;
        CHECK(field.searchMenuTemplate!=menu && field.searchMenuTemplate==cell.searchMenuTemplate);
        [menu removeAllItems];CHECK(field.searchMenuTemplate.numberOfItems==1);
        NSRect search=[cell searchButtonRectForBounds:field.bounds];
        point=[field convertPoint:NSMakePoint(NSMidX(search),NSMidY(search)) toView:nil];
        click=[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0 timestamp:2 windowNumber:window.windowNumber context:nil eventNumber:2 clickCount:1 pressure:1];
        [field mouseDown:click];CHECK(menuPopups==1 && categoryActions==1 && listener.actions==5);
        NSSearchFieldCell *templateCopy=[[cell copy]autorelease];
        CHECK(templateCopy.searchMenuTemplate!=cell.searchMenuTemplate && templateCopy.searchMenuTemplate.numberOfItems==1);
        field.searchMenuTemplate=nil;CHECK(!cell.searchMenuTemplate);
        NSCell *direction=[[[NSCell alloc] init] autorelease];direction.controlView=field;
        field.userInterfaceLayoutDirection=NSUserInterfaceLayoutDirectionRightToLeft;
        CHECK(direction.userInterfaceLayoutDirection==NSUserInterfaceLayoutDirectionRightToLeft);
        direction.userInterfaceLayoutDirection=NSUserInterfaceLayoutDirectionLeftToRight;
        NSCell *directionCopy=[[direction copy] autorelease];CHECK(directionCopy.userInterfaceLayoutDirection==NSUserInterfaceLayoutDirectionLeftToRight);
        NSMutableArray *types=[NSMutableArray arrayWithObject:@"public.file-url"];
        [field registerForDraggedTypes:types];[types addObject:@"public.text"];
        CHECK(field.registeredDraggedTypes.count==1);[field registerForDraggedTypes:types];
        CHECK(field.registeredDraggedTypes.count==2);[field unregisterDraggedTypes];CHECK(!field.registeredDraggedTypes.count);
        [window close];drain();CHECK(listener.actions==5);
    }
    puts("search-field:shared editor immediate delayed whole-string cancel buttons direction and drag type metadata");return 0;
}
