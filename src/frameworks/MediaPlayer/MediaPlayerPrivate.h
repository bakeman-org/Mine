/* SPDX-License-Identifier: MIT */
#pragma once
#import <MediaPlayer/MediaPlayer.h>

@interface MPRemoteCommand (MineDispatch)
- (MPRemoteCommandHandlerStatus)mineDispatchEvent:(MPRemoteCommandEvent *)event;
@end

@interface MPRemoteCommandEvent (MineDispatch)
- (instancetype)initWithCommand:(MPRemoteCommand *)command timestamp:(NSTimeInterval)timestamp;
@end

@interface MPChangePlaybackPositionCommandEvent (MineDispatch)
- (instancetype)initWithCommand:(MPChangePlaybackPositionCommand *)command
                      timestamp:(NSTimeInterval)timestamp
                   positionTime:(NSTimeInterval)positionTime;
@end

@interface MPSeekCommandEvent (MineDispatch)
- (instancetype)initWithCommand:(MPRemoteCommand *)command
                      timestamp:(NSTimeInterval)timestamp
                           type:(MPSeekCommandEventType)type;
@end

@interface MPSkipIntervalCommandEvent (MineDispatch)
- (instancetype)initWithCommand:(MPSkipIntervalCommand *)command
                      timestamp:(NSTimeInterval)timestamp
                       interval:(NSTimeInterval)interval;
@end
