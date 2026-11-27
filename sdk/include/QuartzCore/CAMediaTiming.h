/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>
#include <CoreFoundation/CFDate.h>

typedef NSString *CAMediaTimingFillMode;
FOUNDATION_EXPORT CAMediaTimingFillMode const kCAFillModeForwards;
FOUNDATION_EXPORT CAMediaTimingFillMode const kCAFillModeBackwards;
FOUNDATION_EXPORT CAMediaTimingFillMode const kCAFillModeBoth;
FOUNDATION_EXPORT CAMediaTimingFillMode const kCAFillModeRemoved;

typedef struct CAFrameRateRange { float minimum,maximum,preferred; } CAFrameRateRange;
FOUNDATION_EXPORT const CAFrameRateRange CAFrameRateRangeDefault;
static inline CAFrameRateRange CAFrameRateRangeMake(float minimum,float maximum,float preferred) {
 return (CAFrameRateRange){minimum,maximum,preferred};
}
FOUNDATION_EXPORT CFTimeInterval CACurrentMediaTime(void);
@protocol CAMediaTiming
@property(nonatomic) CFTimeInterval beginTime,duration,timeOffset,repeatDuration;
@property(nonatomic) float speed,repeatCount;
@property(nonatomic) BOOL autoreverses;
@property(nonatomic,copy) CAMediaTimingFillMode fillMode;
@end
