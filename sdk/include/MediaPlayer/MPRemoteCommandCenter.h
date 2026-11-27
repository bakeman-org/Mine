/* SPDX-License-Identifier: MIT */
#pragma once
#import <MediaPlayer/MPRemoteCommand.h>

@interface MPRemoteCommandCenter : NSObject
+ (MPRemoteCommandCenter *)sharedCommandCenter;
@property(nonatomic, readonly) MPRemoteCommand *pauseCommand;
@property(nonatomic, readonly) MPRemoteCommand *playCommand;
@property(nonatomic, readonly) MPRemoteCommand *stopCommand;
@property(nonatomic, readonly) MPRemoteCommand *togglePlayPauseCommand;
@property(nonatomic, readonly) MPRemoteCommand *nextTrackCommand;
@property(nonatomic, readonly) MPRemoteCommand *previousTrackCommand;
@property(nonatomic, readonly) MPRemoteCommand *seekBackwardCommand;
@property(nonatomic, readonly) MPRemoteCommand *seekForwardCommand;
@property(nonatomic, readonly) MPSkipIntervalCommand *skipBackwardCommand;
@property(nonatomic, readonly) MPSkipIntervalCommand *skipForwardCommand;
@property(nonatomic, readonly) MPChangePlaybackPositionCommand *changePlaybackPositionCommand;
@property(nonatomic, readonly) MPChangeRepeatModeCommand *changeRepeatModeCommand;
@property(nonatomic, readonly) MPChangeShuffleModeCommand *changeShuffleModeCommand;
@property(nonatomic, readonly) MPFeedbackCommand *likeCommand;
@property(nonatomic, readonly) MPFeedbackCommand *dislikeCommand;
@property(nonatomic, readonly) MPFeedbackCommand *bookmarkCommand;
@property(nonatomic, readonly) MPRatingCommand *ratingCommand;
@property(nonatomic, readonly) MPRemoteCommand *enableLanguageOptionCommand;
@property(nonatomic, readonly) MPRemoteCommand *disableLanguageOptionCommand;
@end
