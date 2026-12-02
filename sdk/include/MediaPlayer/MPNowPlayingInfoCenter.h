/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyElapsedPlaybackTime;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyCurrentPlaybackDate;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyIsLiveStream;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackProgress;
FOUNDATION_EXPORT NSString *const MPNowPlayingInfoPropertyPlaybackRate;

typedef NS_ENUM(NSUInteger, MPNowPlayingPlaybackState) {
    MPNowPlayingPlaybackStateUnknown = 0,
    MPNowPlayingPlaybackStatePlaying,
    MPNowPlayingPlaybackStatePaused,
    MPNowPlayingPlaybackStateStopped,
    MPNowPlayingPlaybackStateInterrupted,
};

@interface MPNowPlayingInfoCenter : NSObject
+ (MPNowPlayingInfoCenter *)defaultCenter;
@property(nonatomic, copy, nullable) NSDictionary<NSString *, id> *nowPlayingInfo;
@property(nonatomic) MPNowPlayingPlaybackState playbackState;
@end
