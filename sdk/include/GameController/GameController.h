/* SPDX-License-Identifier: MIT -- public GameController keyboard ABI. */
#pragma once
#include <CoreFoundation/CFBase.h>

#if __has_attribute(swift_newtype)
typedef CFIndex GCKeyCode __attribute__((swift_newtype(enum)));
#else
typedef CFIndex GCKeyCode;
#endif

#ifdef __cplusplus
extern "C" {
#endif
extern const GCKeyCode GCKeyCodeComma, GCKeyCodeDeleteForward, GCKeyCodeDeleteOrBackspace;
extern const GCKeyCode GCKeyCodeDownArrow, GCKeyCodeEight, GCKeyCodeEscape;
extern const GCKeyCode GCKeyCodeFive, GCKeyCodeFour, GCKeyCodeHyphen;
extern const GCKeyCode GCKeyCodeKeypad0, GCKeyCodeKeypad1, GCKeyCodeKeypad2, GCKeyCodeKeypad3;
extern const GCKeyCode GCKeyCodeKeypad4, GCKeyCodeKeypad5, GCKeyCodeKeypad6, GCKeyCodeKeypad7;
extern const GCKeyCode GCKeyCodeKeypad8, GCKeyCodeKeypad9, GCKeyCodeKeypadEnter;
extern const GCKeyCode GCKeyCodeKeypadHyphen, GCKeyCodeKeypadPeriod, GCKeyCodeLeftArrow;
extern const GCKeyCode GCKeyCodeNine, GCKeyCodeOne, GCKeyCodePeriod, GCKeyCodeReturnOrEnter;
extern const GCKeyCode GCKeyCodeRightArrow, GCKeyCodeSeven, GCKeyCodeSix, GCKeyCodeTab;
extern const GCKeyCode GCKeyCodeThree, GCKeyCodeTwo, GCKeyCodeUpArrow, GCKeyCodeZero;
#ifdef __cplusplus
}
#endif

#ifdef __OBJC__
#import <Foundation/NSObjCRuntime.h>
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>
@class GCKeyboardInput, GCControllerButtonInput;

typedef void (^GCKeyboardValueChangedHandler)(GCKeyboardInput *, GCControllerButtonInput *,
                                              GCKeyCode, BOOL);
@interface GCControllerButtonInput : NSObject
@property (readonly, getter=isPressed) BOOL pressed;
@property (readonly) float value;
@end

@interface GCKeyboardInput : NSObject
@property (copy) GCKeyboardValueChangedHandler keyChangedHandler;
@property (readonly) BOOL isAnyKeyPressed;
- (GCControllerButtonInput *)buttonForKeyCode:(GCKeyCode)code;
@end

@interface GCKeyboard : NSObject
+ (GCKeyboard *)coalescedKeyboard;
@property (readonly) GCKeyboardInput *keyboardInput;
@end
#endif

#ifdef __OBJC__
FOUNDATION_EXPORT NSString *const GCControllerDidConnectNotification, *const GCControllerDidDisconnectNotification;
@interface GCControllerAxisInput : NSObject
@property(readonly) float value;
@end
@interface GCControllerDirectionPad : NSObject
@property(readonly) GCControllerAxisInput *xAxis, *yAxis;
@property(readonly) GCControllerButtonInput *up,*down,*left,*right;
@end
@interface GCExtendedGamepad : NSObject
@property(readonly) GCControllerButtonInput *buttonA,*buttonB,*buttonX,*buttonY,*buttonMenu,*buttonOptions,*buttonHome;
@property(readonly) GCControllerButtonInput *leftShoulder,*rightShoulder,*leftTrigger,*rightTrigger,*leftThumbstickButton,*rightThumbstickButton;
@property(readonly) GCControllerDirectionPad *dpad,*leftThumbstick,*rightThumbstick;
@end
@interface GCController : NSObject
+ (NSArray<GCController *> *)controllers;
+ (GCController *)current;
@property(readonly,copy) NSString *vendorName, *productCategory;
@property NSInteger playerIndex;
@property(readonly,getter=isAttachedToDevice) BOOL attachedToDevice;
@property(readonly) GCExtendedGamepad *extendedGamepad, *gamepad, *physicalInputProfile;
@end
#endif
