/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class MPRemoteCommandEvent;
typedef NS_ENUM(NSInteger, MPRemoteCommandHandlerStatus) {
    MPRemoteCommandHandlerStatusSuccess = 0,
    MPRemoteCommandHandlerStatusNoSuchContent = 100,
    MPRemoteCommandHandlerStatusNoActionableNowPlayingItem = 110,
    MPRemoteCommandHandlerStatusDeviceNotFound = 120,
    MPRemoteCommandHandlerStatusCommandFailed = 200,
};

@interface MPRemoteCommand : NSObject
@property(nonatomic, getter=isEnabled) BOOL enabled;
- (void)addTarget:(id)target action:(SEL)action;
- (id)addTargetWithHandler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *event))handler;
- (void)removeTarget:(nullable id)target;
- (void)removeTarget:(nullable id)target action:(nullable SEL)action;
@end

@interface MPChangePlaybackPositionCommand : MPRemoteCommand
@end

@interface MPSkipIntervalCommand : MPRemoteCommand
@property(nonatomic, copy) NSArray<NSNumber *> *preferredIntervals;
@end

typedef NS_ENUM(NSUInteger, MPRepeatType) {
    MPRepeatTypeOff = 0,
    MPRepeatTypeOne,
    MPRepeatTypeAll,
};

@interface MPChangeRepeatModeCommand : MPRemoteCommand
@property(nonatomic) MPRepeatType currentRepeatType;
@end

typedef NS_ENUM(NSUInteger, MPShuffleType) {
    MPShuffleTypeOff = 0,
    MPShuffleTypeItems,
    MPShuffleTypeCollections,
};

@interface MPChangeShuffleModeCommand : MPRemoteCommand
@property(nonatomic) MPShuffleType currentShuffleType;
@end

@interface MPFeedbackCommand : MPRemoteCommand
@property(nonatomic, getter=isActive) BOOL active;
@property(nonatomic, copy) NSString *localizedTitle;
@property(nonatomic, copy) NSString *localizedShortTitle;
@end

@interface MPRatingCommand : MPRemoteCommand
@property(nonatomic) float minimumRating;
@property(nonatomic) float maximumRating;
@end
