/* SPDX-License-Identifier: MIT */
#include <objc/NSObject.h>
#include <stdlib.h>
static int phase;
@protocol MinePluginProtocol
- (long)minePluginValue;
@end
@interface MinePlugin : NSObject <MinePluginProtocol>
@end
@interface NSObject (MinePluginCategory)
- (long)minePluginValue;
@end
@implementation MinePlugin
+ (void)load {
    phase |= 1;
}
@end
@implementation NSObject (MinePluginCategory)
+ (void)load {
    phase |= 2;
}
- (long)minePluginValue {
    return 57;
}
@end
__attribute__((constructor)) static void initialize(void) {
    if (phase != 3)
        abort();
    phase |= 4;
}
int objc_plugin_phase(void) {
    return phase;
}
