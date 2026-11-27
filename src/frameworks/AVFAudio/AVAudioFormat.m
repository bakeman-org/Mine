/* SPDX-License-Identifier: MIT -- original Mine PCM format and layout value objects. */
#import <AVFAudio/AVFAudio.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSData.h>
#import <Foundation/NSNull.h>
#include <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

NSString *const AVFormatIDKey=@"AVFormatIDKey", *const AVSampleRateKey=@"AVSampleRateKey",
 *const AVNumberOfChannelsKey=@"AVNumberOfChannelsKey", *const AVLinearPCMBitDepthKey=@"AVLinearPCMBitDepthKey",
 *const AVLinearPCMIsBigEndianKey=@"AVLinearPCMIsBigEndianKey", *const AVLinearPCMIsFloatKey=@"AVLinearPCMIsFloatKey",
 *const AVLinearPCMIsNonInterleaved=@"AVLinearPCMIsNonInterleaved", *const AVChannelLayoutKey=@"AVChannelLayoutKey";

static NSUInteger bytesHash(const void *bytes, size_t size) {
    const unsigned char *p=bytes; NSUInteger h=1469598103934665603ULL;
    for(size_t i=0;i<size;i++) h=(h^p[i])*1099511628211ULL;
    return h;
}
static size_t layoutSize(const AudioChannelLayout *l) {
    if(!l) return 0;
    size_t n=l->mChannelLayoutTag==kAudioChannelLayoutTag_UseChannelDescriptions?l->mNumberChannelDescriptions:0;
    if(n>(SIZE_MAX-offsetof(AudioChannelLayout,mChannelDescriptions))/sizeof(AudioChannelDescription))return 0;
    return offsetof(AudioChannelLayout,mChannelDescriptions)+n*sizeof(AudioChannelDescription);
}
static UInt32 layoutChannels(const AudioChannelLayout *l) {
    if(!l) return 0;
    if(l->mChannelLayoutTag==kAudioChannelLayoutTag_UseChannelDescriptions)return l->mNumberChannelDescriptions;
    if(l->mChannelLayoutTag==kAudioChannelLayoutTag_UseChannelBitmap)return __builtin_popcount(l->mChannelBitmap);
    return l->mChannelLayoutTag&0xffff;
}
@implementation AVAudioChannelLayout { AudioChannelLayout *_layout; size_t _size; }
- (instancetype)init { [self release];return nil; }
- (instancetype)initWithLayoutTag:(AudioChannelLayoutTag)tag {
    AudioChannelLayout l={0};l.mChannelLayoutTag=tag;
    if((tag>>16)<100 || !layoutChannels(&l)){[self release];return nil;}
    return [self initWithLayout:&l];
}
- (instancetype)initWithLayout:(const AudioChannelLayout *)l {
    if(!(self=[super init]))return nil;
    if(!l || !layoutChannels(l) || !(_size=layoutSize(l))){[self release];return nil;}
    _layout=calloc(1,_size);if(!_layout){[self release];return nil;}
    _layout->mChannelLayoutTag=l->mChannelLayoutTag;
    if(l->mChannelLayoutTag==kAudioChannelLayoutTag_UseChannelDescriptions){
        _layout->mNumberChannelDescriptions=l->mNumberChannelDescriptions;
        memcpy(_layout->mChannelDescriptions,l->mChannelDescriptions,_size-offsetof(AudioChannelLayout,mChannelDescriptions));
    }else if(l->mChannelLayoutTag==kAudioChannelLayoutTag_UseChannelBitmap)_layout->mChannelBitmap=l->mChannelBitmap;
    return self;
}
- (void)dealloc {free(_layout);[super dealloc];}
- (const AudioChannelLayout *)layout{return _layout;}
- (AudioChannelLayoutTag)layoutTag{return _layout->mChannelLayoutTag;}
- (AVAudioChannelCount)channelCount{return layoutChannels(_layout);}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self retain];}
- (BOOL)isEqual:(id)o{return o==self || ([o isKindOfClass:[AVAudioChannelLayout class]] &&
    _size==((AVAudioChannelLayout *)o)->_size && !memcmp(_layout,((AVAudioChannelLayout *)o)->_layout,_size));}
- (NSUInteger)hash{return bytesHash(_layout,_size);}
+ (BOOL)supportsSecureCoding{return YES;}
- (void)encodeWithCoder:(NSCoder *)c{[c encodeBytes:(const uint8_t *)_layout length:_size forKey:@"MineLayout1"];}
- (instancetype)initWithCoder:(NSCoder *)c{
    NSUInteger n=0;const uint8_t *b=[c decodeBytesForKey:@"MineLayout1" returnedLength:&n];
    if(!b || n<offsetof(AudioChannelLayout,mChannelDescriptions)){[self release];return nil;}
    const AudioChannelLayout *l=(const void *)b;
    if(layoutSize(l)!=n){[self release];return nil;}return [self initWithLayout:l];
}
@end

static AVAudioCommonFormat common(const AudioStreamBasicDescription *f) {
    if(f->mFormatID!=kAudioFormatLinearPCM || (f->mFormatFlags&kAudioFormatFlagIsBigEndian))return AVAudioOtherFormat;
    UInt32 flags=f->mFormatFlags;
    if(flags&~(kAudioFormatFlagIsFloat|kAudioFormatFlagIsSignedInteger|kAudioFormatFlagIsPacked|
               kAudioFormatFlagIsAlignedHigh|kAudioFormatFlagIsNonInterleaved))return AVAudioOtherFormat;
    if(flags&kAudioFormatFlagIsFloat){if(flags&kAudioFormatFlagIsSignedInteger)return AVAudioOtherFormat;
        return f->mBitsPerChannel==32?AVAudioPCMFormatFloat32:f->mBitsPerChannel==64?AVAudioPCMFormatFloat64:AVAudioOtherFormat;}
    if(!(flags&kAudioFormatFlagIsSignedInteger))return AVAudioOtherFormat;
    return f->mBitsPerChannel==16?AVAudioPCMFormatInt16:f->mBitsPerChannel==32?AVAudioPCMFormatInt32:AVAudioOtherFormat;
}
static BOOL defaultLayout(AVAudioChannelLayout *l,UInt32 channels) {
    return !l || (channels==1 && l.layoutTag==kAudioChannelLayoutTag_Mono) ||
                 (channels==2 && l.layoutTag==kAudioChannelLayoutTag_Stereo);
}
@interface AVAudioFormat ()
- (instancetype)mine_initASBD:(const AudioStreamBasicDescription *)f layout:(AVAudioChannelLayout *)l allowUnspecified:(BOOL)allow;
- (instancetype)mine_initWithCommonFormat:(AVAudioCommonFormat)t sampleRate:(double)r channels:(AVAudioChannelCount)c interleaved:(BOOL)i layout:(AVAudioChannelLayout *)l;
@end
@implementation AVAudioFormat { AudioStreamBasicDescription _asbd; AVAudioChannelLayout *_layout; AVAudioCommonFormat _common; }
- (instancetype)init {[self release];return nil;}
- (instancetype)initWithStreamDescription:(const AudioStreamBasicDescription *)f {
    return [self initWithStreamDescription:f channelLayout:nil];
}
- (instancetype)initWithStreamDescription:(const AudioStreamBasicDescription *)f channelLayout:(AVAudioChannelLayout *)l {
    return [self mine_initASBD:f layout:l allowUnspecified:NO];
}
- (instancetype)mine_initASBD:(const AudioStreamBasicDescription *)f layout:(AVAudioChannelLayout *)l allowUnspecified:(BOOL)allow {
    if(!(self=[super init]))return nil;
    if(!f || !isfinite(f->mSampleRate) || f->mSampleRate<=0 || !f->mChannelsPerFrame ||
       !(_common=common(f)) || (l && ![l isKindOfClass:[AVAudioChannelLayout class]]) ||
       (!allow && !l && f->mChannelsPerFrame>2) || (l && l.channelCount!=f->mChannelsPerFrame)){
        [self release];return nil;
    }
    _asbd=*f;UInt32 n=sizeof(_asbd);
    if(AudioFormatGetProperty(kAudioFormatProperty_FormatInfo,0,NULL,&n,&_asbd) ||
       (f->mFramesPerPacket && f->mFramesPerPacket!=_asbd.mFramesPerPacket) ||
       (f->mBytesPerPacket && f->mBytesPerPacket!=_asbd.mBytesPerPacket) ||
       (f->mBytesPerFrame && f->mBytesPerFrame!=_asbd.mBytesPerFrame)){
        [self release];return nil;
    }
    _asbd.mReserved=0;_layout=[l copy];return self;
}
- (instancetype)initWithCommonFormat:(AVAudioCommonFormat)type sampleRate:(double)rate channels:(AVAudioChannelCount)ch interleaved:(BOOL)i {
    return [self mine_initWithCommonFormat:type sampleRate:rate channels:ch interleaved:i layout:nil];
}
- (instancetype)initWithCommonFormat:(AVAudioCommonFormat)type sampleRate:(double)rate interleaved:(BOOL)i channelLayout:(AVAudioChannelLayout *)l {
    if(!l){[self release];return nil;}
    return [self mine_initWithCommonFormat:type sampleRate:rate channels:l.channelCount interleaved:i layout:l];
}
- (instancetype)mine_initWithCommonFormat:(AVAudioCommonFormat)type sampleRate:(double)rate channels:(AVAudioChannelCount)ch interleaved:(BOOL)i layout:(AVAudioChannelLayout *)l {
    AudioStreamBasicDescription f={0};f.mSampleRate=rate;f.mChannelsPerFrame=ch;f.mFormatID=kAudioFormatLinearPCM;
    f.mFormatFlags=kAudioFormatFlagIsPacked|(i?0:kAudioFormatFlagIsNonInterleaved);
    if(type==AVAudioPCMFormatFloat32 || type==AVAudioPCMFormatFloat64){f.mFormatFlags|=kAudioFormatFlagIsFloat;f.mBitsPerChannel=type==AVAudioPCMFormatFloat32?32:64;}
    else if(type==AVAudioPCMFormatInt16 || type==AVAudioPCMFormatInt32){f.mFormatFlags|=kAudioFormatFlagIsSignedInteger;f.mBitsPerChannel=type==AVAudioPCMFormatInt16?16:32;}
    else{[self release];return nil;}
    return [self mine_initASBD:&f layout:l allowUnspecified:YES];
}
- (instancetype)initStandardFormatWithSampleRate:(double)r channels:(AVAudioChannelCount)c{return [self initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:r channels:c interleaved:NO];}
- (instancetype)initStandardFormatWithSampleRate:(double)r channelLayout:(AVAudioChannelLayout *)l{return [self initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:r interleaved:NO channelLayout:l];}
- (instancetype)initWithSettings:(NSDictionary *)s {
    if(![s isKindOfClass:[NSDictionary class]]){[self release];return nil;}
    id fid=s[AVFormatIDKey],rate=s[AVSampleRateKey],channels=s[AVNumberOfChannelsKey],bits=s[AVLinearPCMBitDepthKey];
    for(id v in @[fid?:[NSNull null],rate?:[NSNull null],channels?:[NSNull null]])
        if(![v isKindOfClass:[NSNumber class]]){[self release];return nil;}
    double channelValue=[channels doubleValue];
    if([fid unsignedLongLongValue]!=kAudioFormatLinearPCM || [fid doubleValue]!=(double)kAudioFormatLinearPCM ||
       !isfinite(channelValue) || channelValue<1 || channelValue>UINT32_MAX || channelValue!=(double)(UInt32)channelValue){[self release];return nil;}
    for(NSString *k in @[AVLinearPCMBitDepthKey,AVLinearPCMIsFloatKey,AVLinearPCMIsBigEndianKey,AVLinearPCMIsNonInterleaved])
        if(s[k] && ![s[k] isKindOfClass:[NSNumber class]]){[self release];return nil;}
    double bitValue=bits?[bits doubleValue]:16;
    if(bitValue!=16 && bitValue!=32 && bitValue!=64){[self release];return nil;}
    BOOL floating=[s[AVLinearPCMIsFloatKey] boolValue];UInt32 b=(UInt32)bitValue;
    AudioStreamBasicDescription f={0};f.mFormatID=kAudioFormatLinearPCM;f.mSampleRate=[rate doubleValue];f.mChannelsPerFrame=[channels unsignedIntValue];f.mBitsPerChannel=b;
    f.mFormatFlags=kAudioFormatFlagIsPacked|(floating?kAudioFormatFlagIsFloat:kAudioFormatFlagIsSignedInteger)|
        ([s[AVLinearPCMIsNonInterleaved] boolValue]?kAudioFormatFlagIsNonInterleaved:0)|([s[AVLinearPCMIsBigEndianKey] boolValue]?kAudioFormatFlagIsBigEndian:0);
    AVAudioChannelLayout *l=nil;id data=s[AVChannelLayoutKey];
    if(data){
        if(![data isKindOfClass:[NSData class]] || [data length]<offsetof(AudioChannelLayout,mChannelDescriptions)){[self release];return nil;}
        const AudioChannelLayout *raw=[data bytes];
        if(layoutSize(raw)!=[data length]){[self release];return nil;}
        l=[[[AVAudioChannelLayout alloc]initWithLayout:raw]autorelease];
        if(!l){[self release];return nil;}
    }
    return [self mine_initASBD:&f layout:l allowUnspecified:YES];
}
- (void)dealloc{[_layout release];[super dealloc];}
- (const AudioStreamBasicDescription *)streamDescription{return &_asbd;}
- (AVAudioCommonFormat)commonFormat{return _common;}
- (AVAudioChannelCount)channelCount{return _asbd.mChannelsPerFrame;}
- (double)sampleRate{return _asbd.mSampleRate;}
- (BOOL)isInterleaved{return !(_asbd.mFormatFlags&kAudioFormatFlagIsNonInterleaved);}
- (BOOL)isStandard{return _common==AVAudioPCMFormatFloat32 && ![self isInterleaved];}
- (AVAudioChannelLayout *)channelLayout{return _layout;}
- (NSDictionary *)settings {
    NSMutableDictionary *s=[NSMutableDictionary dictionaryWithDictionary:@{AVFormatIDKey:@(_asbd.mFormatID),AVSampleRateKey:@(_asbd.mSampleRate),AVNumberOfChannelsKey:@(_asbd.mChannelsPerFrame),AVLinearPCMBitDepthKey:@(_asbd.mBitsPerChannel),AVLinearPCMIsFloatKey:@(!!(_asbd.mFormatFlags&kAudioFormatFlagIsFloat)),AVLinearPCMIsBigEndianKey:@NO,AVLinearPCMIsNonInterleaved:@(![self isInterleaved])}];
    if(_layout)s[AVChannelLayoutKey]=[NSData dataWithBytes:_layout.layout length:layoutSize(_layout.layout)];
    return [[s copy]autorelease];
}
- (id)copyWithZone:(NSZone *)z{(void)z;return [self retain];}
- (BOOL)isEqual:(id)o {
    if(o==self)return YES;if(![o isKindOfClass:[AVAudioFormat class]])return NO;AVAudioFormat *f=o;
    return self.sampleRate==f.sampleRate && _common==f.commonFormat && self.channelCount==f.channelCount &&
        (self.channelCount==1 || self.interleaved==f.interleaved) &&
        ((defaultLayout(_layout,self.channelCount)&&defaultLayout(f.channelLayout,f.channelCount)) || [_layout isEqual:f.channelLayout]);
}
- (NSUInteger)hash {
    uint64_t rate=0;memcpy(&rate,&_asbd.mSampleRate,sizeof(rate));
    return (NSUInteger)rate^(_common<<8)^((NSUInteger)self.channelCount<<16)^((self.channelCount>1 && self.interleaved)?0x80000000u:0)^
        (defaultLayout(_layout,self.channelCount)?0:_layout.hash);
}
+ (BOOL)supportsSecureCoding{return YES;}
- (void)encodeWithCoder:(NSCoder *)c{[c encodeObject:self.settings forKey:@"MinePCMSettings1"];}
- (instancetype)initWithCoder:(NSCoder *)c {
    NSSet *types=[NSSet setWithObjects:[NSDictionary class],[NSString class],[NSNumber class],[NSData class],nil];
    return [self initWithSettings:[c decodeObjectOfClasses:types forKey:@"MinePCMSettings1"]];
}
@end
