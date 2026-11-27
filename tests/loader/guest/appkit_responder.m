/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x)                                                                                   \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "responder:%d: %s\n", __LINE__, #x);                                   \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static int calls, misses, delegations;
static id received;
static SEL unhandled;
@interface ProbeTarget : NSResponder
- (void)take:(id)sender;
@end
@implementation ProbeTarget
- (void)take:(id)sender {
    ++calls;
    received = sender;
}
- (void)mouseDown:(NSEvent *)event {
    ++calls;
    received = event;
}
- (void)noResponderFor:(SEL)event {
    ++misses;
    unhandled = event;
}
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    return responder != self && !event;
}
@end
@interface ProbeLink : NSResponder
@property(nonatomic, weak) NSResponder *route;
@end
@implementation ProbeLink
- (NSResponder *)nextResponder {
    return self.route;
}
- (BOOL)tryToPerform:(SEL)action with:(id)sender {
    ++delegations;
    return [super tryToPerform:action with:sender];
}
@end
@interface ProbeKeyView : NSView
@property NSUInteger equivalents, downs;
@property BOOL forwards;
@end
@implementation ProbeKeyView
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    ++_equivalents;
    return (event.modifierFlags & NSEventModifierFlagControl) &&
        [event.charactersIgnoringModifiers isEqual:@"k"];
}
- (void)keyDown:(NSEvent *)event { ++_downs;if(_forwards)[super keyDown:event]; }
@end
@interface ProbeKeyWindow : NSWindow
@end
@implementation ProbeKeyWindow
- (BOOL)isVisible { return YES; }
- (BOOL)isKeyWindow { return YES; }
@end
static void controlEquivalents(void) {
    NSApplication *app = NSApplication.sharedApplication;
    NSWindow *window = [[ProbeKeyWindow alloc] initWithContentRect:NSMakeRect(0,0,120,80)
        styleMask:0 backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed = NO;
    ProbeKeyView *view = [[ProbeKeyView alloc] initWithFrame:NSMakeRect(0,0,120,80)];
    window.contentView = view;
    CHECK([window makeFirstResponder:view]);
    ProbeTarget *target = [ProbeTarget new];
    NSMenu *menu = [NSMenu new];
    NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Control command"
        action:@selector(take:) keyEquivalent:@"q"];
    item.target = target;
    item.keyEquivalentModifierMask = NSEventModifierFlagControl;
    [menu addItem:item];
    app.mainMenu = menu;
    NSArray *characters = @[@"k", @"u", @"q", @"k"];
    for (NSUInteger i=0; i<characters.count; ++i) {
        [app sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
            modifierFlags:i==3 ? 0 : NSEventModifierFlagControl timestamp:1
            windowNumber:window.windowNumber context:nil characters:characters[i]
            charactersIgnoringModifiers:characters[i] isARepeat:NO keyCode:0]];
    }
    CHECK(view.equivalents==2 && view.downs==2 && received==item);
    // A matching menu shortcut wins before a view shortcut is consulted.
    item.keyEquivalent = @"k";
    NSUInteger actions = calls;
    [app sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:NSEventModifierFlagControl timestamp:1 windowNumber:window.windowNumber
        context:nil characters:@"k" charactersIgnoringModifiers:@"k" isARepeat:NO keyCode:40]];
    CHECK(calls==actions+1 && view.equivalents==2 && view.downs==2);
    // With no modifiers the first responder can consume text. Forwarded text
    // reaches the window's key-equivalent fallback only after keyDown:.
    item.keyEquivalentModifierMask = 0;
    view.forwards = YES;
    [app sendEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint
        modifierFlags:0 timestamp:1 windowNumber:window.windowNumber context:nil
        characters:@"k" charactersIgnoringModifiers:@"k" isARepeat:NO keyCode:40]];
    CHECK(calls==actions+2 && view.equivalents==3 && view.downs==3);
    app.mainMenu = nil;
    [window close];
}
static void replacement(id object, SEL action, id sender) {
    CHECK([object isKindOfClass:[ProbeTarget class]] && action == @selector(take:));
    calls += 10;
    received = sender;
}
int main(void) {
    @autoreleasepool {
        NSResponder *head = [NSResponder new];
        ProbeLink *middle = [ProbeLink new];
        ProbeTarget *end = [ProbeTarget new];
        NSThread *sender = NSThread.currentThread;
        CHECK(!head.nextResponder && !head.acceptsFirstResponder && head.becomeFirstResponder &&
              head.resignFirstResponder);
        head.nextResponder = middle;
        middle.route = end;
        CHECK([head tryToPerform:@selector(take:) with:sender] && calls == 1 &&
              received == sender && delegations == 1);
        CHECK(![head tryToPerform:sel_registerName("absentMineAction:") with:nil] &&
              delegations == 2);
        CHECK(![head validateProposedFirstResponder:end forEvent:nil] &&
              [head validateProposedFirstResponder:head forEvent:nil]);
        [head doCommandBySelector:@selector(take:)];
        CHECK(calls == 2 && !received);
        Method method = class_getInstanceMethod([ProbeTarget class], @selector(take:));
        IMP original = method_setImplementation(method, (IMP)replacement);
        CHECK([head tryToPerform:@selector(take:) with:head] && calls == 12 && received == head);
        method_setImplementation(method, original);
        [head mouseDown:nil];
        CHECK(calls == 13 && !received);
        [head mouseUp:nil];
        CHECK(misses == 1 && unhandled == @selector(mouseUp:));
        [head scrollWheel:nil];
        CHECK(misses == 2 && unhandled == @selector(scrollWheel:));
        head.nextResponder = nil;
        CHECK(![head tryToPerform:@selector(take:) with:sender] &&
              [head validateProposedFirstResponder:head forEvent:nil]);
        __weak ProbeTarget *weakTarget;
        @autoreleasepool {
            ProbeTarget *temporary = [ProbeTarget new];
            weakTarget = temporary;
            head.nextResponder = temporary;
            temporary = nil;
        }
        CHECK(!weakTarget); /* assign: the chain does not own its next responder. */
        head.nextResponder = nil;
        received = nil;
        controlEquivalents();
    }
    puts("appkit-responder:nonowning-chain override action-command mouse forwarding swizzle control/menu equivalents ordinary-key fallback");
    return 0;
}
