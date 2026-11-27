/* SPDX-License-Identifier: MIT -- physical Wayland keyboard subset. */
#import <GameController/GameController.h>
#include <Block.h>
#include <dispatch/dispatch.h>
#include <mine/appkit_keyboard.h>
#include <mine/keyboard_abi.h>

/* USB HID Keyboard/Keypad usage (page 0x07) and the physical AppKit position. */
#define MINE_KEYBOARD_CODES(X) \
    X(Comma,             0x36,  43) \
    X(DeleteForward,     0x4c, 117) \
    X(DeleteOrBackspace, 0x2a,  51) \
    X(DownArrow,         0x51, 125) \
    X(Eight,             0x25,  28) \
    X(Escape,            0x29,  53) \
    X(Five,              0x22,  23) \
    X(Four,              0x21,  21) \
    X(Hyphen,            0x2d,  27) \
    X(Keypad0,           0x62,  82) \
    X(Keypad1,           0x59,  83) \
    X(Keypad2,           0x5a,  84) \
    X(Keypad3,           0x5b,  85) \
    X(Keypad4,           0x5c,  86) \
    X(Keypad5,           0x5d,  87) \
    X(Keypad6,           0x5e,  88) \
    X(Keypad7,           0x5f,  89) \
    X(Keypad8,           0x60,  91) \
    X(Keypad9,           0x61,  92) \
    X(KeypadEnter,       0x58,  76) \
    X(KeypadHyphen,      0x56,  78) \
    X(KeypadPeriod,      0x63,  65) \
    X(LeftArrow,         0x50, 123) \
    X(Nine,              0x26,  25) \
    X(One,               0x1e,  18) \
    X(Period,            0x37,  47) \
    X(ReturnOrEnter,     0x28,  36) \
    X(RightArrow,        0x4f, 124) \
    X(Seven,             0x24,  26) \
    X(Six,               0x23,  22) \
    X(Tab,               0x2b,  48) \
    X(Three,             0x20,  20) \
    X(Two,               0x1f,  19) \
    X(UpArrow,           0x52, 126) \
    X(Zero,              0x27,  29)
#define DECLARE(name, usage, virtualCode) const GCKeyCode GCKeyCode##name = usage;
MINE_KEYBOARD_CODES(DECLARE)
#undef DECLARE

#define INDEX(name, usage, virtualCode) [virtualCode] = usage,
static const uint8_t physicalUsages[127] = {MINE_KEYBOARD_CODES(INDEX)};
#undef INDEX
#define INDEX(name, usage, virtualCode) [usage] = 1,
static const uint8_t supportedUsages[0x64] = {MINE_KEYBOARD_CODES(INDEX)};
#undef INDEX
#undef MINE_KEYBOARD_CODES

@interface GCControllerButtonInput () {
  @package
    BOOL _pressed;
}
@end
@implementation GCControllerButtonInput
- (BOOL)isPressed {
    return __atomic_load_n(&_pressed, __ATOMIC_ACQUIRE);
}
- (float)value {
    return self.pressed ? 1.0f : 0.0f;
}
@end

@interface GCKeyboardInput ()
- (void)mineChange:(GCKeyCode)code pressed:(BOOL)pressed;
- (void)mineReset;
@end

@implementation GCKeyboardInput {
    GCControllerButtonInput *_buttons[sizeof(supportedUsages)];
    NSUInteger _pressedCount;
    GCKeyboardValueChangedHandler _handler;
}
- (GCControllerButtonInput *)buttonForKeyCode:(GCKeyCode)code {
    if (code < 0 || code >= (GCKeyCode)sizeof(supportedUsages) || !supportedUsages[code])
        return nil;
    @synchronized(self) {
        if (!_buttons[code])
            _buttons[code] = [GCControllerButtonInput new];
        return _buttons[code];
    }
}
- (BOOL)isAnyKeyPressed {
    @synchronized(self) {
        return _pressedCount != 0;
    }
}
- (GCKeyboardValueChangedHandler)keyChangedHandler {
    @synchronized(self) {
        return _handler ? [(id)Block_copy(_handler) autorelease] : nil;
    }
}
- (void)setKeyChangedHandler:(GCKeyboardValueChangedHandler)handler {
    GCKeyboardValueChangedHandler next = handler ? Block_copy(handler) : NULL;
    GCKeyboardValueChangedHandler previous;
    @synchronized(self) {
        previous = _handler;
        _handler = next;
    }
    if (previous)
        Block_release(previous);
}
- (void)mineChange:(GCKeyCode)code pressed:(BOOL)pressed {
    GCControllerButtonInput *button = [self buttonForKeyCode:code];
    GCKeyboardValueChangedHandler handler;
    @synchronized(self) {
        if (!button || button.pressed == pressed)
            return;
        __atomic_store_n(&button->_pressed, pressed, __ATOMIC_RELEASE);
        if (pressed)
            ++_pressedCount;
        else
            --_pressedCount;
        handler = _handler ? Block_copy(_handler) : NULL;
    }
    if (handler) {
        @try {
            handler(self, button, code, pressed);
        } @finally {
            Block_release(handler);
        }
    }
}
- (void)mineReset {
    GCKeyCode pressed[sizeof(supportedUsages)];
    NSUInteger count = 0;
    @synchronized(self) {
        if (!_pressedCount)
            return;
        for (GCKeyCode code = 0; code < (GCKeyCode)sizeof(supportedUsages); ++code)
            if ([_buttons[code] isPressed])
                pressed[count++] = code;
    }
    for (NSUInteger index = 0; index < count; ++index)
        [self mineChange:pressed[index] pressed:NO];
}
- (void)dealloc {
    for (NSUInteger code = 0; code < sizeof(supportedUsages); ++code)
        [_buttons[code] release];
    if (_handler)
        Block_release(_handler);
    [super dealloc];
}
@end

static GCKeyboard *coalesced;
static void observeKeyboard(const struct mine_window_event *event) {
    GCKeyboardInput *input = coalesced.keyboardInput;
    if (!event) {
        dispatch_async(dispatch_get_main_queue(), ^{ [input mineReset]; });
        return;
    }
    uint32_t virtualCode = event->code;
    if (virtualCode >= sizeof(physicalUsages) || !physicalUsages[virtualCode])
        return;
    GCKeyCode code = physicalUsages[virtualCode];
    BOOL pressed = event->pressed != 0;
    dispatch_async(dispatch_get_main_queue(), ^{ [input mineChange:code pressed:pressed]; });
}

@implementation GCKeyboard {
    GCKeyboardInput *_input;
}
+ (GCKeyboard *)coalescedKeyboard {
    if (!mine_host_window_keyboard_snapshot(MINE_KEYBOARD_CURRENT, NULL, 0))
        return nil;
    @synchronized(GCKeyboard.class) {
        if (!coalesced) {
            coalesced = [GCKeyboard new];
            mine_appkit_set_keyboard_observer(observeKeyboard);
        }
        return coalesced;
    }
}
- (instancetype)init {
    if ((self = [super init]))
        _input = [GCKeyboardInput new];
    return self;
}
- (GCKeyboardInput *)keyboardInput {
    return _input;
}
- (void)dealloc {
    [_input release];
    [super dealloc];
}
@end
