/* SPDX-License-Identifier: MIT */
#import <AppKit/NSResponder.h>
#import <AppKit/NSMenu.h>
#import <AppKit/NSTextInputContext.h>
#import <objc/message.h>

@implementation NSResponder
@synthesize nextResponder = _nextResponder;
@synthesize menu = _menu;
- (instancetype)initWithCoder:(NSCoder *)coder {
    if(!coder.allowsKeyedCoding)
        [NSException raise:NSInvalidUnarchiveOperationException format:@"NSResponder needs a keyed coder"];
    if((self=[super init])) {
        NSMenu *menu=[coder decodeObjectForKey:@"NSMenu"];
        NSResponder *next=[coder decodeObjectForKey:@"NSNextResponder"];
        if((menu && ![menu isKindOfClass:NSMenu.class]) ||
           (next && ![next isKindOfClass:NSResponder.class]))
            [NSException raise:NSInvalidUnarchiveOperationException format:@"Invalid archived responder menu or next responder"];
        self.menu=menu;
        self.nextResponder=next;
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if(!coder.allowsKeyedCoding)
        [NSException raise:NSInvalidArchiveOperationException format:@"NSResponder needs a keyed coder"];
    [coder encodeObject:_menu forKey:@"NSMenu"];
    // The responder chain does not own its next link. Do not pull an otherwise
    // unrelated responder (and its window graph) into an archive.
    [coder encodeConditionalObject:_nextResponder forKey:@"NSNextResponder"];
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    return NO;
}
- (void)dealloc {
    [_menu release];
    [super dealloc];
}
- (BOOL)acceptsFirstResponder {
    return NO;
}
- (BOOL)becomeFirstResponder {
    return YES;
}
- (BOOL)resignFirstResponder {
    return YES;
}
- (BOOL)tryToPerform:(SEL)action with:(id)sender {
    if (!action)
        return NO;
    if ([self respondsToSelector:action]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self, action, sender);
        return YES;
    }
    /* Ask the next responder through objc4: subclasses may override either
     * nextResponder or tryToPerform:with: without changing their ivars. */
    return [[self nextResponder] tryToPerform:action with:sender];
}
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event {
    NSResponder *next = [self nextResponder];
    return next ? [next validateProposedFirstResponder:responder forEvent:event] : YES;
}
- (void)interpretKeyEvents:(NSArray<NSEvent *> *)events {
    NSTextInputContext *context=self.inputContext;
    if(!context)context=[[[NSTextInputContext alloc]initWithClient:(id)self]autorelease];
    for(NSEvent *event in events)[context handleEvent:event];
}
- (void)doCommandBySelector:(SEL)command {
    if (command && [self respondsToSelector:command]) {
        ((void (*)(id, SEL, id))objc_msgSend)(self, command, nil);
        return;
    }
    NSResponder *next = [self nextResponder];
    if (next)
        [next doCommandBySelector:command];
    else
        [self noResponderFor:command];
}
/* Keep the original selector when forwarding; a subclass may intercept each hop. */
#define FORWARD_EVENT(method)                                                                      \
    -(void)method : (NSEvent *)event {                                                             \
        NSResponder *next = [self nextResponder];                                                  \
        if (next)                                                                                  \
            [next method:event];                                                                   \
        else                                                                                       \
            [self noResponderFor:_cmd];                                                            \
    }
FORWARD_EVENT(mouseDown)
FORWARD_EVENT(mouseUp)
FORWARD_EVENT(mouseDragged)
FORWARD_EVENT(scrollWheel)
FORWARD_EVENT(rightMouseDown)
FORWARD_EVENT(rightMouseUp)
FORWARD_EVENT(rightMouseDragged)
FORWARD_EVENT(otherMouseDown)
FORWARD_EVENT(otherMouseUp)
FORWARD_EVENT(otherMouseDragged)
FORWARD_EVENT(mouseMoved)
FORWARD_EVENT(mouseEntered)
FORWARD_EVENT(mouseExited)
FORWARD_EVENT(cursorUpdate)
FORWARD_EVENT(keyDown)
FORWARD_EVENT(keyUp)
FORWARD_EVENT(flagsChanged)
#undef FORWARD_EVENT
/* An unhandled mouse event has no default action. Key-event system sound is
 * outside this initial mouse/action surface. */
- (void)noResponderFor:(SEL)event {
    (void)event;
}
@end
