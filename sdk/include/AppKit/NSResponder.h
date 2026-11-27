/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@class NSEvent;
@class NSMenu;

@interface NSResponder : NSObject <NSCoding>
- (instancetype)initWithCoder:(NSCoder *)coder;
- (void)encodeWithCoder:(NSCoder *)coder;
@property(nonatomic, assign) NSResponder *nextResponder;
@property(retain) NSMenu *menu;
- (BOOL)performKeyEquivalent:(NSEvent *)event;
@property(readonly) BOOL acceptsFirstResponder;
- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
- (BOOL)tryToPerform:(SEL)action with:(id)sender;
- (BOOL)validateProposedFirstResponder:(NSResponder *)responder forEvent:(NSEvent *)event;
- (void)interpretKeyEvents:(NSArray<NSEvent *> *)events;
- (void)doCommandBySelector:(SEL)command;
- (void)mouseDown:(NSEvent *)event;
- (void)rightMouseDown:(NSEvent *)event;
- (void)rightMouseUp:(NSEvent *)event;
- (void)rightMouseDragged:(NSEvent *)event;
- (void)otherMouseDown:(NSEvent *)event;
- (void)otherMouseUp:(NSEvent *)event;
- (void)otherMouseDragged:(NSEvent *)event;
- (void)mouseMoved:(NSEvent *)event;
- (void)mouseEntered:(NSEvent *)event;
- (void)mouseExited:(NSEvent *)event;
- (void)cursorUpdate:(NSEvent *)event;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;
- (void)flagsChanged:(NSEvent *)event;
- (void)mouseUp:(NSEvent *)event;
- (void)mouseDragged:(NSEvent *)event;
- (void)scrollWheel:(NSEvent *)event;
- (void)noResponderFor:(SEL)event;
@end
