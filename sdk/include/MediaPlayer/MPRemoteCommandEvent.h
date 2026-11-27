/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class MPRemoteCommand;
@interface MPRemoteCommandEvent : NSObject
@property(nonatomic, readonly) MPRemoteCommand *command;
@property(nonatomic, readonly) NSTimeInterval timestamp;
@end

@interface MPChangePlaybackPositionCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) NSTimeInterval positionTime;
@end

typedef NS_ENUM(NSUInteger, MPSeekCommandEventType) {
    MPSeekCommandEventTypeBeginSeeking = 0,
    MPSeekCommandEventTypeEndSeeking,
};

@interface MPSeekCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) MPSeekCommandEventType type;
@end

@interface MPSkipIntervalCommandEvent : MPRemoteCommandEvent
@property(nonatomic, readonly) NSTimeInterval interval;
@end
