/* SPDX-License-Identifier: MIT */
#import "MediaPlayerPrivate.h"
#include <Block.h>
#include <dispatch/dispatch.h>

@interface MineMPCommandRegistration : NSObject {
  @public
    __weak id target;
    SEL action;
    MPRemoteCommandHandlerStatus (^handler)(MPRemoteCommandEvent *);
}
@end

@implementation MineMPCommandRegistration
- (void)dealloc {
    if (handler)
        Block_release(handler);
    [super dealloc];
}
@end

@implementation MPRemoteCommand {
    BOOL _enabled;
    NSMutableArray<MineMPCommandRegistration *> *_registrations;
}

- (instancetype)init {
    if ((self = [super init])) {
        _enabled = YES;
        _registrations = [NSMutableArray new];
    }
    return self;
}

- (BOOL)isEnabled {
    @synchronized(self) {
        return _enabled;
    }
}

- (void)setEnabled:(BOOL)enabled {
    @synchronized(self) {
        _enabled = enabled;
    }
}

- (void)addTarget:(id)target action:(SEL)action {
    if (!target || !action)
        [NSException raise:NSInvalidArgumentException format:@"A remote command requires a target and action."];
    @synchronized(self) {
        for (MineMPCommandRegistration *entry in _registrations) {
            if (entry->target == target && entry->action == action)
                return;
        }
        MineMPCommandRegistration *entry = [MineMPCommandRegistration new];
        entry->target = target;
        entry->action = action;
        [_registrations addObject:entry];
        [entry release];
    }
}

- (id)addTargetWithHandler:(MPRemoteCommandHandlerStatus (^)(MPRemoteCommandEvent *))handler {
    if (!handler)
        [NSException raise:NSInvalidArgumentException format:@"A remote command requires a handler."];
    MineMPCommandRegistration *entry = [MineMPCommandRegistration new];
    entry->handler = Block_copy(handler);
    @synchronized(self) {
        [_registrations addObject:entry];
    }
    return [entry autorelease];
}

- (void)removeTarget:(id)target {
    [self removeTarget:target action:NULL];
}

- (void)removeTarget:(id)target action:(SEL)action {
    NSMutableArray *removed = [NSMutableArray new];
    @synchronized(self) {
        for (NSUInteger index = _registrations.count; index > 0; --index) {
            MineMPCommandRegistration *entry = _registrations[index - 1];
            if ((!target || entry == target || entry->target == target) &&
                (!action || entry->action == action)) {
                [removed addObject:entry];
                [_registrations removeObjectAtIndex:index - 1];
            }
        }
    }
    [removed release];
}

- (MPRemoteCommandHandlerStatus)mineDispatchEvent:(MPRemoteCommandEvent *)event {
    if (event.command != self)
        return MPRemoteCommandHandlerStatusCommandFailed;

    NSArray<MineMPCommandRegistration *> *registrations;
    @synchronized(self) {
        if (!_enabled)
            return MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
        registrations = [_registrations copy];
    }

    MPRemoteCommandHandlerStatus status = MPRemoteCommandHandlerStatusNoActionableNowPlayingItem;
    @try {
        for (MineMPCommandRegistration *entry in registrations) {
            MPRemoteCommandHandlerStatus next;
            if (entry->handler) {
                next = entry->handler(event);
            } else {
                id target = entry->target;
                if (![target respondsToSelector:entry->action])
                    continue;
                MPRemoteCommandHandlerStatus (*invoke)(id, SEL, MPRemoteCommandEvent *) =
                    (void *)[target methodForSelector:entry->action];
                next = invoke(target, entry->action, event);
            }
            if (next == MPRemoteCommandHandlerStatusSuccess ||
                status == MPRemoteCommandHandlerStatusNoActionableNowPlayingItem)
                status = next;
        }
    } @finally {
        [registrations release];
    }
    return status;
}

- (void)dealloc {
    [_registrations release];
    [super dealloc];
}
@end

@implementation MPChangePlaybackPositionCommand
@end

@implementation MPSkipIntervalCommand
- (void)dealloc {
    [_preferredIntervals release];
    [super dealloc];
}
@end

@implementation MPChangeRepeatModeCommand
@end

@implementation MPChangeShuffleModeCommand
@end

@implementation MPFeedbackCommand
- (void)dealloc {
    [_localizedTitle release];
    [_localizedShortTitle release];
    [super dealloc];
}
@end

@implementation MPRatingCommand
@end

#define REMOTE_COMMANDS(X) \
    X(MPRemoteCommand, pauseCommand) \
    X(MPRemoteCommand, playCommand) \
    X(MPRemoteCommand, stopCommand) \
    X(MPRemoteCommand, togglePlayPauseCommand) \
    X(MPRemoteCommand, nextTrackCommand) \
    X(MPRemoteCommand, previousTrackCommand) \
    X(MPRemoteCommand, seekBackwardCommand) \
    X(MPRemoteCommand, seekForwardCommand) \
    X(MPSkipIntervalCommand, skipBackwardCommand) \
    X(MPSkipIntervalCommand, skipForwardCommand) \
    X(MPChangePlaybackPositionCommand, changePlaybackPositionCommand) \
    X(MPChangeRepeatModeCommand, changeRepeatModeCommand) \
    X(MPChangeShuffleModeCommand, changeShuffleModeCommand) \
    X(MPFeedbackCommand, likeCommand) \
    X(MPFeedbackCommand, dislikeCommand) \
    X(MPFeedbackCommand, bookmarkCommand) \
    X(MPRatingCommand, ratingCommand) \
    X(MPRemoteCommand, enableLanguageOptionCommand) \
    X(MPRemoteCommand, disableLanguageOptionCommand)

@implementation MPRemoteCommandCenter
+ (MPRemoteCommandCenter *)sharedCommandCenter {
    static MPRemoteCommandCenter *center;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ center = [[MPRemoteCommandCenter alloc] init]; });
    return center;
}

- (instancetype)init {
    if ((self = [super init])) {
#define CREATE_COMMAND(type, name) _##name = [type new];
        REMOTE_COMMANDS(CREATE_COMMAND)
#undef CREATE_COMMAND
    }
    return self;
}

- (void)dealloc {
#define RELEASE_COMMAND(type, name) [_##name release];
    REMOTE_COMMANDS(RELEASE_COMMAND)
#undef RELEASE_COMMAND
    [super dealloc];
}
@end
#undef REMOTE_COMMANDS

@implementation MPRemoteCommandEvent
- (instancetype)initWithCommand:(MPRemoteCommand *)command timestamp:(NSTimeInterval)timestamp {
    if ((self = [super init])) {
        _command = [command retain];
        _timestamp = timestamp;
    }
    return self;
}

- (void)dealloc {
    [_command release];
    [super dealloc];
}
@end

@implementation MPChangePlaybackPositionCommandEvent
- (instancetype)initWithCommand:(MPChangePlaybackPositionCommand *)command
                      timestamp:(NSTimeInterval)timestamp
                   positionTime:(NSTimeInterval)positionTime {
    if ((self = [super initWithCommand:command timestamp:timestamp]))
        _positionTime = positionTime;
    return self;
}
@end

@implementation MPSeekCommandEvent
- (instancetype)initWithCommand:(MPRemoteCommand *)command
                      timestamp:(NSTimeInterval)timestamp
                           type:(MPSeekCommandEventType)type {
    if ((self = [super initWithCommand:command timestamp:timestamp]))
        _type = type;
    return self;
}
@end

@implementation MPSkipIntervalCommandEvent
- (instancetype)initWithCommand:(MPSkipIntervalCommand *)command
                      timestamp:(NSTimeInterval)timestamp
                       interval:(NSTimeInterval)interval {
    if ((self = [super initWithCommand:command timestamp:timestamp]))
        _interval = interval;
    return self;
}
@end
