/* SPDX-License-Identifier: MIT */
#include <objc/NSObject.h>
static unsigned destroyed;
@interface MineDispatchAutoreleased : NSObject
@end
@implementation MineDispatchAutoreleased
- (void)dealloc {
    __atomic_add_fetch(&destroyed, 1, __ATOMIC_RELEASE);
    [super dealloc];
}
@end
void mine_dispatch_autoreleased(void) {
    [[MineDispatchAutoreleased new] autorelease];
}
unsigned mine_dispatch_destroyed(void) {
    return __atomic_load_n(&destroyed, __ATOMIC_ACQUIRE);
}
