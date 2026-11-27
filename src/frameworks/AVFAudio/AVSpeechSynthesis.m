/* SPDX-License-Identifier: MIT */
#import <AVFAudio/AVSpeechSynthesis.h>
#import <mine/speech_backend.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <objc/message.h>
#include <time.h>

const float AVSpeechUtteranceMinimumSpeechRate = 0.0f;
const float AVSpeechUtteranceDefaultSpeechRate = 0.5f;
const float AVSpeechUtteranceMaximumSpeechRate = 1.0f;

static NSString *speechLanguage(NSString *identifier) {
    NSString *locale = [NSLocale canonicalLocaleIdentifierFromString:identifier];
    return [[locale componentsSeparatedByString:@"@"].firstObject
        stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
}

@interface AVSpeechSynthesisVoice ()
- (instancetype)mineInitWithAttributes:(NSDictionary *)attributes;
@end

@implementation AVSpeechSynthesisVoice
+ (NSString *)currentLanguageCode {
    return [NSLocale preferredLanguages].firstObject ?: @"und";
}
+ (NSArray<AVSpeechSynthesisVoice *> *)speechVoices {
    NSDictionary *catalog = [NSSpeechSynthesizer mineVoiceAttributes];
    NSArray *identifiers = [catalog.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *voices = [NSMutableArray arrayWithCapacity:identifiers.count];
    for (NSString *identifier in identifiers) {
        AVSpeechSynthesisVoice *voice = [[self alloc] mineInitWithAttributes:catalog[identifier]];
        [voices addObject:voice];
        [voice release];
    }
    return [[voices copy] autorelease];
}
+ (AVSpeechSynthesisVoice *)voiceWithIdentifier:(NSString *)identifier {
    if (!identifier.length)
        return nil;
    NSDictionary *attributes = [NSSpeechSynthesizer mineVoiceAttributes][identifier];
    return attributes ? [[[self alloc] mineInitWithAttributes:attributes] autorelease] : nil;
}
+ (AVSpeechSynthesisVoice *)voiceWithLanguage:(NSString *)languageCode {
    NSString *language = speechLanguage(languageCode ?: self.currentLanguageCode).lowercaseString;
    if (!language.length)
        return nil;
    NSArray<AVSpeechSynthesisVoice *> *voices = self.speechVoices;
    for (AVSpeechSynthesisVoice *voice in voices) {
        if ([voice.language.lowercaseString isEqualToString:language])
            return voice;
    }
    if (languageCode && [language containsString:@"-"])
        return nil;
    NSString *primary = [language componentsSeparatedByString:@"-"].firstObject;
    NSString *prefix = [primary stringByAppendingString:@"-"];
    for (AVSpeechSynthesisVoice *voice in voices) {
        if ([voice.language.lowercaseString isEqualToString:primary] || [voice.language.lowercaseString hasPrefix:prefix])
            return voice;
    }
    return languageCode ? nil : voices.firstObject;
}
- (instancetype)mineInitWithAttributes:(NSDictionary *)attributes {
    if ((self = [super init])) {
        _identifier = [attributes[NSVoiceIdentifier] copy];
        _name = [attributes[NSVoiceName] copy];
        _language = [(speechLanguage(attributes[NSVoiceLocaleIdentifier]) ?: @"und") copy];
        NSString *gender = attributes[@"MineVoiceGender"];
        if ([gender hasSuffix:@"M"])
            _gender = AVSpeechSynthesisVoiceGenderMale;
        else if ([gender hasSuffix:@"F"])
            _gender = AVSpeechSynthesisVoiceGenderFemale;
    }
    return self;
}
- (AVSpeechSynthesisVoiceQuality)quality { return AVSpeechSynthesisVoiceQualityDefault; }
- (void)dealloc {
    [_identifier release];
    [_name release];
    [_language release];
    [super dealloc];
}
@end

static float speechParameter(float value, float minimum, float maximum, float fallback) {
    return isfinite(value) ? fminf(maximum, fmaxf(minimum, value)) : fallback;
}

@interface AVSpeechUtterance ()
- (BOOL)mineBeginQueueing;
- (void)mineEndQueueing;
@end

@implementation AVSpeechUtterance {
    BOOL _enqueued;
}
+ (instancetype)speechUtteranceWithString:(NSString *)string {
    return [[[self alloc] initWithString:string] autorelease];
}
+ (instancetype)speechUtteranceWithAttributedString:(NSAttributedString *)string {
    return [[[self alloc] initWithAttributedString:string] autorelease];
}
- (instancetype)init {
    return [self initWithString:@""];
}
- (instancetype)initWithString:(NSString *)string {
    return [self initWithAttributedString:[[[NSAttributedString alloc] initWithString:string] autorelease]];
}
- (instancetype)initWithAttributedString:(NSAttributedString *)string {
    if ((self = [super init])) {
        _attributedSpeechString = [string copy];
        _rate = AVSpeechUtteranceDefaultSpeechRate;
        _pitchMultiplier = 1.0f;
        _volume = 1.0f;
    }
    return self;
}
- (NSString *)speechString { return _attributedSpeechString.string; }
- (void)setRate:(float)rate {
    _rate = speechParameter(rate, AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceMaximumSpeechRate,
                            AVSpeechUtteranceDefaultSpeechRate);
}
- (void)setPitchMultiplier:(float)pitch {
    _pitchMultiplier = speechParameter(pitch, 0.5f, 2.0f, 1.0f);
}
- (void)setVolume:(float)volume {
    _volume = speechParameter(volume, 0.0f, 1.0f, 1.0f);
}
- (id)copyWithZone:(NSZone *)zone {
    AVSpeechUtterance *copy = [[[self class] allocWithZone:zone] initWithAttributedString:_attributedSpeechString];
    copy.voice = _voice;
    copy.rate = _rate;
    copy.pitchMultiplier = _pitchMultiplier;
    copy.volume = _volume;
    copy.preUtteranceDelay = _preUtteranceDelay;
    copy.postUtteranceDelay = _postUtteranceDelay;
    return copy;
}
- (BOOL)mineBeginQueueing {
    @synchronized(self) {
        if (_enqueued)
            return NO;
        _enqueued = YES;
        return YES;
    }
}
- (void)mineEndQueueing {
    @synchronized(self) { _enqueued = NO; }
}
- (void)dealloc {
    [_attributedSpeechString release];
    [_voice release];
    [super dealloc];
}
@end

@interface MineQueuedSpeechUtterance : NSObject {
@public
    AVSpeechUtterance *utterance;
    AVSpeechUtterance *settings;
}
@end
@implementation MineQueuedSpeechUtterance
- (void)dealloc {
    [utterance mineEndQueueing];
    [utterance release];
    [settings release];
    [super dealloc];
}
@end

static NSTimeInterval speechTime(void) {
    struct timespec now = {0};
    clock_gettime(CLOCK_MONOTONIC, &now);
    return now.tv_sec + now.tv_nsec / (double)NSEC_PER_SEC;
}

static NSTimeInterval speechDelay(NSTimeInterval seconds) {
    const NSTimeInterval maximum = (double)(INT64_MAX / 2) / NSEC_PER_SEC;
    return isfinite(seconds) ? fmin(maximum, fmax(0, seconds)) : 0;
}

@interface AVSpeechSynthesizer () <NSSpeechSynthesizerDelegate>
@end

@implementation AVSpeechSynthesizer {
    NSMutableArray<MineQueuedSpeechUtterance *> *_queue;
    MineQueuedSpeechUtterance *_current;
    NSSpeechSynthesizer *_backend;
    dispatch_source_t _timer;
    NSTimeInterval _startDeadline, _postDeadline, _pausedDelay;
    BOOL _paused, _stopping;
}
- (instancetype)init {
    if ((self = [super init])) {
        _queue = [[NSMutableArray alloc] init];
        _pausedDelay = -1;
    }
    return self;
}
- (BOOL)isSpeaking {
    @synchronized(self) { return (_current && !_stopping) || _queue.count != 0; }
}
- (BOOL)isPaused {
    @synchronized(self) { return _paused; }
}
- (void)mineNotifyDelegate:(SEL)event utterance:(AVSpeechUtterance *)utterance {
    __weak AVSpeechSynthesizer *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        AVSpeechSynthesizer *synthesizer = weakSelf;
        id<AVSpeechSynthesizerDelegate> delegate = synthesizer.delegate;
        if ([delegate respondsToSelector:event]) {
            void (*notify)(id, SEL, AVSpeechSynthesizer *, AVSpeechUtterance *) =
                (void *)objc_msgSend;
            notify(delegate, event, synthesizer, utterance);
        }
    });
}
- (void)mineArmTimerAfter:(NSTimeInterval)delay {
    if (!_timer) {
        _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        __weak AVSpeechSynthesizer *weakSelf = self;
        dispatch_source_set_event_handler(_timer, ^{ [weakSelf mineStartNext]; });
        dispatch_resume(_timer);
    }
    int64_t nanoseconds = (int64_t)ceil(speechDelay(delay) * NSEC_PER_SEC);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, nanoseconds), DISPATCH_TIME_FOREVER, 0);
}
- (void)mineStopTimer {
    _startDeadline = 0;
    if (_timer)
        dispatch_source_set_timer(_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
}
- (void)mineScheduleNext {
    if (_paused || _backend || _startDeadline || !_queue.count)
        return;
    NSTimeInterval now = speechTime();
    NSTimeInterval delay = _pausedDelay >= 0 ? _pausedDelay :
        fmax(0, _postDeadline - now) + speechDelay(_queue.firstObject->settings.preUtteranceDelay);
    _pausedDelay = -1;
    _startDeadline = now + delay;
    [self mineArmTimerAfter:delay];
}
- (void)mineStartNext {
    @synchronized(self) {
        if (!_startDeadline || _paused || _backend || !_queue.count)
            return;
        NSTimeInterval remaining = _startDeadline - speechTime();
        if (remaining > 0) {
            [self mineArmTimerAfter:remaining];
            return;
        }
        _startDeadline = _postDeadline = 0;
        _current = [_queue.firstObject retain];
        [_queue removeObjectAtIndex:0];
        AVSpeechUtterance *settings = _current->settings;
        NSString *voice = settings.voice.identifier ?: [AVSpeechSynthesisVoice voiceWithLanguage:nil].identifier;
        _backend = [[NSSpeechSynthesizer alloc] initWithVoice:voice];
        _backend.delegate = self;
        // Keep the AVFoundation midpoint at the provider's default words per minute.
        float rate = settings.rate;
        _backend.rate = rate <= 0.5f ? 80.0f + 190.0f * rate : 175.0f + 550.0f * (rate - 0.5f);
        _backend.volume = settings.volume;
        [_backend mineSetPitchMultiplier:settings.pitchMultiplier];
        if ([_backend startSpeakingString:settings.speechString]) {
            [self mineNotifyDelegate:@selector(speechSynthesizer:didStartSpeechUtterance:) utterance:_current->utterance];
            return;
        }
        [_backend release];
        _backend = nil;
        [_current release];
        _current = nil;
        [self mineScheduleNext];
    }
}
- (void)speakUtterance:(AVSpeechUtterance *)utterance {
    if (!utterance)
        return;
    MineQueuedSpeechUtterance *entry = [MineQueuedSpeechUtterance new];
    entry->settings = [utterance copy];
    if (![utterance mineBeginQueueing]) {
        [entry release];
        [NSException raise:NSInvalidArgumentException format:@"The utterance is already queued."];
        return;
    }
    entry->utterance = [utterance retain];
    @synchronized(self) {
        [_queue addObject:entry];
        [entry release];
        [self mineScheduleNext];
    }
}
- (BOOL)pauseSpeakingAtBoundary:(AVSpeechBoundary)boundary {
    @synchronized(self) {
        if (_paused || (_stopping && !_queue.count) || (!_backend && !_queue.count))
            return NO;
        if (_backend && !_stopping) {
            // The command-line providers do not report word offsets during playback.
            if (boundary != AVSpeechBoundaryImmediate || ![_backend mineSetSpeechPaused:YES])
                return NO;
            [self mineNotifyDelegate:@selector(speechSynthesizer:didPauseSpeechUtterance:) utterance:_current->utterance];
        } else if (_startDeadline) {
            _pausedDelay = fmax(0, _startDeadline - speechTime());
            [self mineStopTimer];
        }
        _paused = YES;
        return YES;
    }
}
- (BOOL)continueSpeaking {
    @synchronized(self) {
        if (!_paused)
            return NO;
        if (_backend && !_stopping) {
            if (![_backend mineSetSpeechPaused:NO])
                return NO;
            [self mineNotifyDelegate:@selector(speechSynthesizer:didContinueSpeechUtterance:) utterance:_current->utterance];
        }
        _paused = NO;
        [self mineScheduleNext];
        return YES;
    }
}
- (BOOL)stopSpeakingAtBoundary:(AVSpeechBoundary)boundary {
    @synchronized(self) {
        BOOL active = _backend && !_stopping;
        if ((!active && !_queue.count) || (active && boundary != AVSpeechBoundaryImmediate))
            return NO;
        [_queue removeAllObjects];
        [self mineStopTimer];
        _pausedDelay = -1;
        _postDeadline = 0;
        _paused = NO;
        if (active) {
            _stopping = YES;
            [_backend stopSpeaking];
        }
        return YES;
    }
}
- (void)speechSynthesizer:(NSSpeechSynthesizer *)sender didFinishSpeaking:(BOOL)finished {
    @synchronized(self) {
        if (sender != _backend)
            return;
        if (_stopping) {
            [self mineNotifyDelegate:@selector(speechSynthesizer:didCancelSpeechUtterance:) utterance:_current->utterance];
        } else if (finished) {
            _postDeadline = speechTime() + speechDelay(_current->settings.postUtteranceDelay);
            [self mineNotifyDelegate:@selector(speechSynthesizer:didFinishSpeechUtterance:) utterance:_current->utterance];
        }
        _stopping = NO;
        if (!_queue.count)
            _paused = NO;
        _backend.delegate = nil;
        [_backend release];
        _backend = nil;
        [_current release];
        _current = nil;
        [self mineScheduleNext];
    }
}
- (void)dealloc {
    if (_timer) {
        dispatch_source_cancel(_timer);
        dispatch_release(_timer);
    }
    _backend.delegate = nil;
    [_backend stopSpeaking];
    [_backend release];
    [_current release];
    [_queue release];
    [super dealloc];
}
@end
