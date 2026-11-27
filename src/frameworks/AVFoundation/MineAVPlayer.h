/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVFoundation.h>
#include <mach/mach_time.h>
#include <math.h>
static inline BOOL minePlayerValidTime(CMTime t) {
    return CMTIME_IS_VALID(t) && !(t.flags&kCMTimeFlags_ImpliedValueFlagsMask) && t.timescale>0 && !t.epoch;
}
static inline double minePlayerHostSeconds(uint64_t ticks) {
    mach_timebase_info_data_t info;mach_timebase_info(&info);
    return (double)ticks*info.numer/info.denom/1e9;
}
static inline double minePlayerNow(void){return minePlayerHostSeconds(mach_absolute_time());}
static inline NSError *minePlayerError(NSString *reason) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:-11800 userInfo:@{NSLocalizedDescriptionKey:reason}];
}
@interface AVPlayerItem (MineTransport)
- (CMTime)mineTimeAtHost:(double)seconds;
- (float)mineRate;
- (void)mineSetRate:(float)rate volume:(float)gain;
- (void)mineSetVolume:(float)gain;
@end
@interface AVPlayerItemOutput (MineItem)
- (AVPlayerItem *)mineItem;
- (void)mineAttach:(AVPlayerItem *)item;
- (void)mineMediaChanged:(BOOL)flushed;
@end
@interface MinePlayerAudio : NSObject
- (instancetype)initWithItem:(AVPlayerItem *)item time:(CMTime)time rate:(float)rate gain:(float)gain error:(NSError **)error;
- (void)setGain:(float)gain;
@end
