/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSResponder.h>
@class NSEvent, NSView, NSGestureRecognizer;
@class NSPressureConfiguration;
typedef NSInteger NSGestureRecognizerState;
enum { NSGestureRecognizerStatePossible, NSGestureRecognizerStateBegan, NSGestureRecognizerStateChanged,
    NSGestureRecognizerStateEnded, NSGestureRecognizerStateCancelled, NSGestureRecognizerStateFailed,
    NSGestureRecognizerStateRecognized = NSGestureRecognizerStateEnded };

@protocol NSGestureRecognizerDelegate <NSObject>
@optional
- (BOOL)gestureRecognizer:(NSGestureRecognizer *)recognizer shouldAttemptToRecognizeWithEvent:(NSEvent *)event;
- (BOOL)gestureRecognizerShouldBegin:(NSGestureRecognizer *)recognizer;
- (BOOL)gestureRecognizer:(NSGestureRecognizer *)recognizer
 shouldRecognizeSimultaneouslyWithGestureRecognizer:(NSGestureRecognizer *)other;
- (BOOL)gestureRecognizer:(NSGestureRecognizer *)recognizer shouldRequireFailureOfGestureRecognizer:(NSGestureRecognizer *)other;
- (BOOL)gestureRecognizer:(NSGestureRecognizer *)recognizer shouldBeRequiredToFailByGestureRecognizer:(NSGestureRecognizer *)other;
@end

@interface NSGestureRecognizer : NSObject <NSCoding>
- (instancetype)initWithTarget:(id)target action:(SEL)action;
@property(nonatomic, weak) id target;
@property(nonatomic) SEL action;
@property(nonatomic, weak) id<NSGestureRecognizerDelegate> delegate;
@property(nonatomic, readonly, weak) NSView *view;
@property(nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic) NSGestureRecognizerState state;
@property(nonatomic) BOOL delaysPrimaryMouseButtonEvents, delaysSecondaryMouseButtonEvents, delaysOtherMouseButtonEvents;
@property(nonatomic) BOOL delaysKeyEvents, delaysMagnificationEvents, delaysRotationEvents;
@property(nonatomic, copy) NSString *name;
@property(nonatomic,copy) NSPressureConfiguration *pressureConfiguration;
- (NSPoint)locationInView:(NSView *)view;
- (void)requireGestureRecognizerToFail:(NSGestureRecognizer *)other;
- (void)reset;
- (void)mouseDown:(NSEvent *)event;
- (void)mouseUp:(NSEvent *)event;
- (void)mouseDragged:(NSEvent *)event;
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;
- (void)pressureChangeWithEvent:(NSEvent *)event;
- (void)rightMouseDown:(NSEvent *)event;
- (void)rightMouseUp:(NSEvent *)event;
- (void)rightMouseDragged:(NSEvent *)event;
- (void)otherMouseDown:(NSEvent *)event;
- (void)otherMouseUp:(NSEvent *)event;
- (void)otherMouseDragged:(NSEvent *)event;
@end
@interface NSMagnificationGestureRecognizer : NSGestureRecognizer
@property(nonatomic) CGFloat magnification;
@end
@interface NSClickGestureRecognizer : NSGestureRecognizer@property(nonatomic) NSUInteger buttonMask;
@property(nonatomic) NSInteger numberOfClicksRequired, numberOfTouchesRequired;
@end
@interface NSPanGestureRecognizer : NSGestureRecognizer
@property(nonatomic) NSUInteger buttonMask;
@property(nonatomic) NSInteger numberOfTouchesRequired;
- (NSPoint)translationInView:(NSView *)view;
- (void)setTranslation:(NSPoint)translation inView:(NSView *)view;
- (NSPoint)velocityInView:(NSView *)view;
@end
@interface NSPressGestureRecognizer : NSGestureRecognizer
@property(nonatomic) NSUInteger buttonMask;
@property(nonatomic) NSInteger numberOfTouchesRequired;
@property(nonatomic) NSTimeInterval minimumPressDuration;
@property(nonatomic) CGFloat allowableMovement;
@end
@interface NSImmediateActionGestureRecognizer : NSGestureRecognizer
@property(nonatomic,readonly) double animationProgress;
- (void)cancel;
@end
