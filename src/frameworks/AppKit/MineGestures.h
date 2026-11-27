/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSGestureRecognizer.h>

@interface MineGestureSequence : NSObject
- (instancetype)initWithView:(NSView *)view initialEvent:(NSEvent *)event;
// YES delays or consumes the ordinary responder event. A failed recognizer
// flushes its stored events in order through the supplied responder path.
- (BOOL)handleEvent:(NSEvent *)event replay:(void (^)(NSEvent *))replay;
- (void)cancel;
@end
