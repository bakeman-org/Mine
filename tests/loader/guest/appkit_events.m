/* SPDX-License-Identifier: MIT */
#import <AppKit/AppKit.h>
#include <stdio.h>
#define TEST(x)                                                                                    \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "event line %d\n", __LINE__);                                          \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)
@interface EventSink : NSResponder
@property(nonatomic, strong) NSEvent *received;
@end
@implementation EventSink
- (void)rightMouseDown:(NSEvent *)e {
    self.received = e;
}
- (void)keyDown:(NSEvent *)e {
    self.received = e;
}
@end
static BOOL rejects(void (^work)(void)) {
    @try {
        work();
    } @catch (NSException *error) {
        return [error.name isEqual:NSInternalInconsistencyException];
    }
    return NO;
}
int main(void) {
    @autoreleasepool {
        NSInteger big = (1L << 39) + 17;
        NSPoint pt = NSMakePoint(-12.25, 19.875);
        NSEvent *custom = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                             location:pt
                                        modifierFlags:NSEventModifierFlagShift
                                            timestamp:11.125
                                         windowNumber:big
                                              context:nil
                                              subtype:-83
                                                data1:big + 1
                                                data2:-big];
        TEST(custom.type == NSEventTypeApplicationDefined && custom.subtype == -83 &&
             custom.data1 == big + 1 && custom.data2 == -big);
        TEST(custom.modifierFlags == NSEventModifierFlagShift && custom.windowNumber == big &&
             custom.timestamp == 11.125);
        TEST(NSEqualPoints(custom.locationInWindow, pt) && rejects(^{
               (void)custom.characters;
             }));
        NSEvent *mouse = [NSEvent mouseEventWithType:NSEventTypeRightMouseDown
                                            location:pt
                                       modifierFlags:NSEventModifierFlagControl
                                           timestamp:3.5
                                        windowNumber:44
                                             context:nil
                                         eventNumber:big
                                          clickCount:2
                                            pressure:0.4375f];
        NSResponder *head = [NSResponder new];
        EventSink *end = [EventSink new];
        head.nextResponder = end;
        [head rightMouseDown:mouse];
        TEST(end.received == mouse && end.received.eventNumber == big && mouse.clickCount == 2);
        TEST(mouse.pressure == 0.4375f && mouse.buttonNumber == 1 && rejects(^{
               (void)mouse.data1;
             }));
        NSMutableString *typed = [NSMutableString stringWithString:@"É"];
        NSEvent *key = [NSEvent keyEventWithType:NSEventTypeKeyDown
                                        location:pt
                                   modifierFlags:NSEventModifierFlagOption
                                       timestamp:8
                                    windowNumber:3
                                         context:nil
                                      characters:typed
                     charactersIgnoringModifiers:@"e"
                                       isARepeat:YES
                                         keyCode:14];
        [typed setString:@"mutated"];
        [head keyDown:key];
        TEST(end.received == key && key.keyCode == 14 && key.isARepeat &&
             [key.characters isEqual:@"É"]);
        TEST([key.charactersIgnoringModifiers isEqual:@"e"] && rejects(^{
               (void)key.eventNumber;
             }));
        NSInteger token = 2;
        NSEvent *enter = [NSEvent enterExitEventWithType:NSEventTypeMouseEntered
                                                location:pt
                                           modifierFlags:0
                                               timestamp:9
                                            windowNumber:5
                                                 context:nil
                                             eventNumber:13
                                          trackingNumber:big
                                                userData:&token];
        TEST(enter.userData == &token && enter.trackingNumber == big && enter.eventNumber == 13);
        TEST(rejects(^{
          (void)[NSEvent otherEventWithType:NSEventTypeKeyUp
                                   location:pt
                              modifierFlags:0
                                  timestamp:0
                               windowNumber:0
                                    context:nil
                                    subtype:0
                                      data1:0
                                      data2:0];
        }));
        TEST(rejects(^{
          (void)[NSEvent mouseEventWithType:NSEventTypeScrollWheel
                                   location:pt
                              modifierFlags:0
                                  timestamp:0
                               windowNumber:0
                                    context:nil
                                eventNumber:0
                                 clickCount:0
                                   pressure:0];
        }));
    }
    puts("appkit-events:custom mouse tracking key payload-lifetime responder invalid-kind");
    return 0;
}
