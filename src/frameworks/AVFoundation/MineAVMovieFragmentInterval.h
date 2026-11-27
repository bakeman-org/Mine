/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreMedia/CoreMedia.h>

static inline BOOL MineAVMovieFragmentIntervalMicros(CMTime interval,int64_t *micros) {
    if (!CMTIME_IS_VALID(interval)) {
        if (micros) *micros=0;
        return YES;
    }
    if (!CMTIME_IS_NUMERIC(interval) || interval.epoch || interval.timescale<=0 || interval.value<=0)
        return NO;
    CMTime rounded=CMTimeConvertScale(interval,1000000,kCMTimeRoundingMethod_Default);
    if (!CMTIME_IS_NUMERIC(rounded) || rounded.value<=0 || rounded.value>INT32_MAX) return NO;
    if (micros) *micros=rounded.value;
    return YES;
}
