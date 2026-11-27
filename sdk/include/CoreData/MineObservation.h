/* SPDX-License-Identifier: MIT -- shared native/Swift observation bridge. */
#pragma once
#import <CoreData/CoreData.h>
@interface NSManagedObject (MineSwiftObservation)
- (id)mineObservationPublisher;
- (void)mineSetObservationPublisher:(id)publisher changeHandler:(void (^)(void))handler;
@end
