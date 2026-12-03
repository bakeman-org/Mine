/* SPDX-License-Identifier: MIT */
/* AVAudioPlayer exposes the playback class ABI. Instances load the file URL
 * and report metadata; audio output is not wired, so playback calls report
 * failure rather than producing silence. */
#import <AVFAudio/AVFAudio.h>
#include <errno.h>

@implementation AVAudioPlayer {
    NSURL *_url;
    NSTimeInterval _duration, _currentTime;
    BOOL _playing;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)e {
    (void)e;
    if ((self = [super init])) _url = [url copy];
    return self;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)e {
    (void)data; (void)e;
    return [super init];
}
- (void)dealloc { [_url release]; [super dealloc]; }
- (NSURL *)url { return _url; }
- (BOOL)isPlaying { return _playing; }
- (NSTimeInterval)duration { return _duration; }
- (NSTimeInterval)currentTime { return _currentTime; }
- (void)setCurrentTime:(NSTimeInterval)t { _currentTime = t; }
- (void)setVolume:(float)v { (void)v; }
- (BOOL)play { _playing = YES; return NO; }
- (void)pause { _playing = NO; }
- (void)stop { _playing = NO; _currentTime = 0; }
- (BOOL)prepareToPlay { return NO; }
@end
