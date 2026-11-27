/* SPDX-License-Identifier: MIT -- Core Data changes feed the shared publisher. */
#import <CoreData/MineObservation.h>
#import <Foundation/NSKeyValueObserving.h>
#include <objc/runtime.h>

static char minePublisherKey, mineChangeHandlerKey;
@implementation NSManagedObject (MineSwiftObservation)
- (id)mineObservationPublisher { return objc_getAssociatedObject(self, &minePublisherKey); }
- (void)mineSetObservationPublisher:(id)publisher changeHandler:(void (^)(void))handler {
    objc_setAssociatedObject(self, &minePublisherKey, publisher, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(self, &mineChangeHandlerKey, handler, OBJC_ASSOCIATION_COPY_NONATOMIC);
}
- (void)mineNotifyWillChange {
    void (^handler)(void) = objc_getAssociatedObject(self, &mineChangeHandlerKey);
    if (handler) handler();
}
@end
