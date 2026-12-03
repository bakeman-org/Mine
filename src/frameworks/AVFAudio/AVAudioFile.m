/* SPDX-License-Identifier: MIT */
#import <AVFAudio/AVFAudio.h>
#include <errno.h>

@implementation AVAudioFile {
    AVAudioFormat *_format;
}
- (instancetype)initForReading:(NSURL *)url error:(NSError **)outError {
    (void)url; (void)outError;
    if ((self = [super init])) _format = [[AVAudioFormat alloc] init];
    return self;
}
- (instancetype)initForWriting:(NSURL *)url settings:(NSDictionary *)s error:(NSError **)e {
    (void)url; (void)s; (void)e;
    if ((self = [super init])) _format = [[AVAudioFormat alloc] init];
    return self;
}
- (void)dealloc { [_format release]; [super dealloc]; }
- (AVAudioFormat *)processingFormat { return _format; }
- (NSURL *)url { return nil; }
- (AVAudioFramePosition)length { return 0; }
- (AVAudioFramePosition)framePosition { return 0; }
- (void)setFramePosition:(AVAudioFramePosition)p { (void)p; }
- (BOOL)readIntoBuffer:(AVAudioPCMBuffer *)b error:(NSError **)e {
    (void)b; if (e) *e = [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOSYS userInfo:nil];
    return NO;
}
- (BOOL)writeFromBuffer:(AVAudioPCMBuffer *)b error:(NSError **)e {
    (void)b; if (e) *e = [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOSYS userInfo:nil];
    return NO;
}
@end
