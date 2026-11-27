/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#include <dispatch/dispatch.h>

AVCaptionSettingsKey const AVCaptionMediaTypeKey=@"AVCaptionMediaTypeKey";
AVCaptionSettingsKey const AVCaptionMediaSubTypeKey=@"AVCaptionMediaSubTypeKey";
AVCaptionSettingsKey const AVCaptionTimeCodeFrameDurationKey=@"AVCaptionTimeCodeFrameDurationKey";
AVCaptionSettingsKey const AVCaptionUseDropFrameTimeCodeKey=@"AVCaptionUseDropFrameTimeCodeKey";
AVCaptionConversionAdjustmentType const AVCaptionConversionAdjustmentTypeTimeRange=@"AVCaptionConversionAdjustmentTypeTimeRange";
AVCaptionConversionWarningType const AVCaptionConversionWarningTypeExcessMediaData=@"AVCaptionConversionWarningTypeExcessMediaData";

typedef enum { CaptionFormatUnknown,CaptionFormatCEA608,CaptionFormatTimedText } CaptionFormat;

static BOOL finiteTime(CMTime time) {
    return CMTIME_IS_VALID(time) && !(time.flags&kCMTimeFlags_ImpliedValueFlagsMask) && time.timescale>0;
}

static BOOL validRange(CMTimeRange range,BOOL allowInfiniteDuration) {
    CMTime duration=range.duration;
    return finiteTime(range.start) && !duration.epoch && ((finiteTime(duration) && duration.value>=0) ||
        (allowInfiniteDuration && (duration.flags&kCMTimeFlags_Valid) && (duration.flags&kCMTimeFlags_PositiveInfinity)));
}

static uint32_t mediaSubtype(id value) {
    if ([value isKindOfClass:NSNumber.class])return [value unsignedIntValue];
    if (![value isKindOfClass:NSString.class])return 0;
    NSData *bytes=[value dataUsingEncoding:NSISOLatin1StringEncoding];
    if (bytes.length!=4)return 0;
    const uint8_t *p=bytes.bytes;
    return ((uint32_t)p[0]<<24)|((uint32_t)p[1]<<16)|((uint32_t)p[2]<<8)|p[3];
}

static CaptionFormat captionFormat(NSDictionary *settings) {
    if (![settings isKindOfClass:NSDictionary.class])return CaptionFormatUnknown;
    id type=settings[AVCaptionMediaTypeKey];
    uint32_t subtype=mediaSubtype(settings[AVCaptionMediaSubTypeKey]);
    if ([type isEqual:AVMediaTypeClosedCaption] && (!subtype || subtype=='c608'))return CaptionFormatCEA608;
    if ([type isEqual:AVMediaTypeSubtitle] || [type isEqual:AVMediaTypeText]) {
        if (!subtype || subtype=='tx3g' || subtype=='text' || subtype=='stpp' || subtype=='wvtt' || subtype=='srt ' || subtype=='itt ')
            return CaptionFormatTimedText;
    }
    return CaptionFormatUnknown;
}

static CMTime captionFrame(NSDictionary *settings) {
    id value=settings[AVCaptionTimeCodeFrameDurationKey];
    CMTime frame=[value isKindOfClass:NSValue.class] ? [value CMTimeValue] : kCMTimeInvalid;
    return finiteTime(frame) && frame.value>0 && !frame.epoch ? frame : CMTimeMake(1001,30000);
}

/* A pop-on CEA-608 caption uses pairs of display characters and sends control
 * pairs for mode, row selection and display. Control pairs are transmitted twice. */
static CMTime captionDuration(AVCaption *caption,CMTime frame) {
    NSString *text=caption.text;
    NSUInteger pairs=6,characters=0;
    for (NSUInteger index=0;index<text.length;++index) {
        unichar character=[text characterAtIndex:index];
        if (character=='\r' || character=='\n') {
            if (character=='\r' && index+1<text.length && [text characterAtIndex:index+1]=='\n')++index;
            pairs+=(characters+1)/2+2;
            characters=0;
        } else if (character<0xdc00 || character>0xdfff) {
            ++characters;
        }
    }
    pairs+=(characters+1)/2;
    return pairs<=INT32_MAX ? CMTimeMultiply(frame,(int32_t)pairs) : kCMTimePositiveInfinity;
}

static CMTime alignTime(CMTime time,CMTime frame,BOOL roundUp) {
    if (!finiteTime(time))return kCMTimeInvalid;
    __int128 n=(__int128)time.value*frame.timescale,d=(__int128)time.timescale*frame.value;
    __int128 frames=n/d,remainder=n%d;
    if (roundUp && remainder>0)++frames;
    if (!roundUp && remainder<0)--frames;
    __int128 ticks=frames*frame.value;
    if (ticks>INT64_MAX || ticks<INT64_MIN)return kCMTimeInvalid;
    CMTime result=CMTimeMakeWithEpoch((int64_t)ticks,frame.timescale,time.epoch);
    if (remainder || (time.flags&kCMTimeFlags_HasBeenRounded))result.flags|=kCMTimeFlags_HasBeenRounded;
    return result;
}

@implementation AVCaptionFormatConformer {
    NSDictionary *_settings;
}
- (instancetype)initWithConversionSettings:(NSDictionary *)settings {
    if ((self=[super init]))_settings=[settings copy];
    return self;
}
- (void)dealloc {
    [_settings release];
    [super dealloc];
}
- (AVCaption *)conformedCaptionForCaption:(AVCaption *)caption error:(NSError **)error {
    if (error)*error=nil;
    CaptionFormat format=captionFormat(_settings);
    if (format==CaptionFormatUnknown || ![caption isKindOfClass:AVCaption.class] || !validRange(caption.timeRange,NO)) {
        if (error)*error=[NSError errorWithDomain:AVFoundationErrorDomain code:-11838
            userInfo:@{NSLocalizedDescriptionKey:@"The caption or its target format is unsupported."}];
        return nil;
    }
    if (format!=CaptionFormatCEA608)return [[caption copy] autorelease];

    AVMutableCaption *result=[caption mutableCopy];
    NSRange text=NSMakeRange(0,result.text.length);
    [result removeRubyInRange:text];
    [result removeTextCombineInRange:text];
    [result removeFontWeightInRange:text];
    result.animation=AVCaptionAnimationNone;
    if (_conformsCaptionsToTimeRange) {
        CMTime frame=captionFrame(_settings);
        CMTimeRange range=result.timeRange;
        CMTime start=alignTime(range.start,frame,NO);
        CMTime end=alignTime(CMTimeRangeGetEnd(range),frame,YES);
        if (finiteTime(start) && finiteTime(end)) {
            CMTime duration=CMTimeMaximum(CMTimeSubtract(end,start),captionDuration(result,frame));
            result.timeRange=CMTimeRangeMake(start,duration);
        }
    }
    AVCaption *snapshot=[result copy];
    [result release];
    return [snapshot autorelease];
}
@end

@implementation AVCaptionGroup
- (instancetype)initWithTimeRange:(CMTimeRange)timeRange {
    return [self initWithCaptions:@[] timeRange:timeRange];
}
- (instancetype)initWithCaptions:(NSArray<AVCaption *> *)captions timeRange:(CMTimeRange)timeRange {
    if (!(self=[super init]))return nil;
    if (![captions isKindOfClass:NSArray.class] || !validRange(timeRange,YES)) {
        [self release];
        return nil;
    }
    NSMutableArray *snapshot=[NSMutableArray arrayWithCapacity:captions.count];
    for (id item in captions) {
        if (![item isKindOfClass:AVCaption.class]) {
            [self release];
            return nil;
        }
        AVCaption *caption=[item copy];
        [snapshot addObject:caption];
        [caption release];
    }
    _captions=[snapshot copy];
    _timeRange=timeRange;
    return self;
}
- (void)dealloc { [_captions release];[super dealloc]; }
@end

@interface AVAssetReaderOutputCaptionAdaptor () {
    __weak id<AVAssetReaderCaptionValidationHandling> _validationDelegate;
}
@end

static uint16_t textU16(const uint8_t *p) { return (uint16_t)p[0]<<8|p[1]; }
static uint32_t textU32(const uint8_t *p) { return (uint32_t)textU16(p)<<16|textU16(p+2); }

static void applyStyles(AVMutableCaption *caption,const uint8_t *bytes,size_t length,NSMutableArray *unsupported) {
    if (length<2) { [unsupported addObject:@"styl"];return; }
    uint16_t count=textU16(bytes);
    if (count>(length-2)/12) { [unsupported addObject:@"styl"];return; }
    for (unsigned index=0;index<count;++index) {
        const uint8_t *style=bytes+2+index*12;
        unsigned start=textU16(style),end=textU16(style+2),flags=style[6];
        if (start>=end || end>caption.text.length) { [unsupported addObject:@"styl"];continue; }
        NSRange range=NSMakeRange(start,end-start);
        [caption setFontWeight:(flags&1) ? AVCaptionFontWeightBold : AVCaptionFontWeightNormal inRange:range];
        [caption setFontStyle:(flags&2) ? AVCaptionFontStyleItalic : AVCaptionFontStyleNormal inRange:range];
        [caption setDecoration:(flags&4) ? AVCaptionDecorationUnderline : AVCaptionDecorationNone inRange:range];
        CGColorRef color=CGColorCreateGenericRGB(style[8]/255.0,style[9]/255.0,style[10]/255.0,style[11]/255.0);
        if (color) { [caption setTextColor:color inRange:range];CGColorRelease(color); }
    }
}

static AVCaptionGroup *readCaptionGroup(CMSampleBufferRef sample,NSMutableArray *unsupported) {
    CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
    uint32_t subtype=CMFormatDescriptionGetMediaSubType(format);
    if (subtype!='tx3g' && subtype!='text')return nil;
    CMTimeRange time=CMTimeRangeMake(CMSampleBufferGetPresentationTimeStamp(sample),CMSampleBufferGetDuration(sample));
    CMBlockBufferRef data=CMSampleBufferGetDataBuffer(sample);
    size_t size=CMBlockBufferGetDataLength(data);
    uint8_t prefix[2];
    if (size<2 || CMBlockBufferCopyDataBytes(data,0,2,prefix))return nil;
    size_t length=textU16(prefix);
    if (length>size-2)return nil;
    if (!length)return [[[AVCaptionGroup alloc] initWithTimeRange:time] autorelease];
    NSMutableData *storage=[NSMutableData dataWithLength:size-2];
    uint8_t *bytes=storage.mutableBytes;
    if (CMBlockBufferCopyDataBytes(data,2,size-2,bytes))return nil;
    BOOL utf16=length>=2 && ((bytes[0]==0xfe && bytes[1]==0xff) || (bytes[0]==0xff && bytes[1]==0xfe));
    NSString *text=[[[NSString alloc] initWithBytes:bytes length:length encoding:utf16 ? NSUTF16StringEncoding : NSUTF8StringEncoding] autorelease];
    if (!text)return nil;
    AVMutableCaption *caption=[[[AVMutableCaption alloc] initWithText:text timeRange:time] autorelease];
    if (subtype=='tx3g') {
        size_t offset=length;
        while (offset+8<=storage.length) {
            uint32_t boxSize=textU32(bytes+offset),type=textU32(bytes+offset+4);
            if (boxSize<8 || boxSize>storage.length-offset) { [unsupported addObject:@"sample modifier"];break; }
            if (type=='styl') {
                applyStyles(caption,bytes+offset+8,boxSize-8,unsupported);
            } else {
                NSString *name=[[[NSString alloc] initWithBytes:bytes+offset+4 length:4 encoding:NSISOLatin1StringEncoding] autorelease];
                if (name)[unsupported addObject:name];
            }
            offset+=boxSize;
        }
    } else if (storage.length>length) {
        [unsupported addObject:@"QuickTime text formatting"];
    }
    return [[[AVCaptionGroup alloc] initWithCaptions:@[caption] timeRange:time] autorelease];
}

@implementation AVAssetReaderOutputCaptionAdaptor
@synthesize validationDelegate=_validationDelegate;
+ (instancetype)assetReaderOutputCaptionAdaptorWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)output {
    return [[[self alloc] initWithAssetReaderTrackOutput:output] autorelease];
}
- (instancetype)initWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)output {
    if (!(self=[super init]))return nil;
    if (![output isKindOfClass:AVAssetReaderTrackOutput.class] ||
        (![output.mediaType isEqual:AVMediaTypeSubtitle] && ![output.mediaType isEqual:AVMediaTypeText])) {
        [self release];
        return nil;
    }
    _assetReaderTrackOutput=[output retain];
    return self;
}
- (void)dealloc { [_assetReaderTrackOutput release];[super dealloc]; }
- (AVCaptionGroup *)nextCaptionGroup {
    CMSampleBufferRef sample=[_assetReaderTrackOutput copyNextSampleBuffer];
    if (!sample)return nil;
    NSMutableArray *unsupported=[NSMutableArray array];
    AVCaptionGroup *group=readCaptionGroup(sample,unsupported);
    CFRelease(sample);
    id<AVAssetReaderCaptionValidationHandling> delegate=_validationDelegate;
    if (unsupported.count && [delegate respondsToSelector:@selector(captionAdaptor:didVendCaption:skippingUnsupportedSourceSyntaxElements:)])
        for (AVCaption *caption in group.captions)
            [delegate captionAdaptor:self didVendCaption:caption skippingUnsupportedSourceSyntaxElements:unsupported];
    return group;
}
- (NSArray<AVCaption *> *)captionsNotPresentInPreviousGroupsInCaptionGroup:(AVCaptionGroup *)group {
    // This reader vends each timed-text cue in only one group.
    return group.captions ?: @[];
}
@end

@implementation AVCaptionConversionAdjustment
- (AVCaptionConversionAdjustmentType)adjustmentType { return nil; }
@end

@interface AVCaptionConversionTimeRangeAdjustment ()
- (instancetype)mineInitWithStartOffset:(CMTime)start durationOffset:(CMTime)duration;
@end
@implementation AVCaptionConversionTimeRangeAdjustment
- (instancetype)mineInitWithStartOffset:(CMTime)start durationOffset:(CMTime)duration {
    if ((self=[super init])) {
        _startTimeOffset=start;
        _durationOffset=duration;
    }
    return self;
}
- (AVCaptionConversionAdjustmentType)adjustmentType { return AVCaptionConversionAdjustmentTypeTimeRange; }
@end

@interface AVCaptionConversionWarning ()
- (instancetype)mineInitWithCaptionRange:(NSRange)range adjustment:(AVCaptionConversionAdjustment *)adjustment;
@end
@implementation AVCaptionConversionWarning
- (instancetype)mineInitWithCaptionRange:(NSRange)range adjustment:(AVCaptionConversionAdjustment *)adjustment {
    if ((self=[super init])) {
        _rangeOfCaptions=range;
        _adjustment=[adjustment retain];
    }
    return self;
}
- (void)dealloc { [_adjustment release];[super dealloc]; }
- (AVCaptionConversionWarningType)warningType { return AVCaptionConversionWarningTypeExcessMediaData; }
@end

@implementation AVCaptionConversionValidator {
    NSDictionary *_settings;
    NSMutableArray *_reported;
    AVCaptionConversionValidatorStatus _status;
    BOOL _working;
}
- (instancetype)initWithCaptions:(NSArray *)captions timeRange:(CMTimeRange)timeRange conversionSettings:(NSDictionary *)settings {
    if (!(self=[super init]))return nil;
    if (![captions isKindOfClass:NSArray.class] || !validRange(timeRange,YES) || captionFormat(settings)==CaptionFormatUnknown) {
        [self release];
        return nil;
    }
    NSMutableArray *snapshot=[NSMutableArray arrayWithCapacity:captions.count];
    for (id item in captions) {
        if (![item isKindOfClass:AVCaption.class]) {
            [self release];
            return nil;
        }
        AVCaption *caption=[item copy];
        [snapshot addObject:caption];
        [caption release];
    }
    _captions=[snapshot copy];
    _settings=[settings copy];
    _timeRange=timeRange;
    _reported=[NSMutableArray new];
    return self;
}
+ (instancetype)captionConversionValidatorWithCaptions:(NSArray *)captions timeRange:(CMTimeRange)timeRange conversionSettings:(NSDictionary *)settings {
    return [[[self alloc] initWithCaptions:captions timeRange:timeRange conversionSettings:settings] autorelease];
}
- (void)dealloc {
    [_captions release];
    [_settings release];
    [_reported release];
    [super dealloc];
}
- (NSArray *)warnings {
    @synchronized(self) { return [[_reported copy] autorelease]; }
}
- (AVCaptionConversionValidatorStatus)status {
    @synchronized(self) { return _status; }
}
- (void)stopValidating {
    @synchronized(self) {
        if (_status==AVCaptionConversionValidatorStatusValidating)_status=AVCaptionConversionValidatorStatusStopped;
    }
}
- (void)validateCaptionConversionWithWarningHandler:(void (^)(AVCaptionConversionWarning *))handler {
    @synchronized(self) {
        if (_working)return;
        _working=YES;
        _status=AVCaptionConversionValidatorStatusValidating;
        [_reported removeAllObjects];
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        @autoreleasepool {
            AVCaptionFormatConformer *conformer=[[[AVCaptionFormatConformer alloc] initWithConversionSettings:_settings] autorelease];
            conformer.conformsCaptionsToTimeRange=YES;
            CMTime timelineEnd=CMTimeRangeGetEnd(_timeRange);
            CMTime currentEnd=_timeRange.start;
            for (NSUInteger index=0;index<_captions.count;) {
                if (self.status!=AVCaptionConversionValidatorStatusValidating)break;
                AVCaption *caption=_captions[index];
                CMTimeRange original=caption.timeRange;
                AVCaption *adjusted=[conformer conformedCaptionForCaption:caption error:NULL];
                if (!adjusted) { ++index;continue; }
                CMTimeRange range=adjusted.timeRange;
                CMTime start=CMTimeMaximum(range.start,currentEnd);
                CMTime end=CMTimeAdd(start,range.duration);
                if (CMTimeCompare(end,timelineEnd)>0)end=timelineEnd;
                CMTime duration=CMTimeCompare(start,end)<0 ? CMTimeSubtract(end,start) : kCMTimeZero;
                currentEnd=CMTimeMaximum(currentEnd,end);
                if (CMTimeCompare(start,original.start) || CMTimeCompare(duration,original.duration)) {
                    AVCaptionConversionTimeRangeAdjustment *adjustment=[[AVCaptionConversionTimeRangeAdjustment alloc]
                        mineInitWithStartOffset:CMTimeSubtract(start,original.start)
                        durationOffset:CMTimeSubtract(duration,original.duration)];
                    AVCaptionConversionWarning *warning=[[[AVCaptionConversionWarning alloc]
                        mineInitWithCaptionRange:NSMakeRange(index,1) adjustment:adjustment] autorelease];
                    [adjustment release];
                    @synchronized(self) {
                        if (_status!=AVCaptionConversionValidatorStatusValidating)break;
                        [_reported addObject:warning];
                    }
                    if (handler)handler(warning);
                }
                ++index;
            }
            BOOL completed;
            @synchronized(self) {
                completed=_status==AVCaptionConversionValidatorStatusValidating;
                if (completed)_status=AVCaptionConversionValidatorStatusCompleted;
                _working=NO;
            }
            if (completed && handler)handler(nil);
        }
    });
}
@end
