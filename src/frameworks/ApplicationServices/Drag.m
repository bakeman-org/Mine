/* SPDX-License-Identifier: MIT */
#include <ApplicationServices/ApplicationServices.h>
#import <Foundation/Foundation.h>

@interface NSObject (MineLegacyDragProvider)
+ (CGWindowID)mineDragWindowForSequence:(NSUInteger)sequence;
+ (int32_t)mineChangeDragBehaviorsForSequence:(NSUInteger)sequence set:(uint32_t)set clear:(uint32_t)clear;
@end

CGWindowID CoreDragGetDragWindow(uintptr_t sequence) {
    Class application=NSClassFromString(@"NSApplication");
    return [application respondsToSelector:@selector(mineDragWindowForSequence:)]
        ? [application mineDragWindowForSequence:sequence] : 0;
}

int32_t CoreDragChangeBehaviors(uintptr_t sequence,uint32_t set,uint32_t clear) {
    Class application=NSClassFromString(@"NSApplication");
    return [application respondsToSelector:@selector(mineChangeDragBehaviorsForSequence:set:clear:)]
        ? [application mineChangeDragBehaviorsForSequence:sequence set:set clear:clear] : -50;
}
