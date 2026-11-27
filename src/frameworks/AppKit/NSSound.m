/* SPDX-License-Identifier: MIT -- asynchronous PCM sound playback using Mine's
 * existing guest-thread/Pulse bridge. No Apple implementation is included. */
#import <AppKit/NSSound.h>
#import <Foundation/Foundation.h>
#import "MineSoundPCM.h"
#import "MineSoundTones.h"
#include <mine/sound_abi.h>
#include <mine/sound_file_abi.h>
#include <pthread.h>
#include <objc/runtime.h>

void NSBeep(void) {
    @autoreleasepool {
        // Honor a caller-configured alert asset. The fallback is an authored
        // tone, with an attack/release envelope, not a copied system sound.
        NSString *path=[[NSUserDefaults standardUserDefaults] stringForKey:@"com.apple.sound.beep.sound"];
        NSSound *sound=path.length?[[NSSound alloc]initWithContentsOfFile:path byReference:YES]:nil;
        if(!sound){
            enum { rate=48000,frames=5760 };
            unsigned char wave[44+frames*2]={0};
            memcpy(wave,"RIFF",4);memcpy(wave+8,"WAVEfmt ",8);memcpy(wave+36,"data",4);
            uint32_t fields[][2]={{4,sizeof(wave)-8},{16,16},{24,rate},{28,rate*2},{40,frames*2}};
            for(unsigned i=0;i<sizeof(fields)/sizeof(fields[0]);i++)for(unsigned b=0;b<4;b++)wave[fields[i][0]+b]=fields[i][1]>>(b*8);
            wave[20]=1;wave[22]=1;wave[32]=2;wave[34]=16;
            for(unsigned i=0;i<frames;i++){
                double envelope=fmin(1.,i/240.)*fmin(1.,(frames-i)/480.);
                uint16_t sample=(int16_t)(6553*envelope*sin(6.283185307179586*880*i/rate));
                wave[44+i*2]=sample;wave[45+i*2]=sample>>8;
            }
            sound=[[NSSound alloc]initWithData:[NSData dataWithBytes:wave length:sizeof(wave)]];
        }
        id volume=[[NSUserDefaults standardUserDefaults] objectForKey:@"com.apple.sound.beep.volume"];
        if([volume isKindOfClass:[NSNumber class]])sound.volume=[volume floatValue];
        [sound play];[sound release];
    }
}
static NSMutableDictionary *namedSounds;
enum { SoundIdle, SoundStarting, SoundPlaying, SoundPaused, SoundDraining };
enum { SoundSeek=1, SoundCork=2, SoundVolume=4, SoundDevice=8, SoundMapping=16 };
typedef struct {
    pthread_mutex_t lock,api;
    pthread_cond_t changed;
    uintptr_t stream;
    uint64_t cursor,submitted,origin,heard,seek,request,applied;
    uint64_t generation;
    uint32_t rate,channels,commands;
    double playbackRate;
    uint32_t routedChannels;
    int32_t route[MINE_SOUND_MAX_CHANNELS];
    struct mine_sound_layout layout;
    int status,active,stop,paused,desiredPaused,wrapped,started,result;
    float volume,gain;
    BOOL loops;
} MineSoundState;
@interface NSSound () {
    MineSoundState *_sound;
    NSData *_sourceData,*_pcm;
    NSURL *_sourceURL;
    NSSoundName _soundName;
    NSSoundPlaybackDeviceIdentifier _deviceIdentifier;
    NSArray *_channelMapping;
    __weak id<NSSoundDelegate> _delegate;
    uint64_t _frames;
    NSTimeInterval _duration;
    double _sampleRate;
    BOOL _byReference;
}
- (BOOL)mineLoadData:(NSData *)data;
- (BOOL)mineReloadReference;
- (BOOL)mineCorkLocked:(BOOL)pause;
- (void)mineRenderSound;
- (void)mineNotifyFinished:(BOOL)success;
- (void)mineFinishedSound:(NSNumber *)success;
@end
static void *soundWorker(void *object) {
    @autoreleasepool { [(NSSound *)object mineRenderSound]; }
    [(id)object release];return NULL;
}
static void interruptSound(MineSoundState *s) {
    if(s->stream)mine_sound_interrupt(s->stream);
    pthread_cond_broadcast(&s->changed);
}
static void heardSound(MineSoundState *s,uint64_t frames,uint64_t latency) {
    double rate=s->playbackRate>0?s->playbackRate:s->rate;
    double queued_d=rate>0?(latency*rate+999999.0)/1000000.0:0;
    uint64_t queued=queued_d<=0?0:queued_d>1e18?UINT64_MAX:(uint64_t)queued_d;
    uint64_t absolute=s->origin+(s->submitted>queued?s->submitted-queued:0);
    uint64_t heard=s->wrapped?absolute%frames:(absolute<frames?absolute:frames);
    if(s->wrapped||heard>s->heard)s->heard=heard;
}
static int openSoundStream(NSString *identifier,MineSoundState *s,uint32_t routedChannels,uintptr_t *stream) {
    return mine_sound_open_playback_uid(identifier.UTF8String, s->playbackRate,
                                        routedChannels ? NULL : &s->layout,
                                        routedChannels, stream);
}
@implementation NSSound
+ (BOOL)supportsSecureCoding { return YES; }
// Observed with owned WAVE data on native macOS: the sound representations
// contain a binary property-list dictionary holding the original container.
+ (NSArray *)soundUnfilteredPasteboardTypes { return @[NSSoundPboardType]; }
+ (NSArray *)readableTypesForPasteboard:(NSPasteboard *)pasteboard {
    return [@[NSPasteboardTypeSound,NSSoundPboardType] arrayByAddingObjectsFromArray:[self soundUnfilteredTypes]];
}
+ (NSPasteboardReadingOptions)readingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard { return NSPasteboardReadingAsData; }
- (instancetype)initWithPasteboardPropertyList:(id)value ofType:(NSPasteboardType)type {
    if(![[[self class] readableTypesForPasteboard:nil] containsObject:type]||![value isKindOfClass:[NSData class]]){[self release];return nil;}
    if([type isEqual:NSPasteboardTypeSound]||[type isEqual:NSSoundPboardType]) {
        id property=[NSPropertyListSerialization propertyListWithData:value options:0 format:NULL error:NULL];
        value=[property isKindOfClass:[NSDictionary class]]?[property objectForKey:@"NSData"]:nil;
        if(![value isKindOfClass:[NSData class]]){[self release];return nil;}
    }
    return [self initWithData:value];
}
- (instancetype)initWithPasteboard:(NSPasteboard *)pasteboard {
    for(NSString *type in [[self class] readableTypesForPasteboard:pasteboard]) {
        NSData *data=[pasteboard dataForType:type];
        if(!data)continue;
        NSSound *value=[[[self class] alloc] initWithPasteboardPropertyList:data ofType:type];
        if(value){[self release];return value;}
    }
    [self release];return nil;
}
+ (BOOL)canInitWithPasteboard:(NSPasteboard *)pasteboard {
    NSSound *value=[[self alloc] initWithPasteboard:pasteboard];BOOL result=value!=nil;[value release];return result;
}
- (BOOL)mineSimpleSoundLayout {
    const struct mine_sound_layout *l=&_sound->layout;
    return (l->channels==1&&l->positions[0]==MINE_SOUND_POSITION_MONO) ||
           (l->channels==2&&l->positions[0]==MINE_SOUND_POSITION_FRONT_LEFT&&l->positions[1]==MINE_SOUND_POSITION_FRONT_RIGHT);
}
- (NSArray *)writableTypesForPasteboard:(NSPasteboard *)pasteboard {
    @synchronized(self) {
        uint32_t overhead=[self mineSimpleSoundLayout]?48:72;
        if(!_sourceData)return @[];
        return _pcm&&_frames&&_sound->channels&&_sound->rate<=UINT32_MAX/_sound->channels/4&&_pcm.length<=UINT32_MAX-overhead?@[NSPasteboardTypeSound,NSSoundPboardType,@"com.microsoft.waveform-audio"]:@[NSPasteboardTypeSound,NSSoundPboardType];
    }
}
- (NSPasteboardWritingOptions)writingOptionsForType:(NSPasteboardType)type pasteboard:(NSPasteboard *)pasteboard { return 0; }
- (id)pasteboardPropertyListForType:(NSPasteboardType)type {
    @synchronized(self) {
        if([type isEqual:NSPasteboardTypeSound]||[type isEqual:NSSoundPboardType])
            return _sourceData?[NSPropertyListSerialization dataWithPropertyList:@{@"NSData":_sourceData} format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL]:nil;
        if(![type isEqual:@"com.microsoft.waveform-audio"]||![[self writableTypesForPasteboard:nil] containsObject:type])return nil;
        BOOL simple=[self mineSimpleSoundLayout];uint32_t channels=_sound->channels,order[MINE_SOUND_MAX_CHANNELS],mask=0;
        for(uint32_t i=0;i<channels;i++){order[i]=i;mask|=_sound->layout.positions[i];}
        if(!simple)for(uint32_t i=0;i<channels;i++)for(uint32_t j=i+1;j<channels;j++)
            if(_sound->layout.positions[order[j]]<_sound->layout.positions[order[i]]){uint32_t t=order[i];order[i]=order[j];order[j]=t;}
        NSUInteger size=_pcm.length,dataStart=simple?56:80;NSMutableData *data=[NSMutableData dataWithLength:dataStart+size];
        unsigned char *b=data.mutableBytes;memcpy(b,"RIFF",4);memcpy(b+8,"WAVEfmt ",8);
#define PB16(at,n) do { uint16_t v=(n);b[at]=v;b[(at)+1]=v>>8; } while(0)
#define PB32(at,n) do { uint32_t v=(n);b[at]=v;b[(at)+1]=v>>8;b[(at)+2]=v>>16;b[(at)+3]=v>>24; } while(0)
        PB32(4,dataStart+size-8);PB32(16,simple?16:40);PB16(20,simple?3:0xfffe);PB16(22,channels);PB32(24,_sound->rate);
        PB32(28,(uint64_t)_sound->rate*channels*4);PB16(32,channels*4);PB16(34,32);
        if(!simple){
            static const unsigned char floatingGUID[16]={3,0,0,0,0,0,0x10,0,0x80,0,0,0xaa,0,0x38,0x9b,0x71};
            PB16(36,22);PB16(38,32);PB32(40,mask);memcpy(b+44,floatingGUID,16);
        }
        NSUInteger fact=simple?36:60;memcpy(b+fact,"fact",4);PB32(fact+4,4);PB32(fact+8,_frames);
        memcpy(b+dataStart-8,"data",4);PB32(dataStart-4,size);
        const float *samples=_pcm.bytes;
        for(uint64_t frame=0;frame<_frames;frame++)for(uint32_t channel=0;channel<channels;channel++){
            uint32_t bits;memcpy(&bits,samples+frame*channels+order[channel],4);PB32(dataStart+(frame*channels+channel)*4,bits);
        }
#undef PB16
#undef PB32
        return data;
    }
}
- (void)writeToPasteboard:(NSPasteboard *)pasteboard {
    NSData *data=[self pasteboardPropertyListForType:NSPasteboardTypeSound];
    if(!data)return;
    NSArray *types=@[NSPasteboardTypeSound,NSSoundPboardType];
    if([pasteboard declareTypes:types owner:nil]<0)return;
    for(NSString *type in types)[pasteboard setData:data forType:type];
}

+ (NSArray *)soundUnfilteredTypes { return @[@"com.microsoft.waveform-audio",@"public.aiff-audio",@"public.aifc-audio",@"public.mp3",@"public.mp2",@"public.mpeg-4-audio",@"public.aac-audio",@"com.apple.m4a-audio",@"com.apple.coreaudio-format",@"public.au-audio",@"public.ulaw-audio",@"public.ac3-audio",@"org.xiph.flac",@"org.xiph.ogg-audio",@"org.xiph.ogg-vorbis"]; }
+ (NSArray *)soundUnfilteredFileTypes { return @[@"wav",@"wave",@"aiff",@"aif",@"aifc",@"mp3",@"mp2",@"m4a",@"mp4",@"aac",@"caf",@"au",@"snd",@"flac",@"ogg",@"oga",@"opus",@"ac3",@"amr",@"wma"]; }
+ (NSArray<NSSoundPlaybackDeviceIdentifier> *)devices {
    uint32_t count=0;if(mine_sound_devices(NULL,&count)||!count)return @[];
    NSMutableData *storage=[NSMutableData dataWithLength:count*sizeof(uint32_t)];if(!storage)return @[];
    uint32_t *ids=storage.mutableBytes;if(mine_sound_devices(ids,&count))return @[];
    NSMutableArray *result=[NSMutableArray arrayWithCapacity:count];
    for(uint32_t i=0;i<count;i++){
        uint32_t bytes=0;if(mine_sound_device_uid(ids[i],NULL,&bytes)||bytes<2)continue;
        NSMutableData *uid=[NSMutableData dataWithLength:bytes];if(!uid)continue;
        if(mine_sound_device_uid(ids[i],uid.mutableBytes,&bytes))continue;
        NSString *value=[[NSString alloc] initWithUTF8String:uid.mutableBytes];if(value)[result addObject:value];[value release];
    }
    return result;
}
+ (NSArray *)mineCandidateSoundPaths:(NSString *)name {
    NSMutableArray *paths=[NSMutableArray array];
    NSString *bundle=[[NSBundle mainBundle] pathForSoundResource:name];
    if(bundle)[paths addObject:bundle];
    NSString *extension=name.pathExtension;
    NSArray *directories=@[[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Sounds"],@"/Library/Sounds",@"/Network/Library/Sounds",@"/System/Library/Sounds"];
    for(NSString *directory in directories){
        if(extension.length)[paths addObject:[directory stringByAppendingPathComponent:name]];
        else for(NSString *type in [self soundUnfilteredFileTypes])[paths addObject:[directory stringByAppendingPathComponent:[name stringByAppendingPathExtension:type]]];
    }
    return paths;
}
+ (NSData *)mineBuiltinNamedSoundData:(NSString *)name {
    NSArray *candidates=name.pathExtension.length?@[name,name.stringByDeletingPathExtension]:@[name];
    for(NSString *candidate in candidates){
        unsigned char *bytes=NULL;size_t length=0;
        if(!mineSoundToneForName(candidate.UTF8String,&bytes,&length))continue;
        NSData *data=[[NSData alloc] initWithBytesNoCopy:bytes length:length freeWhenDone:YES];
        if(data)return [data autorelease];
        free(bytes);
    }
    return nil;
}
+ (BOOL)canPlayName:(NSSoundName)name {
    if(![name isKindOfClass:[NSString class]]||!name.length)return NO;
    @synchronized([NSSound class]) {
        if ([namedSounds objectForKey:name]) return YES;
    }
    if(mineSoundToneExists(name.UTF8String))return YES;
    if(name.pathExtension.length&&mineSoundToneExists(name.stringByDeletingPathExtension.UTF8String))return YES;
    NSFileManager *manager=[NSFileManager defaultManager];
    for(NSString *path in [self mineCandidateSoundPaths:name])
        if([manager fileExistsAtPath:path])return YES;
    return NO;
}
+ (NSSound *)soundNamed:(NSSoundName)name {
    if(![name isKindOfClass:[NSString class]]||!name.length)return nil;
    @synchronized([NSSound class]) {
        NSSound *cached=[namedSounds objectForKey:name];
        if(cached)return [[cached retain] autorelease];
    }
    NSSound *value = nil;
    for (NSString *path in [self mineCandidateSoundPaths:name]) {
        value = [[[self alloc] initWithContentsOfFile:path byReference:YES] autorelease];
        if (value) break;
    }
    if (!value) {
        NSData *tone=[self mineBuiltinNamedSoundData:name];
        if (tone) value = [[[self alloc] initWithData:tone] autorelease];
    }
    @synchronized([NSSound class]) {
        NSSound *cached = [namedSounds objectForKey:name];
        if (cached) return [[cached retain] autorelease];
        if ([value setName:name]) return value;
    }
    return nil;
}
- (instancetype)init {
    self=[super init];if(!self)return nil;
    MineSoundState *s=calloc(1,sizeof(*s));if(!s){[self release];return nil;}
    if(pthread_mutex_init(&s->lock,NULL)){free(s);[self release];return nil;}
    if(pthread_mutex_init(&s->api,NULL)){pthread_mutex_destroy(&s->lock);free(s);[self release];return nil;}
    if(pthread_cond_init(&s->changed,NULL)){pthread_mutex_destroy(&s->api);pthread_mutex_destroy(&s->lock);free(s);[self release];return nil;}
    s->volume=s->gain=1;_sound=s;return self;
}
// Decode one container into the object's playback fields. Returns NO when the
// bytes are not a supported sound, leaving the receiver unchanged and owning
// nothing. Used by both eager init and the byReference reload path.
- (BOOL)mineLoadData:(NSData *)data {
    if(![data isKindOfClass:[NSData class]])return NO;
    MineSoundPCM pcm;
    struct mine_sound_layout layout={.struct_size=sizeof(layout)};
    int pcmStatus=mineSoundDecodePCM(data.bytes,data.length,&pcm);
    NSTimeInterval sourceDuration=0;
    double sourceRate=0;
    NSData *samples=nil;
    if(pcmStatus==1){
        samples=[[NSData alloc] initWithBytesNoCopy:pcm.samples length:(NSUInteger)pcm.frames*pcm.channels*sizeof(float) freeWhenDone:YES];
        if(!samples||!mine_sound_default_layout(pcm.channels,&layout)){[samples release];return NO;}
    }else{
        if(pcmStatus<0)return NO;
        struct mine_sound_pcm decoded={.struct_size=sizeof(decoded)};
        int status=mine_sound_file_decode(data.bytes,data.length,&decoded);
        if(status||!decoded.owner||!decoded.samples||!decoded.frame_count||!decoded.sample_rate||decoded.channels<1||decoded.channels>MINE_SOUND_MAX_CHANNELS||decoded.frame_count>SIZE_MAX/decoded.channels/4){mine_sound_file_release(decoded.owner);return NO;}
        if((mine_sound_file_layout(decoded.owner,&layout)||layout.channels!=decoded.channels)&&!mine_sound_default_layout(decoded.channels,&layout)){mine_sound_file_release(decoded.owner);return NO;}
        BOOL finite=YES;for(uint64_t i=0;i<decoded.frame_count*decoded.channels;++i)if(!isfinite(decoded.samples[i])){finite=NO;break;}
        struct mine_sound_timing timing={.struct_size=sizeof(timing)};
        if(!finite||mine_sound_file_timing(decoded.owner,&timing)||!isfinite(timing.sample_rate)||timing.sample_rate<=0||!timing.frame_count){mine_sound_file_release(decoded.owner);return NO;}
        sourceDuration=(double)timing.frame_count/timing.sample_rate;
        sourceRate=timing.sample_rate;
        pcm.frames=decoded.frame_count;pcm.rate=decoded.sample_rate;pcm.channels=decoded.channels;
        // The decoder owns this immutable interleaved buffer. Copies of the
        // sound share its NSData and release the decoder at the last use.
        uintptr_t owner = decoded.owner;
        samples = [[NSData alloc] initWithBytesNoCopy:(void *)decoded.samples
                                               length:(NSUInteger)pcm.frames * pcm.channels * sizeof(float)
                                          deallocator:^(void *bytes, NSUInteger length) {
            mine_sound_file_release(owner);
        }];
        if (!samples) { mine_sound_file_release(owner); return NO; }
    }
    NSData *source=[data copy];
    if(!source){[samples release];return NO;}
    @synchronized(self) {
        pthread_mutex_lock(&_sound->lock);
        double position = _sampleRate > 0 && _sound->cursor < _frames
                        ? (double)_sound->cursor / _sampleRate : 0;
        [_sourceData release];_sourceData=source;
        [_pcm release];_pcm=samples;
        _frames=pcm.frames;
        _sampleRate=sourceRate>0?sourceRate:pcm.rate;
        _duration=sourceDuration>0?sourceDuration:(_sampleRate? (double)_frames/_sampleRate:0);
        _sound->rate=pcm.rate;_sound->channels=pcm.channels;_sound->layout=layout;_sound->playbackRate=_sampleRate;
        double frame = position * _sampleRate;
        _sound->cursor=_sound->heard=frame < (double)_frames ? (uint64_t)frame : _frames;
        // A replacement file can have fewer channels. Preserve the output layout
        // and silence mappings whose source channel has disappeared.
        NSMutableArray *adjusted = nil;
        for (uint32_t i = 0; i < _sound->routedChannels; ++i) {
            if (_sound->route[i] < (int32_t)pcm.channels) continue;
            if (!adjusted) adjusted = [_channelMapping mutableCopy];
            _sound->route[i] = -1;
            [adjusted replaceObjectAtIndex:i withObject:@(-1)];
        }
        if (adjusted) {
            [_channelMapping release];
            _channelMapping = [adjusted copy];
            [adjusted release];
        }
        pthread_mutex_unlock(&_sound->lock);
    }
    return YES;
}
// Verify the reference at the start of a new playback. The decoded PCM and
// any seek position remain valid when the file contents are unchanged.
- (BOOL)mineReloadReference {
    NSData *data = [NSData dataWithContentsOfURL:_sourceURL];
    if (!data) return NO;
    if ([_sourceData isEqualToData:data]) return YES;
    return [self mineLoadData:data];
}
- (instancetype)initWithData:(NSData *)data {
    if(![data isKindOfClass:[NSData class]]){[self release];return nil;}
    self=[self init];if(!self)return nil;
    if(![self mineLoadData:data]){[self release];return nil;}
    return self;
}
- (instancetype)initWithContentsOfFile:(NSString *)path byReference:(BOOL)reference {
    if(![path isKindOfClass:[NSString class]]||!path.length){[self release];return nil;}
    return [self initWithContentsOfURL:[NSURL fileURLWithPath:path] byReference:reference];
}
- (instancetype)initWithContentsOfFile:(NSString *)path {
    return [self initWithContentsOfFile:path byReference:YES];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
    return [self initWithContentsOfURL:url byReference:YES];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url byReference:(BOOL)reference {
    if(![url isKindOfClass:[NSURL class]]){[self release];return nil;}
    NSData *data=[NSData dataWithContentsOfURL:url];if(!data){[self release];return nil;}
    self=[self initWithData:data];if(self){_sourceURL=[url copy];_byReference=reference;}return self;
}
- (void)dealloc {
    if(_soundName)@synchronized([NSSound class]){if([namedSounds objectForKey:_soundName]==self)[namedSounds removeObjectForKey:_soundName];}
    [_channelMapping release];[_deviceIdentifier release];[_soundName release];[_sourceData release];[_sourceURL release];[_pcm release];
    if(_sound){pthread_cond_destroy(&_sound->changed);pthread_mutex_destroy(&_sound->api);pthread_mutex_destroy(&_sound->lock);free(_sound);}
    [super dealloc];
}
- (NSSoundName)name { @synchronized([NSSound class]){return [[_soundName retain] autorelease];} }
- (BOOL)setName:(NSSoundName)name {
    if(name&&(![name isKindOfClass:[NSString class]]||!name.length))return NO;
    @synchronized([NSSound class]) {
        NSSound *entry=name?[namedSounds objectForKey:name]:nil;
        if(entry&&entry!=self)return NO;
        if([name isEqual:_soundName]||(!name&&!_soundName))return YES;
        if(_soundName)[namedSounds removeObjectForKey:_soundName];
        [_soundName release];_soundName=[name copy];
        if(name){if(!namedSounds)namedSounds=[NSMutableDictionary new];[namedSounds setObject:self forKey:name];}
    }
    return YES;
}
- (id<NSSoundDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSSoundDelegate>)value { _delegate=value; }
- (NSArray *)channelMapping {
    pthread_mutex_lock(&_sound->lock);id value=[_channelMapping retain];pthread_mutex_unlock(&_sound->lock);return [value autorelease];
}
- (void)setChannelMapping:(NSArray *)mapping {
    uint32_t channels=0;int32_t route[MINE_SOUND_MAX_CHANNELS]={0};
    if(mapping){
        if(![mapping isKindOfClass:[NSArray class]]||!mapping.count||mapping.count>MINE_SOUND_MAX_CHANNELS)
            [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Expected a nonempty audio channel map" userInfo:nil] raise];
        channels=(uint32_t)mapping.count;
        for(uint32_t i=0;i<channels;i++){
            id entry=[mapping objectAtIndex:i];double value=[entry isKindOfClass:[NSNumber class]]?[entry doubleValue]:NAN;
            if(!isfinite(value)||value<-1||value>=MINE_SOUND_MAX_CHANNELS||floor(value)!=value)
                [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Audio channel index is outside the source" userInfo:nil] raise];
            route[i]=(int32_t)value;
        }
    }
    NSArray *copy=[mapping copy];MineSoundState *s=_sound;
    pthread_mutex_lock(&s->api);pthread_mutex_lock(&s->lock);
    for (uint32_t i = 0; i < channels; ++i) {
        if (route[i] < (int32_t)s->channels) continue;
        pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);
        [copy release];
        [[NSException exceptionWithName:NSInvalidArgumentException reason:@"Audio channel index is outside the source" userInfo:nil] raise];
        return;
    }
    [_channelMapping release];_channelMapping=copy;s->routedChannels=channels;memcpy(s->route,route,sizeof(route));
    if(s->active){uint64_t request=++s->request;s->commands|=SoundMapping;interruptSound(s);[self mineWaitCommand:request];}
    pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);
}
- (NSSoundPlaybackDeviceIdentifier)playbackDeviceIdentifier {
    pthread_mutex_lock(&_sound->lock);id value=[_deviceIdentifier retain];pthread_mutex_unlock(&_sound->lock);return [value autorelease];
}
- (void)setPlaybackDeviceIdentifier:(NSSoundPlaybackDeviceIdentifier)value {
    if(value&&![value isKindOfClass:[NSString class]])[[NSException exceptionWithName:NSInvalidArgumentException reason:@"Expected sound device identifier string" userInfo:nil] raise];
    NSString *copy=[value copy];MineSoundState *s=_sound;pthread_mutex_lock(&s->api);pthread_mutex_lock(&s->lock);
    [_deviceIdentifier release];_deviceIdentifier=copy;
    if(s->active&&s->status!=SoundStarting){uint64_t request=++s->request;s->commands|=SoundDevice;interruptSound(s);[self mineWaitCommand:request];}
    pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);
}
- (NSURL *)url { return [[_sourceURL retain] autorelease]; }
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically {
    @synchronized(self) {
        if(![path isKindOfClass:[NSString class]]||!path.length)return NO;
        NSData *data=_sourceData;
        if(!data)data=[self pasteboardPropertyListForType:@"com.microsoft.waveform-audio"];
        return [data writeToFile:path atomically:atomically];
    }
}
- (NSTimeInterval)duration {
    pthread_mutex_lock(&_sound->lock);
    NSTimeInterval duration = _duration;
    pthread_mutex_unlock(&_sound->lock);
    return duration;
}
- (BOOL)isPlaying { MineSoundState *s=_sound;pthread_mutex_lock(&s->lock);BOOL result=s->status==SoundStarting||s->status==SoundPlaying||s->status==SoundDraining;pthread_mutex_unlock(&s->lock);return result; }
- (BOOL)loops { MineSoundState *s=_sound;pthread_mutex_lock(&s->lock);BOOL value=s->loops;pthread_mutex_unlock(&s->lock);return value; }
- (void)setLoops:(BOOL)value {
    MineSoundState *s = _sound;
    pthread_mutex_lock(&s->lock);
    s->loops = value;
    if (value && s->status == SoundDraining) interruptSound(s);
    pthread_mutex_unlock(&s->lock);
}
- (float)volume { MineSoundState *s=_sound;pthread_mutex_lock(&s->lock);float value=s->volume;pthread_mutex_unlock(&s->lock);return value; }
- (NSTimeInterval)currentTime {
    MineSoundState *s=_sound;pthread_mutex_lock(&s->lock);
    double rate=_sampleRate>0?_sampleRate:s->rate;
    double value=s->heard>=_frames?_duration:(rate?fmin((double)s->heard/rate,_duration):0);
    pthread_mutex_unlock(&s->lock);return value;
}
- (BOOL)mineWaitCommand:(uint64_t)request {
    MineSoundState *s=_sound;
    while(s->active&&s->applied<request)pthread_cond_wait(&s->changed,&s->lock);
    return s->active&&s->applied>=request&&s->result;
}
- (void)setVolume:(float)value {
    if(value<0)value=0;
    else if(value>1)value=1;
    MineSoundState *s=_sound;
    pthread_mutex_lock(&s->api);
    pthread_mutex_lock(&s->lock);
    s->volume=value;
    // Cocoa preserves NaN on readback. Keep the previous finite mixer gain.
    if(!isnan(value)){
        s->gain=value;
        if(s->active&&s->status!=SoundStarting){
            uint64_t request=++s->request;
            s->commands|=SoundVolume;
            interruptSound(s);
            [self mineWaitCommand:request];
        }
    }
    pthread_mutex_unlock(&s->lock);
    pthread_mutex_unlock(&s->api);
}
- (void)setCurrentTime:(NSTimeInterval)value {
    if(isnan(value))return;
    MineSoundState *s=_sound;
    pthread_mutex_lock(&s->api);pthread_mutex_lock(&s->lock);
    double duration=_duration;if(value<0)value=0;if(value>duration)value=duration;
    double rate=_sampleRate>0?_sampleRate:s->rate;
    uint64_t frame=value==duration||rate<=0?_frames:(uint64_t)(value*rate);if(frame>_frames)frame=_frames;
    if(s->active&&s->status!=SoundStarting){uint64_t request=++s->request;s->seek=frame;s->commands|=SoundSeek;interruptSound(s);if(![self mineWaitCommand:request]&&!s->active)s->cursor=s->heard=frame;}
    else {s->cursor=s->heard=frame;}
    pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);
}
- (BOOL)play {
    MineSoundState *s=_sound;
    pthread_mutex_lock(&s->api);pthread_mutex_lock(&s->lock);
    if (s->active) {
        BOOL resumed = s->status == SoundPaused && [self mineCorkLocked:NO];
        pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);
        return resumed;
    }
    // 'api' serializes new starts and seeks. Reload only after the previous
    // writer has finished using its PCM, channel layout and frame count.
    pthread_mutex_unlock(&s->lock);
    BOOL loaded = !_byReference || [self mineReloadReference];
    pthread_mutex_lock(&s->lock);
    if (!loaded || !_pcm || !_frames) {
        pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);
        [self mineNotifyFinished:NO];
        return NO;
    }
    if(s->cursor>=_frames)s->cursor=s->heard=0;
    ++s->generation;
    s->status=SoundStarting;s->active=1;s->stop=s->paused=s->desiredPaused=s->wrapped=s->started=s->result=0;s->commands=0;s->origin=s->cursor;s->submitted=0;
    pthread_t thread;pthread_attr_t attributes;pthread_attr_init(&attributes);pthread_attr_setdetachstate(&attributes,PTHREAD_CREATE_DETACHED);
    [self retain];int error=pthread_create(&thread,&attributes,soundWorker,self);pthread_attr_destroy(&attributes);
    if(error){
        [self release];s->active=0;s->status=SoundIdle;
        pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);
        [self mineNotifyFinished:NO];return NO;
    }
    while(s->status==SoundStarting)pthread_cond_wait(&s->changed,&s->lock);
    BOOL result=s->started;pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);return result;
}
- (BOOL)mineCorkLocked:(BOOL)pause {
    MineSoundState *s=_sound;
    if(!s->active||s->status==SoundStarting||s->paused==pause)return NO;
    uint64_t request=++s->request;s->desiredPaused=pause;s->commands|=SoundCork;interruptSound(s);
    return [self mineWaitCommand:request];
}
- (BOOL)minePause:(BOOL)pause {
    MineSoundState *s=_sound;pthread_mutex_lock(&s->api);pthread_mutex_lock(&s->lock);
    BOOL result=[self mineCorkLocked:pause];
    pthread_mutex_unlock(&s->lock);pthread_mutex_unlock(&s->api);return result;
}
- (BOOL)pause { return [self minePause:YES]; }
- (BOOL)resume { return [self minePause:NO]; }
- (BOOL)stop {
    MineSoundState *s=_sound;pthread_mutex_lock(&s->lock);
    if(!s->active){pthread_mutex_unlock(&s->lock);return YES;}
    uint64_t generation = s->generation;
    s->stop=1;if(s->stream)mine_sound_cancel(s->stream);pthread_cond_broadcast(&s->changed);
    while(s->active && s->generation == generation)pthread_cond_wait(&s->changed,&s->lock);
    pthread_mutex_unlock(&s->lock);return YES;
}
- (void)mineRenderSound {
    MineSoundState *s=_sound;uintptr_t stream=0;BOOL completed=NO;
    pthread_mutex_lock(&s->lock);NSString *initialDevice=[_deviceIdentifier retain];uint32_t routedChannels=s->routedChannels;pthread_mutex_unlock(&s->lock);
    int error=openSoundStream(initialDevice,s,routedChannels,&stream);[initialDevice release];
    pthread_mutex_lock(&s->lock);s->stream=stream;BOOL stopped=s->stop;float gain=s->gain;pthread_mutex_unlock(&s->lock);
    if(!error&&!stopped)error=mine_sound_control(stream,MINE_SOUND_STREAM_VOLUME,gain,NULL);
    pthread_mutex_lock(&s->lock);if(!error&&!s->stop){s->started=1;s->status=SoundPlaying;pthread_cond_broadcast(&s->changed);}pthread_mutex_unlock(&s->lock);
    while(!error&&!stopped){
        pthread_mutex_lock(&s->lock);stopped=s->stop;
        uint32_t commands=s->commands;s->commands=0;NSString *nextDevice=commands&(SoundDevice|SoundMapping)?[_deviceIdentifier retain]:nil;uint64_t request=s->request,seek=s->seek;BOOL paused=s->desiredPaused;gain=s->gain;
        routedChannels=s->routedChannels;int32_t route[MINE_SOUND_MAX_CHANNELS];memcpy(route,s->route,sizeof(route));
        if(stream&&!stopped)error=mine_sound_control(stream,MINE_SOUND_ACK_INTERRUPT,0,NULL);
        pthread_mutex_unlock(&s->lock);if(stopped||error){[nextDevice release];break;}
        BOOL reopen=(commands&SoundMapping)||((commands&SoundDevice)&&routedChannels);
        if(reopen){
            uint64_t queued=0;BOOL timed=mine_sound_control(stream,MINE_SOUND_TIMING,0,&queued)==MINE_SOUND_OK;
            pthread_mutex_lock(&s->lock);
            if(timed)heardSound(s,_frames,queued);
            s->stream=0;s->cursor=s->origin=s->heard;s->submitted=0;s->wrapped=0;
            pthread_mutex_unlock(&s->lock);
            mine_sound_close(stream);stream=0;
            error=openSoundStream(nextDevice,s,routedChannels,&stream);
            pthread_mutex_lock(&s->lock);s->stream=stream;stopped=s->stop;pthread_mutex_unlock(&s->lock);
            if(stopped&&stream)mine_sound_cancel(stream);
            if(!error)error=mine_sound_control(stream,MINE_SOUND_STREAM_VOLUME,gain,NULL);
            if(!error)error=mine_sound_control(stream,MINE_SOUND_CORK,paused,NULL);
        }
        if(!error&&(commands&SoundSeek))error=mine_sound_control(stream,MINE_SOUND_FLUSH,0,NULL);
        if(!error&&!reopen&&(commands&SoundDevice))error=mine_sound_move(stream,nextDevice.UTF8String);[nextDevice release];
        if(!error&&(commands&SoundVolume))error=mine_sound_control(stream,MINE_SOUND_STREAM_VOLUME,gain,NULL);
        if(!error&&(commands&SoundCork))error=mine_sound_control(stream,MINE_SOUND_CORK,paused,NULL);
        uint64_t latency=0;BOOL timed=NO;
        if(!error&&(commands&SoundCork))timed=mine_sound_control(stream,MINE_SOUND_TIMING,0,&latency)==MINE_SOUND_OK;
        pthread_mutex_lock(&s->lock);
        if(!error&&(commands&SoundSeek)){s->cursor=s->heard=s->origin=seek;s->submitted=0;s->wrapped=0;}
        if(!error&&(commands&SoundCork)){s->paused=paused;s->status=paused?SoundPaused:SoundPlaying;if(timed)heardSound(s,_frames,latency);}
        if(commands){s->applied=request;s->result=!error;pthread_cond_broadcast(&s->changed);}
        while(!error&&s->paused&&!s->commands&&!s->stop)pthread_cond_wait(&s->changed,&s->lock);
        stopped=s->stop;
        BOOL pending=s->commands!=0;
        uint64_t cursor=s->cursor;
        if (!stopped && !error && !pending && cursor == _frames) {
            if (s->loops) {
                cursor=s->cursor=0;
                s->wrapped=1;
                s->status=SoundPlaying;
            } else {
                s->status=SoundDraining;
            }
        }
        pthread_mutex_unlock(&s->lock);
        if(stopped||error)break;if(pending)continue;
        if(cursor==_frames){
            error=mine_sound_control(stream,MINE_SOUND_DRAIN,0,NULL);
            if(error==MINE_SOUND_INTERRUPTED){error=0;continue;}
            pthread_mutex_lock(&s->lock);BOOL retry=s->commands||s->loops||s->stop;pthread_mutex_unlock(&s->lock);
            if(retry&&!error)continue;if(!error)completed=YES;break;
        }
        uint64_t frames=_frames-cursor;if(frames>512)frames=512;uint32_t accepted=0;
        const float *samples=(const float *)_pcm.bytes+cursor*s->channels;uint32_t outputChannels=routedChannels?routedChannels:s->channels;
        float routed[512*MINE_SOUND_MAX_CHANNELS];
        if(routedChannels){
            for(uint64_t frame=0;frame<frames;frame++)for(uint32_t channel=0;channel<routedChannels;channel++)
                routed[frame*routedChannels+channel]=route[channel]<0?0:samples[frame*s->channels+route[channel]];
            samples=routed;
        }
        error=mine_sound_write_partial(stream,samples,(uint32_t)frames*outputChannels*4,&accepted);
        BOOL gotLatency=mine_sound_latency(stream,&latency)==MINE_SOUND_OK;
        pthread_mutex_lock(&s->lock);s->cursor+=accepted/(outputChannels*4);s->submitted+=accepted/(outputChannels*4);if(gotLatency)heardSound(s,_frames,latency);pthread_mutex_unlock(&s->lock);
        if(error==MINE_SOUND_INTERRUPTED)error=0;
    }
    pthread_mutex_lock(&s->lock);s->stream=0;pthread_mutex_unlock(&s->lock);if(stream)mine_sound_close(stream);
    pthread_mutex_lock(&s->lock);stopped=s->stop;s->active=0;s->status=SoundIdle;s->paused=0;
    if(stopped)s->cursor=s->heard=0;else if(completed)s->heard=_frames;else if(error)s->cursor=s->heard;
    pthread_cond_broadcast(&s->changed);pthread_mutex_unlock(&s->lock);
    // Darwin notifies after any play() attempt that created a worker, including
    // a failed open. stop and a failed drain report NO; a natural end reports YES.
    // The callback stays on the main run loop even if playback ran on this worker.
    [self mineNotifyFinished:completed&&!stopped];
}
- (void)mineNotifyFinished:(BOOL)success {
    if(!_delegate)return;
    [[NSRunLoop mainRunLoop] performSelector:@selector(mineFinishedSound:) target:self argument:@(success) order:0 modes:@[NSRunLoopCommonModes]];
}
- (void)mineFinishedSound:(NSNumber *)success {
    id<NSSoundDelegate> delegate=[_delegate retain];
    @try { if([delegate respondsToSelector:@selector(sound:didFinishPlaying:)])[delegate sound:self didFinishPlaying:success.boolValue]; }
    @finally { [delegate release]; }
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    Class soundClass=[self class];
    BOOL sharesMedia=object_getClass(self)==[NSSound class];
    NSSound *value;
    NSArray *mapping;
    @synchronized(self) {
        value=sharesMedia||!_sourceData?[[soundClass alloc] init]:
                                               [[soundClass alloc] initWithData:_sourceData];
        if(!value)return nil;
        if(sharesMedia){
            value->_sourceData=[_sourceData retain];
            value->_pcm=[_pcm retain];
            value->_frames=_frames;
            value->_duration=_duration;
            value->_sampleRate=_sampleRate;
            value->_sound->rate=_sound->rate;
            value->_sound->playbackRate=_sound->playbackRate;
            value->_sound->channels=_sound->channels;
            value->_sound->layout=_sound->layout;
            pthread_mutex_lock(&_sound->lock);
            value->_sound->volume=_sound->volume;
            value->_sound->gain=_sound->gain;
            pthread_mutex_unlock(&_sound->lock);
        }else{
            value.volume=self.volume;
        }
        mapping = self.channelMapping;
    }
    value->_sourceURL=[_sourceURL copy];
    value->_byReference=_byReference;
    value.playbackDeviceIdentifier=self.playbackDeviceIdentifier;
    value.channelMapping=mapping;
    value.delegate=self.delegate;
    return value;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if(!coder.allowsKeyedCoding)[[NSException exceptionWithName:NSInvalidArgumentException reason:@"NSSound requires keyed coding" userInfo:nil] raise];
    if(_byReference&&_sourceURL)[coder encodeObject:_sourceURL forKey:@"NSUrl"];
    else {
        NSData *source;
        @synchronized(self) { source = [[_sourceData retain] autorelease]; }
        [coder encodeObject:source forKey:@"NSData"];
    }
    if([coder respondsToSelector:@selector(encodeConditionalObject:forKey:)])
        [coder encodeConditionalObject:_delegate forKey:@"NSDelegate"];
    else [coder encodeObject:nil forKey:@"NSDelegate"];
    NSString *device=self.playbackDeviceIdentifier;
    if(device)[coder encodeObject:device forKey:@"NSSoundPlaybackDeviceUID"];
    NSArray *mapping=self.channelMapping;
    if(mapping)[coder encodeObject:mapping forKey:@"NSSoundChannelMapping"];
    [coder encodeBool:self.loops forKey:@"NSSoundShouldLoop"];[coder encodeFloat:self.volume forKey:@"NSSoundVolume"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    @try {
    if(!coder.allowsKeyedCoding){[self release];return nil;}
    if([coder containsValueForKey:@"NSUrl"]) {
        id url=[coder decodeObjectOfClass:[NSURL class] forKey:@"NSUrl"];
        if(![url isKindOfClass:[NSURL class]]){[self release];return nil;}
        self=[self initWithContentsOfURL:url byReference:YES];
    } else if([coder containsValueForKey:@"NSData"]) {
        self=[self initWithData:[coder decodeObjectOfClass:[NSData class] forKey:@"NSData"]];
    } else {
        // Preserve readability of earlier Mine archives.
        BOOL reference=[coder decodeBoolForKey:@"NSSoundByReference"];
        id data=[coder decodeObjectOfClass:[NSData class] forKey:@"NSSoundData"];
        id location=[coder decodeObjectOfClass:[NSString class] forKey:@"NSSoundReference"];
        if(reference&&[location isKindOfClass:[NSString class]])self=[self initWithContentsOfURL:[NSURL URLWithString:location] byReference:YES];
        else self=[self initWithData:data];
    }
    if(self){
        NSString *deviceKey=[coder containsValueForKey:@"NSSoundPlaybackDeviceUID"]?@"NSSoundPlaybackDeviceUID":@"NSSoundDeviceIdentifier";
        id device=[coder decodeObjectOfClass:[NSString class] forKey:deviceKey];
        if(device&&![device isKindOfClass:[NSString class]]){[self release];return nil;}
        self.playbackDeviceIdentifier=device;
        self.delegate=[coder decodeObjectForKey:@"NSDelegate"];
        if([coder containsValueForKey:@"NSSoundVolume"])self.volume=[coder decodeFloatForKey:@"NSSoundVolume"];
        self.loops=[coder decodeBoolForKey:[coder containsValueForKey:@"NSSoundShouldLoop"]?@"NSSoundShouldLoop":@"NSSoundLoops"];
        id mapping=[coder decodeObjectForKey:@"NSSoundChannelMapping"];
        if(mapping){
            if(![mapping isKindOfClass:[NSArray class]]){[self release];return nil;}
            self.channelMapping=mapping;
        }
        // Earlier Mine archives included the registry name; keep those readable.
        id name=[coder decodeObjectOfClass:[NSString class] forKey:@"NSSoundName"];
        if(name&&(![name isKindOfClass:[NSString class]]||![self setName:name])){[self release];return nil;}
    }return self;
    } @catch(id exception) { [self release]; @throw; }
}
@end
@implementation NSBundle (NSSound)
- (NSString *)pathForSoundResource:(NSSoundName)name {
    if(![name isKindOfClass:[NSString class]]||!name.length)return nil;
    NSString *extension=name.pathExtension,*base=extension.length?name.stringByDeletingPathExtension:name;
    if(extension.length){
        NSString *path=[self pathForResource:base ofType:extension];
        if(path)return path;
    }
    for(NSString *type in [NSSound soundUnfilteredFileTypes]){
        NSString *path=[self pathForResource:base ofType:type];
        if(path)return path;
    }
    return nil;
}
@end
