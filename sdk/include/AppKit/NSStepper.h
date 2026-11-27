/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
@interface NSStepperCell : NSActionCell
@property(nonatomic) double minValue, maxValue, increment;
@property(nonatomic) BOOL valueWraps, autorepeat;
@end
@interface NSStepper : NSControl
@property(nonatomic) double minValue, maxValue, increment;
@property(nonatomic) BOOL valueWraps, autorepeat;
@end
