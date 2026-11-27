/* SPDX-License-Identifier: MIT -- asynchronous Flite or eSpeak NG synthesis. */
#import <mine/speech_backend.h>
#include <math.h>
#include <signal.h>

@interface NSTask (MineSpeechTask)
- (BOOL)mineSignal:(int)signal;
@end

NSString *const NSVoiceIdentifier=@"VoiceIdentifier", *const NSVoiceName=@"VoiceName", *const NSVoiceLocaleIdentifier=@"VoiceLocaleIdentifier";
static NSString *engine(void) {
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    NSArray *directories=[(env[@"PATH"] ?: @"/usr/local/bin:/usr/bin:/bin") componentsSeparatedByString:@":"];
    for(NSString *program in @[@"espeak-ng",@"espeak",@"flite"])for(NSString *dir in directories) {
        if(!dir.isAbsolutePath)continue;
        NSString *path=[dir stringByAppendingPathComponent:program];
        if([NSFileManager.defaultManager isExecutableFileAtPath:path])return path;
    }
    return nil;
}
static BOOL flite(NSString *path){return [path.lastPathComponent isEqual:@"flite"];}
static NSArray *fields(NSString *line) {
    NSMutableArray *parts=[NSMutableArray array];
    for(NSString *word in [line componentsSeparatedByString:@" "])if(word.length)[parts addObject:word];
    return parts;
}
static NSDictionary *voices(NSString *path) {
    if(!path)return @{};
    static NSString *last;static NSDictionary *cache;
    @synchronized(NSSpeechSynthesizer.class) {
        if([path isEqual:last])return [[cache retain] autorelease];
        NSTask *task=[[[NSTask alloc] init] autorelease];task.launchPath=path;
        task.arguments=flite(path)?@[@"-lv"]:@[@"--voices"];NSPipe *pipe=[NSPipe pipe];task.standardOutput=pipe;
        if(![task launchAndReturnError:NULL])return @{};
        NSData *data=[pipe.fileHandleForReading readDataToEndOfFile];[task waitUntilExit];
        if(task.terminationStatus)return @{};
        NSString *text=[[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease];
        NSMutableDictionary *found=[NSMutableDictionary dictionary];
        for(NSString *line in [text componentsSeparatedByString:@"\n"]) {
            NSArray *tokens=fields(line);
            if(flite(path)) {
                if(![line hasPrefix:@"Voices available:"])continue;
                for(NSUInteger i=2;i<tokens.count;i++) {
                    NSString *name=tokens[i],*key=[@"org.festvox.flite." stringByAppendingString:name];
                    found[key]=@{NSVoiceIdentifier:key,NSVoiceName:name,NSVoiceLocaleIdentifier:@"en_US"};
                }
            } else if(tokens.count>=5 && [tokens[0] integerValue]>0) {
                NSString *lang=tokens[1],*name=tokens[3],*key=[@"org.espeak.voice." stringByAppendingString:tokens[4]];
                found[key]=@{NSVoiceIdentifier:key,NSVoiceName:name,NSVoiceLocaleIdentifier:lang,
                             @"MineVoiceGender":tokens[2],@"MineVoiceFile":tokens[4]};
            }
        }
        [last release];last=[path copy];[cache release];cache=[found copy];return [[cache retain] autorelease];
    }
}
static NSUInteger active;
@implementation NSSpeechSynthesizer {
    NSTask *_task;
    NSString *_voice;
    BOOL _cancelled, _speechPaused;
    float _pitchMultiplier;
}
+ (NSDictionary<NSString *, NSDictionary *> *)mineVoiceAttributes { return voices(engine()); }
+ (NSArray *)availableVoices { return [[voices(engine()) allKeys] sortedArrayUsingSelector:@selector(compare:)]; }
+ (NSString *)defaultVoice { return [self availableVoices].firstObject; }
+ (NSDictionary *)attributesForVoice:(NSString *)voice { return voice?voices(engine())[voice]:nil; }
+ (BOOL)isAnyApplicationSpeaking { @synchronized(NSSpeechSynthesizer.class){return active!=0;} }
- (instancetype)init {return [self initWithVoice:nil];}
- (instancetype)initWithVoice:(NSString *)voice {
    if((self=[super init])){_volume=1;_rate=175;_pitchMultiplier=1;if(voice && ![self setVoice:voice]){[self release];return nil;}_voice=_voice ?: [[NSSpeechSynthesizer defaultVoice] copy];}return self;
}
- (NSString *)voice {return _voice;}
- (BOOL)setVoice:(NSString *)name {
    name=name ?: NSSpeechSynthesizer.defaultVoice;
    if(![NSSpeechSynthesizer attributesForVoice:name])return NO;
    @synchronized(self){NSString *copy=[name copy];[_voice release];_voice=copy;}return YES;
}
- (BOOL)isSpeaking { @synchronized(self){return _task!=nil;} }
- (void)mineSetPitchMultiplier:(float)pitch {
    @synchronized(self) { _pitchMultiplier = pitch; }
}
- (BOOL)mineSetSpeechPaused:(BOOL)paused {
    @synchronized(self) {
        if (!_task || _cancelled || _speechPaused == paused || ![_task mineSignal:paused ? SIGSTOP : SIGCONT])
            return NO;
        _speechPaused = paused;
        return YES;
    }
}
- (BOOL)startSpeakingString:(NSString *)text { return [self startSpeakingString:text toURL:nil]; }
- (BOOL)startSpeakingString:(NSString *)text toURL:(NSURL *)url {
    NSString *path=engine();
    if(!path || ![text isKindOfClass:NSString.class] || !text.length || (url && !url.isFileURL))return NO;
    // Both providers produce RIFF/WAVE when saving audio.
    if(url && ![@[@"wav",@"wave"] containsObject:url.pathExtension.lowercaseString])return NO;
    NSArray *arguments;
    @synchronized(self) {
        if(_task || !isfinite(_rate) || _rate<=0 || !isfinite(_volume) || _volume<0 || _volume>1)return NO;
        NSDictionary *attributes=[NSSpeechSynthesizer attributesForVoice:_voice];if(!attributes)return NO;
        NSMutableArray *args=[NSMutableArray array];
        if(flite(path)) {
            [args addObjectsFromArray:@[@"-voice",attributes[NSVoiceName],@"-set",[NSString stringWithFormat:@"duration_stretch=%.6f",175.0/_rate],
                                       @"-set",[NSString stringWithFormat:@"voicing=%.6f",_volume],@"-f",@"/dev/stdin"]];
            if(url)[args addObjectsFromArray:@[@"-o",url.path]];
        } else {
            // eSpeak NG accepts the installed voice file it lists in its voice catalog.
            NSString *voice = [path.lastPathComponent isEqualToString:@"espeak-ng"]
                ? attributes[@"MineVoiceFile"] : attributes[NSVoiceLocaleIdentifier];
            [args addObjectsFromArray:@[@"-v",voice,@"-s",[@((int)round(_rate)) stringValue],
                                       @"-a",[@((int)round(100*_volume)) stringValue],@"--stdin"]];
            if (_pitchMultiplier != 1.0f) {
                float pitch = 50.0f + 50.0f * log2f(_pitchMultiplier);
                int adjustment = (int)roundf(fminf(99.0f, fmaxf(0.0f, pitch)));
                [args addObjectsFromArray:@[@"-p", [@(adjustment) stringValue]]];
            }
            if(url)[args addObjectsFromArray:@[@"-w",url.path]];
        }
        arguments=args;NSTask *task=[NSTask new];NSPipe *pipe=[NSPipe pipe];
        task.launchPath=path;task.arguments=arguments;task.standardInput=pipe;
        if(![task launchAndReturnError:NULL]){[task release];return NO;}
        _task=task;_cancelled=NO;_speechPaused=NO;
        @synchronized(NSSpeechSynthesizer.class){++active;}
        [NSThread detachNewThreadWithBlock:^{@autoreleasepool{
            @try { [pipe.fileHandleForWriting writeData:[text dataUsingEncoding:NSUTF8StringEncoding]]; }
            @catch(NSException *exception){(void)exception;}
            [pipe.fileHandleForWriting closeFile];[task waitUntilExit];
            BOOL finished;
            @synchronized(self){finished=!_cancelled && task.terminationStatus==0;[_task release];_task=nil;}
            @synchronized(NSSpeechSynthesizer.class){--active;}
            [NSRunLoop.mainRunLoop performInModes:@[NSRunLoopCommonModes] block:^{
                id<NSSpeechSynthesizerDelegate> d=self.delegate;
                if([d respondsToSelector:@selector(speechSynthesizer:didFinishSpeaking:)])[d speechSynthesizer:self didFinishSpeaking:finished];
            }];
        }}];
    }
    return YES;
}
- (void)stopSpeaking {
    @synchronized(self) {
        if (_task) {
            _cancelled = YES;
            [_task terminate];
            if (_speechPaused)
                [_task mineSignal:SIGCONT];
            _speechPaused = NO;
        }
    }
}
- (void)dealloc { [_voice release];[_task release];[super dealloc]; }
@end
