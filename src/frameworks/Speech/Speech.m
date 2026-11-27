/* SPDX-License-Identifier: MIT -- file recognition through Mine's offline host decoder. */
#import <Speech/Speech.h>
#include <fcntl.h>
#include <math.h>
#include <mine/speech_recognition_abi.h>
#include <string.h>
#include <unistd.h>

@interface SFTranscriptionSegment ()
- (instancetype)mineInitWithWord:(NSString *)word range:(NSRange)range
                          entry:(struct mine_asr_word)entry;
@end

@implementation SFTranscriptionSegment
- (instancetype)mineInitWithWord:(NSString *)word range:(NSRange)range
                          entry:(struct mine_asr_word)entry {
    if ((self = [super init])) {
        _substring = [word copy];
        _substringRange = range;
        _timestamp = entry.timestamp;
        _duration = entry.duration;
        _confidence = entry.confidence;
    }
    return self;
}
- (NSArray *)alternativeSubstrings { return @[]; }
- (void)dealloc { [_substring release]; [super dealloc]; }
@end

@interface SFTranscription ()
- (instancetype)mineInitWithData:(NSData *)data;
@end

@implementation SFTranscription
- (instancetype)mineInitWithData:(NSData *)data {
    if (!(self = [super init])) return nil;
    NSMutableString *text = [NSMutableString string];
    NSMutableArray *words = [NSMutableArray array];
    const uint8_t *bytes = data.bytes;
    NSUInteger remaining = data.length;
    while (remaining >= sizeof(struct mine_asr_word)) {
        struct mine_asr_word entry;
        memcpy(&entry, bytes, sizeof(entry));
        bytes += sizeof(entry);
        remaining -= sizeof(entry);
        if (!entry.length || entry.length > remaining || !isfinite(entry.timestamp) ||
            !isfinite(entry.duration) || !isfinite(entry.confidence) || entry.timestamp < 0 ||
            entry.duration <= 0 || entry.confidence < 0 || entry.confidence > 1) goto invalid;
        NSString *word = [[[NSString alloc] initWithBytes:bytes length:entry.length
                                                  encoding:NSUTF8StringEncoding] autorelease];
        if (!word.length) goto invalid;
        if (text.length) [text appendString:@" "];
        NSRange range = NSMakeRange(text.length, word.length);
        [text appendString:word];
        SFTranscriptionSegment *segment = [[SFTranscriptionSegment alloc]
            mineInitWithWord:word range:range entry:entry];
        [words addObject:segment];
        [segment release];
        bytes += entry.length;
        remaining -= entry.length;
    }
    if (!words.count || remaining) goto invalid;
    _formattedString = [text copy];
    _segments = [words copy];
    return self;
invalid:
    [self release];
    return nil;
}
- (void)dealloc { [_formattedString release]; [_segments release]; [super dealloc]; }
@end

@interface SFSpeechRecognitionResult ()
- (instancetype)mineInitWithTranscription:(SFTranscription *)transcription;
@end

@implementation SFSpeechRecognitionResult
- (instancetype)mineInitWithTranscription:(SFTranscription *)transcription {
    if ((self = [super init])) _bestTranscription = [transcription retain];
    return self;
}
- (BOOL)isFinal { return YES; }
- (NSArray *)transcriptions { return _bestTranscription ? @[_bestTranscription] : @[]; }
- (void)dealloc { [_bestTranscription release]; [super dealloc]; }
@end

@implementation SFSpeechRecognitionRequest
- (instancetype)init {
    if ((self = [super init])) _shouldReportPartialResults = YES;
    return self;
}
@end

@implementation SFSpeechURLRecognitionRequest
- (instancetype)initWithURL:(NSURL *)URL {
    if ((self = [super init])) _URL = [URL copy];
    return self;
}
- (void)dealloc { [_URL release]; [super dealloc]; }
@end

static NSError *speechError(int32_t status) {
    NSString *reason;
    switch (status) {
    case MINE_ASR_UNAVAILABLE: reason = @"Offline English speech recognition is unavailable."; break;
    case MINE_ASR_INVALID_AUDIO: reason = @"Speech recognition requires a readable local audio track."; break;
    case MINE_ASR_NO_SPEECH: reason = @"The recognizer found no speech in the audio track."; break;
    default: reason = @"The offline speech recognizer could not complete the request."; break;
    }
    return [NSError errorWithDomain:@"org.mine.speech" code:status
                           userInfo:@{NSLocalizedDescriptionKey:reason}];
}

typedef void (^MineSpeechCallback)(SFSpeechRecognitionTask *, SFSpeechRecognitionResult *, NSError *);

@interface SFSpeechRecognitionTask ()
- (void)mineStartWithURL:(NSURL *)URL available:(BOOL)available
                    queue:(NSOperationQueue *)queue handler:(MineSpeechCallback)handler;
@end

@implementation SFSpeechRecognitionTask {
    SFSpeechRecognitionTaskState _taskState;
    BOOL _wasCancelled;
    NSError *_taskError;
}
- (SFSpeechRecognitionTaskState)state { @synchronized (self) { return _taskState; } }
- (BOOL)isCancelled { @synchronized (self) { return _wasCancelled; } }
- (BOOL)isFinishing { return self.state == SFSpeechRecognitionTaskStateFinishing; }
- (NSError *)error { @synchronized (self) { return [[_taskError retain] autorelease]; } }
- (void)finish {
    @synchronized (self) {
        if (_taskState < SFSpeechRecognitionTaskStateFinishing)
            _taskState = SFSpeechRecognitionTaskStateFinishing;
    }
}
- (void)cancel {
    @synchronized (self) {
        if (_taskState == SFSpeechRecognitionTaskStateCompleted) return;
        _wasCancelled = YES;
        _taskState = SFSpeechRecognitionTaskStateCanceling;
    }
}
- (SFSpeechRecognitionResult *)mineRecognize:(NSURL *)URL error:(NSError **)error {
    if (!mine_host_asr_available()) {
        *error = speechError(MINE_ASR_UNAVAILABLE);
        return nil;
    }
    if (!URL.isFileURL) {
        *error = speechError(MINE_ASR_INVALID_AUDIO);
        return nil;
    }
    int fd = open(URL.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) {
        *error = speechError(MINE_ASR_INVALID_AUDIO);
        return nil;
    }
    uint64_t token = 0;
    int32_t status = mine_host_asr_open(fd, &token);
    close(fd);
    if (status != MINE_ASR_OK) {
        *error = speechError(status);
        return nil;
    }
    @try {
        uint64_t size = 0;
        while (status == MINE_ASR_OK && !self.cancelled)
            status = mine_host_asr_step(token, &size);
        if (self.cancelled) return nil;
        if (status != MINE_ASR_DONE || !size || size > NSUIntegerMax) {
            *error = speechError(status == MINE_ASR_DONE ? MINE_ASR_FAILED : status);
            return nil;
        }
        NSMutableData *packet = [NSMutableData dataWithLength:(NSUInteger)size];
        status = mine_host_asr_copy_result(token, packet.mutableBytes, size);
        SFTranscription *text = status == MINE_ASR_OK
            ? [[[SFTranscription alloc] mineInitWithData:packet] autorelease] : nil;
        if (!text) {
            *error = speechError(MINE_ASR_FAILED);
            return nil;
        }
        return [[[SFSpeechRecognitionResult alloc] mineInitWithTranscription:text] autorelease];
    } @finally {
        mine_host_asr_close(token);
    }
}
- (void)mineStartWithURL:(NSURL *)URL available:(BOOL)available
                    queue:(NSOperationQueue *)queue handler:(MineSpeechCallback)handler {
    [NSThread detachNewThreadWithBlock:^{
        @autoreleasepool {
            @synchronized (self) {
                if (_taskState == SFSpeechRecognitionTaskStateStarting)
                    _taskState = SFSpeechRecognitionTaskStateRunning;
            }
            NSError *problem = available ? nil : speechError(MINE_ASR_UNAVAILABLE);
            SFSpeechRecognitionResult *result = available && !self.cancelled
                ? [self mineRecognize:URL error:&problem] : nil;
            [self finish];
            [queue addOperationWithBlock:^{
                NSError *reported = problem;
                SFSpeechRecognitionResult *recognized = result;
                @synchronized (self) {
                    if (_wasCancelled) {
                        recognized = nil;
                        reported = [NSError errorWithDomain:NSCocoaErrorDomain code:3072 userInfo:nil];
                    }
                    _taskError = [reported retain];
                    _taskState = SFSpeechRecognitionTaskStateCompleted;
                }
                if (handler) handler(self, recognized, reported);
            }];
        }
    }];
}
- (void)dealloc { [_taskError release]; [super dealloc]; }
@end

@implementation SFSpeechRecognizer {
    BOOL _allowOnDevice;
}
+ (NSSet *)supportedLocales {
    if (!mine_host_asr_available()) return [NSSet set];
    return [NSSet setWithObject:[[[NSLocale alloc] initWithLocaleIdentifier:@"en_US"] autorelease]];
}
+ (SFSpeechRecognizerAuthorizationStatus)authorizationStatus {
    // Mine recognizes only application-supplied local files. File access is
    // mediated by the guest's ordinary filesystem and sandbox policies.
    return mine_host_asr_available() ? SFSpeechRecognizerAuthorizationStatusAuthorized
                                    : SFSpeechRecognizerAuthorizationStatusRestricted;
}
+ (void)requestAuthorization:(void (^)(SFSpeechRecognizerAuthorizationStatus))handler {
    if (handler) [[NSOperationQueue mainQueue] addOperationWithBlock:^{ handler(self.authorizationStatus); }];
}
- (instancetype)init { return [self initWithLocale:NSLocale.currentLocale]; }
- (instancetype)initWithLocale:(NSLocale *)locale {
    // The installed model is American English. Accept the unqualified language
    // too and leave other dialect models unavailable.
    NSString *country = locale.countryCode;
    if (![locale.languageCode isEqualToString:@"en"] || (country.length && ![country isEqualToString:@"US"])) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _locale = [locale copy];
        _queue = [[NSOperationQueue mainQueue] retain];
        _allowOnDevice = YES;
    }
    return self;
}
- (BOOL)isAvailable { return self.supportsOnDeviceRecognition; }
- (BOOL)supportsOnDeviceRecognition { return _allowOnDevice && mine_host_asr_available(); }
- (void)setSupportsOnDeviceRecognition:(BOOL)value { _allowOnDevice = value; }
- (SFSpeechRecognitionTask *)mineTask:(SFSpeechRecognitionRequest *)request handler:(MineSpeechCallback)handler {
    NSURL *URL = [request isKindOfClass:SFSpeechURLRecognitionRequest.class]
        ? ((SFSpeechURLRecognitionRequest *)request).URL : nil;
    SFSpeechRecognitionTask *task = [[[SFSpeechRecognitionTask alloc] init] autorelease];
    [task mineStartWithURL:URL available:self.available queue:self.queue ?: NSOperationQueue.mainQueue handler:handler];
    return task;
}
- (SFSpeechRecognitionTask *)recognitionTaskWithRequest:(SFSpeechRecognitionRequest *)request
                                         resultHandler:(void (^)(SFSpeechRecognitionResult *, NSError *))handler {
    return [self mineTask:request handler:^(SFSpeechRecognitionTask *task, SFSpeechRecognitionResult *result, NSError *error) {
        (void)task;
        if (handler) handler(result, error);
    }];
}
- (SFSpeechRecognitionTask *)recognitionTaskWithRequest:(SFSpeechRecognitionRequest *)request
                                              delegate:(id<SFSpeechRecognitionTaskDelegate>)delegate {
    __weak id<SFSpeechRecognitionTaskDelegate> weakDelegate = delegate;
    return [self mineTask:request handler:^(SFSpeechRecognitionTask *task, SFSpeechRecognitionResult *result, NSError *error) {
        id<SFSpeechRecognitionTaskDelegate> current = weakDelegate;
        if (task.cancelled) {
            if ([current respondsToSelector:@selector(speechRecognitionTaskWasCancelled:)])
                [current speechRecognitionTaskWasCancelled:task];
            return;
        }
        if (result) {
            if ([current respondsToSelector:@selector(speechRecognitionTaskFinishedReadingAudio:)])
                [current speechRecognitionTaskFinishedReadingAudio:task];
            if ([current respondsToSelector:@selector(speechRecognitionTask:didFinishRecognition:)])
                [current speechRecognitionTask:task didFinishRecognition:result];
        }
        if ([current respondsToSelector:@selector(speechRecognitionTask:didFinishSuccessfully:)])
            [current speechRecognitionTask:task didFinishSuccessfully:result != nil && error == nil];
    }];
}
- (void)dealloc { [_locale release]; [_queue release]; [super dealloc]; }
@end
