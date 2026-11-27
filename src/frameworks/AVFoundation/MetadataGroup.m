/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#import "MineMovieBox.h"
#import "MineAVMetadataInternal.h"
#include <stdlib.h>
#include <string.h>

static void invalidGroup(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}

@interface AVMetadataGroup () {
    NSArray *_items;
}
- (void)mineSetItems:(NSArray *)items;
@end

@implementation AVMetadataGroup
- (NSArray *)items { return _items ?: @[]; }
- (void)mineSetItems:(NSArray *)items {
    if (![items isKindOfClass:NSArray.class])invalidGroup(@"A metadata group requires an array of metadata items.");
    NSMutableArray *snapshot=[NSMutableArray arrayWithCapacity:items.count];
    for (AVMetadataItem *item in items) {
        if (![item isKindOfClass:AVMetadataItem.class])invalidGroup(@"A metadata group may only contain AVMetadataItem objects.");
        AVMetadataItem *copy=[item copy];
        [snapshot addObject:copy];[copy release];
    }
    NSArray *copy=[snapshot copy];
    [_items release];_items=copy;
}
- (void)dealloc { [_items release];[super dealloc]; }
@end

static NSString *stringBytes(const void *bytes,size_t length,NSStringEncoding encoding) {
    return [[[NSString alloc] initWithBytes:bytes length:length encoding:encoding] autorelease];
}

static NSString *boxedIdentifier(NSDictionary *spec) {
    NSString *identifier=spec[(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier];
    if (identifier)return identifier;
    uint32_t word=[spec[(id)kCMMetadataFormatDescriptionKey_Namespace] unsignedIntValue];
    uint8_t space[]={word>>24,word>>16,word>>8,word};
    size_t length=sizeof(space);
    while (length && (!space[length-1] || space[length-1]==' '))--length;
    NSString *namespace=stringBytes(space,length,NSASCIIStringEncoding);
    return [AVMetadataItem identifierForKey:spec[(id)kCMMetadataFormatDescriptionKey_Value] keySpace:namespace];
}

static CFStringRef metadataTypeForCode(uint32_t code) {
    switch (code) {
    case 1: return kCMMetadataBaseDataType_UTF8;
    case 2: return CFSTR("com.apple.metadata.datatype.UTF-16");
    case 13: return kCMMetadataBaseDataType_JPEG;
    case 14: return CFSTR("com.apple.metadata.datatype.PNG");
    case 23: return kCMMetadataBaseDataType_Float32;
    case 24: return kCMMetadataBaseDataType_Float64;
    case 65: return kCMMetadataBaseDataType_SInt8;
    case 66: return kCMMetadataBaseDataType_SInt16;
    case 67: return kCMMetadataBaseDataType_SInt32;
    case 74: return kCMMetadataBaseDataType_SInt64;
    case 75: return kCMMetadataBaseDataType_UInt8;
    case 76: return kCMMetadataBaseDataType_UInt16;
    case 77: return kCMMetadataBaseDataType_UInt32;
    case 78: return kCMMetadataBaseDataType_UInt64;
    default: return kCMMetadataBaseDataType_RawData;
    }
}

static NSString *boxedDataType(NSDictionary *spec) {
    NSString *type=spec[(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType];
    if (type)return type;
    NSData *data=spec[(id)kCMMetadataFormatDescriptionKey_DataType];
    if (![data isKindOfClass:NSData.class])return (id)kCMMetadataBaseDataType_RawData;
    uint32_t space=[spec[(id)kCMMetadataFormatDescriptionKey_DataTypeNamespace] unsignedIntValue];
    if (!space && data.length==4)return (id)metadataTypeForCode(big32(data.bytes));
    return stringBytes(data.bytes,data.length,NSUTF8StringEncoding) ?: (id)kCMMetadataBaseDataType_RawData;
}

static id boxedValue(const uint8_t *bytes,size_t length,NSString *type) {
    if ([type isEqual:(id)kCMMetadataBaseDataType_UTF8])return stringBytes(bytes,length,NSUTF8StringEncoding);
    if ([type isEqual:@"com.apple.metadata.datatype.UTF-16"])
        return stringBytes(bytes,length,NSUTF16BigEndianStringEncoding);
    if ([type isEqual:(id)kCMMetadataBaseDataType_Float32]) {
        if (length!=4)return nil;
        uint32_t word=big32(bytes);float value;
        memcpy(&value,&word,sizeof(value));
        return @(value);
    }
    if ([type isEqual:(id)kCMMetadataBaseDataType_Float64]) {
        if (length!=8)return nil;
        uint64_t word=big64(bytes);double value;
        memcpy(&value,&word,sizeof(value));
        return @(value);
    }
    const CFStringRef signedTypes[]={kCMMetadataBaseDataType_SInt8,kCMMetadataBaseDataType_SInt16,
        kCMMetadataBaseDataType_SInt32,kCMMetadataBaseDataType_SInt64};
    const CFStringRef unsignedTypes[]={kCMMetadataBaseDataType_UInt8,kCMMetadataBaseDataType_UInt16,
        kCMMetadataBaseDataType_UInt32,kCMMetadataBaseDataType_UInt64};
    for (unsigned width=0;width<4;++width) {
        BOOL signedValue=[type isEqual:(id)signedTypes[width]];
        if (!signedValue && ![type isEqual:(id)unsignedTypes[width]])continue;
        if (length!=(1u<<width))return nil;
        uint64_t word=0;
        for (unsigned index=0;index<length;++index)word=(word<<8)|bytes[index];
        if (!signedValue)return @(word);
        if (length<8 && (bytes[0]&128))word|=UINT64_MAX<<(length*8);
        return @((int64_t)word);
    }
    return [NSData dataWithBytes:bytes length:length];
}

static BOOL addBoxedSample(NSMutableArray *items,CMMetadataFormatDescriptionRef format,const uint8_t *bytes,
                           size_t length,CMSampleTimingInfo timing) {
    for (size_t position=0;position<length;) {
        MovieAtom atom;
        if (!movieAtomAt(bytes,position,length,&atom))return NO;
        position=atom.end;
        NSDictionary *spec=(id)CMMetadataFormatDescriptionGetKeyWithLocalID(format,atom.type);
        if (!spec)continue;
        NSString *identifier=boxedIdentifier(spec),*type=boxedDataType(spec);
        id value=boxedValue(bytes+atom.payload,atom.end-atom.payload,type);
        if (!identifier || !value)return NO;
        AVMutableMetadataItem *item=[AVMutableMetadataItem metadataItem];
        item.identifier=identifier;
        item.dataType=type;
        item.value=value;
        item.extendedLanguageTag=spec[(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag] ?:
            spec[(id)kCMMetadataFormatDescriptionKey_LanguageTag];
        item.time=timing.presentationTimeStamp;
        item.duration=timing.duration;
        [items addObject:item];
    }
    return YES;
}

@interface AVTimedMetadataGroup () {
    CMTimeRange _timeRange;
}
- (void)mineSetTimeRange:(CMTimeRange)range;
@end

@implementation AVTimedMetadataGroup
- (instancetype)initWithItems:(NSArray *)items timeRange:(CMTimeRange)range {
    if ((self=[super init])) { [self mineSetItems:items];[self mineSetTimeRange:range]; }
    return self;
}
- (instancetype)initWithSampleBuffer:(CMSampleBufferRef)sample {
    CMMetadataFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
    if (CMFormatDescriptionGetMediaType(format)!='meta' || CMFormatDescriptionGetMediaSubType(format)!=kCMMetadataFormatType_Boxed ||
        !CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtensionKey_MetadataKeyTable) || CMSampleBufferMakeDataReady(sample)) {
        [self release];return nil;
    }
    CMBlockBufferRef data=CMSampleBufferGetDataBuffer(sample);
    CMItemCount count=CMSampleBufferGetNumSamples(sample);
    NSMutableArray *items=[NSMutableArray array];
    CMTime start=kCMTimeInvalid,end=kCMTimeInvalid;
    size_t offset=0;
    for (CMItemCount index=0;index<count;++index) {
        size_t size=CMSampleBufferGetSampleSize(sample,index),available=0;
        char *bytes=NULL;
        CMSampleTimingInfo timing;
        if (CMSampleBufferGetSampleTimingInfo(sample,index,&timing)) { [self release];return nil; }
        if (size) {
            if (CMBlockBufferGetDataPointer(data,offset,&available,NULL,&bytes)) { [self release];return nil; }
            void *scratch=available<size ? malloc(size) : NULL;
            if (available<size && (!scratch || CMBlockBufferCopyDataBytes(data,offset,size,scratch))) {
                free(scratch);[self release];return nil;
            }
            BOOL parsed=addBoxedSample(items,format,scratch ?: bytes,size,timing);
            free(scratch);
            if (!parsed) { [self release];return nil; }
        }
        CMTime sampleEnd=CMTimeAdd(timing.presentationTimeStamp,timing.duration);
        if (!CMTIME_IS_VALID(start) || CMTimeCompare(timing.presentationTimeStamp,start)<0)start=timing.presentationTimeStamp;
        if (!CMTIME_IS_VALID(end) || CMTimeCompare(sampleEnd,end)>0)end=sampleEnd;
        offset+=size;
    }
    return [self initWithItems:items timeRange:CMTimeRangeMake(start,CMTimeSubtract(end,start))];
}
- (CMTimeRange)timeRange { return _timeRange; }
- (void)mineSetTimeRange:(CMTimeRange)range { _timeRange=range; }
- (CMMetadataFormatDescriptionRef)copyFormatDescription {
    NSMutableArray *specifications=[NSMutableArray array];
    for (AVMetadataItem *item in self.items) {
        if (!item.dataType.length)invalidGroup(@"Each timed metadata item requires a data type.");
        if (!item.identifier.length)invalidGroup(@"Each timed metadata item requires an identifier.");
        NSMutableDictionary *spec=[NSMutableDictionary dictionaryWithDictionary:@{
            (id)kCMMetadataFormatDescriptionMetadataSpecificationKey_Identifier:item.identifier,
            (id)kCMMetadataFormatDescriptionMetadataSpecificationKey_DataType:item.dataType}];
        if (item.extendedLanguageTag)spec[(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag]=item.extendedLanguageTag;
        [specifications addObject:spec];
    }
    CMMetadataFormatDescriptionRef format=NULL;
    CMMetadataFormatDescriptionCreateWithMetadataSpecifications(NULL,kCMMetadataFormatType_Boxed,(CFArrayRef)specifications,&format);
    return format;
}
- (id)copyWithZone:(NSZone *)zone { return [[AVTimedMetadataGroup allocWithZone:zone] initWithItems:self.items timeRange:_timeRange]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [[AVMutableTimedMetadataGroup allocWithZone:zone] initWithItems:self.items timeRange:_timeRange]; }
@end

@implementation AVMutableTimedMetadataGroup
@dynamic items,timeRange;
- (void)setItems:(NSArray *)items { [self mineSetItems:items]; }
- (void)setTimeRange:(CMTimeRange)range { [self mineSetTimeRange:range]; }
@end

static NSData *metadataWord(uint32_t word) {
    uint8_t bytes[]={word>>24,word>>16,word>>8,word};
    return [NSData dataWithBytes:bytes length:sizeof(bytes)];
}
static BOOL appendMetadataBox(NSMutableData *target,uint32_t id,NSData *prefix,NSData *contents) {
    if (!contents || prefix.length>UINT32_MAX-8 || contents.length>UINT32_MAX-8-prefix.length) return NO;
    [target appendData:metadataWord((uint32_t)(8+prefix.length+contents.length))];
    [target appendData:metadataWord(id)];
    if (prefix) [target appendData:prefix];
    [target appendData:contents];
    return YES;
}
NSData *mineAVBoxedMetadataDescription(CMMetadataFormatDescriptionRef format) {
    if (!format || CMFormatDescriptionGetMediaSubType(format)!=kCMMetadataFormatType_Boxed) return nil;
    NSArray *keys=(id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtensionKey_MetadataKeyTable);
    if (![keys isKindOfClass:NSArray.class]) return nil;
    NSMutableData *table=[NSMutableData data];
    for (NSDictionary *key in keys) {
        uint32_t localID=[key[(id)kCMMetadataFormatDescriptionKey_LocalID] unsignedIntValue];
        if (!localID || localID==UINT32_MAX) return nil;
        NSMutableData *fields=[NSMutableData data];
        NSString *space=nil;
        NSData *value=mineAVIdentifierBytes(boxedIdentifier(key),&space);
        NSData *spaceBytes=[space dataUsingEncoding:NSASCIIStringEncoding];
        if (!spaceBytes.length || spaceBytes.length>4) return nil;
        uint8_t namespace[]={' ',' ',' ',' '}; memcpy(namespace,spaceBytes.bytes,spaceBytes.length);
        if (!appendMetadataBox(fields,'keyd',[NSData dataWithBytes:namespace length:4],value)) return nil;
        NSString *type=boxedDataType(key);
        const unsigned codes[]={0,1,2,13,14,23,24,65,66,67,74,75,76,77,78};
        NSData *dtype=nil;
        for (size_t i=0;i<sizeof(codes)/sizeof(*codes);++i)
            if ([type isEqual:(id)metadataTypeForCode(codes[i])]) { dtype=metadataWord(codes[i]); break; }
        NSData *spaceCode=metadataWord(0);
        if (!dtype) {
            NSNumber *sourceSpace=key[(id)kCMMetadataFormatDescriptionKey_DataTypeNamespace];
            if (!sourceSpace) return nil;
            spaceCode=metadataWord(sourceSpace.unsignedIntValue);
            dtype=key[(id)kCMMetadataFormatDescriptionKey_DataType];
        }
        if (!appendMetadataBox(fields,'dtyp',spaceCode,dtype)) return nil;
        NSString *language=key[(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag]
            ?: key[(id)kCMMetadataFormatDescriptionKey_LanguageTag];
        if (language && !appendMetadataBox(fields,'loca',nil,[language dataUsingEncoding:NSUTF8StringEncoding])) return nil;
        if (!appendMetadataBox(table,localID,nil,fields)) return nil;
    }
    NSMutableData *description=[NSMutableData data];
    return appendMetadataBox(description,'keys',nil,table) ? description : nil;
}

static NSData *encodedMetadataValue(AVMetadataItem *item, NSString *type) {
    if ([type isEqual:(id)kCMMetadataBaseDataType_UTF8])
        return [item.stringValue dataUsingEncoding:NSUTF8StringEncoding];
    if ([type isEqual:@"com.apple.metadata.datatype.UTF-16"])
        return [item.stringValue dataUsingEncoding:NSUTF16BigEndianStringEncoding];
    NSNumber *number=item.numberValue;
    unsigned width=0;
    uint64_t bits=0;
    if ([type isEqual:(id)kCMMetadataBaseDataType_Float32]) {
        float f=number.floatValue; uint32_t value;
        memcpy(&value,&f,sizeof(value)); bits=value; width=4;
    } else if ([type isEqual:(id)kCMMetadataBaseDataType_Float64]) {
        double d=number.doubleValue;
        memcpy(&bits,&d,sizeof(bits)); width=8;
    } else {
        const CFStringRef signedTypes[]={kCMMetadataBaseDataType_SInt8,kCMMetadataBaseDataType_SInt16,
            kCMMetadataBaseDataType_SInt32,kCMMetadataBaseDataType_SInt64};
        const CFStringRef unsignedTypes[]={kCMMetadataBaseDataType_UInt8,kCMMetadataBaseDataType_UInt16,
            kCMMetadataBaseDataType_UInt32,kCMMetadataBaseDataType_UInt64};
        for (unsigned i=0;i<4;++i) {
            if ([type isEqual:(id)signedTypes[i]] || [type isEqual:(id)unsignedTypes[i]]) {
                width=1u<<i; bits=number.unsignedLongLongValue; break;
            }
        }
    }
    if (!width) return [item.value isKindOfClass:NSData.class] ? (NSData *)item.value : nil;
    if (!number) return nil;
    uint8_t bytes[8];
    for (unsigned i=width;i;--i) { bytes[i-1]=(uint8_t)bits; bits>>=8; }
    return [NSData dataWithBytes:bytes length:width];
}

static NSData *boxedGroup(AVTimedMetadataGroup *group, CMFormatDescriptionRef format) {
    NSArray *keys=(id)CMFormatDescriptionGetExtension(format,kCMFormatDescriptionExtensionKey_MetadataKeyTable);
    if (![keys isKindOfClass:NSArray.class]) return nil;
    NSMutableData *payload=[NSMutableData data];
    for (AVMetadataItem *item in group.items) {
        NSDictionary *key=nil;
        for (NSDictionary *candidate in keys) {
            NSString *lang=candidate[(id)kCMMetadataFormatDescriptionMetadataSpecificationKey_ExtendedLanguageTag]
                ?: candidate[(id)kCMMetadataFormatDescriptionKey_LanguageTag];
            if ([boxedIdentifier(candidate) isEqual:item.identifier] && [boxedDataType(candidate) isEqual:item.dataType] &&
                (lang==item.extendedLanguageTag || [lang isEqual:item.extendedLanguageTag])) { key=candidate; break; }
        }
        if (!key) return nil;
        NSData *value=encodedMetadataValue(item,item.dataType);
        uint32_t localID=[key[(id)kCMMetadataFormatDescriptionKey_LocalID] unsignedIntValue];
        if (!value || !localID || value.length>UINT32_MAX-8) return nil;
        uint32_t size=(uint32_t)value.length+8;
        uint8_t header[]={size>>24,size>>16,size>>8,size,localID>>24,localID>>16,localID>>8,localID};
        [payload appendBytes:header length:sizeof(header)];
        [payload appendData:value];
    }
    return payload;
}

@implementation AVAssetWriterInputMetadataAdaptor {
    AVAssetWriterInput *_assetWriterInput;
}
@synthesize assetWriterInput=_assetWriterInput;
+ (instancetype)assetWriterInputMetadataAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input {
    return [[[self alloc] initWithAssetWriterInput:input] autorelease];
}
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input {
    if (!(self=[super init])) return nil;
    if (![input isKindOfClass:AVAssetWriterInput.class] || ![input.mediaType isEqual:AVMediaTypeMetadata] ||
        input.outputSettings || (input.sourceFormatHint &&
        (CMFormatDescriptionGetMediaType(input.sourceFormatHint)!='meta' ||
         CMFormatDescriptionGetMediaSubType(input.sourceFormatHint)!=kCMMetadataFormatType_Boxed))) {
        [self release]; return nil;
    }
    _assetWriterInput=[input retain]; return self;
}
- (BOOL)appendTimedMetadataGroup:(AVTimedMetadataGroup *)group {
    if (![group isKindOfClass:AVTimedMetadataGroup.class] || !_assetWriterInput.readyForMoreMediaData) return NO;
    CMFormatDescriptionRef hint=_assetWriterInput.sourceFormatHint;
    CMFormatDescriptionRef format=hint ? (CMFormatDescriptionRef)CFRetain(hint) : [group copyFormatDescription];
    if (!format) return NO;
    NSData *payload=boxedGroup(group,format);
    CMSampleBufferRef sample=NULL; CMBlockBufferRef block=NULL;
    size_t length=payload.length;
    OSStatus status=payload ? 0 : -1;
    if (!status && length) {
        status=CMBlockBufferCreateWithMemoryBlock(NULL,NULL,length,NULL,NULL,0,length,kCMBlockBufferAssureMemoryNowFlag,&block);
        if (!status) status=CMBlockBufferReplaceDataBytes(payload.bytes,block,0,length);
    }
    CMTimeRange range=group.timeRange;
    CMSampleTimingInfo timing={range.duration,range.start,kCMTimeInvalid};
    if (!status) status=CMSampleBufferCreateReady(NULL,block,format,1,1,&timing,1,&length,&sample);
    CFRelease(format);
    if (block) CFRelease(block);
    if (status) return NO;
    BOOL accepted=[_assetWriterInput appendSampleBuffer:sample];
    CFRelease(sample); return accepted;
}
- (void)dealloc { [_assetWriterInput release];[super dealloc]; }
@end

@interface AVDateRangeMetadataGroup () {
    NSDate *_startDate,*_endDate;
}
- (void)mineSetStart:(NSDate *)start end:(NSDate *)end;
@end

@implementation AVDateRangeMetadataGroup
- (instancetype)initWithItems:(NSArray *)items startDate:(NSDate *)startDate endDate:(NSDate *)endDate {
    if ((self=[super init])) { [self mineSetItems:items];[self mineSetStart:startDate end:endDate]; }
    return self;
}
- (void)mineSetStart:(NSDate *)start end:(NSDate *)end {
    if (![start isKindOfClass:NSDate.class] || (end && (![end isKindOfClass:NSDate.class] || [end compare:start]==NSOrderedAscending)))
        invalidGroup(@"A date range requires an ordered start and end date.");
    NSDate *startCopy=[start copy],*endCopy=[end copy];
    [_startDate release];[_endDate release];_startDate=startCopy;_endDate=endCopy;
}
- (NSDate *)startDate { return _startDate; }
- (NSDate *)endDate { return _endDate; }
- (id)copyWithZone:(NSZone *)zone {
    return [[AVDateRangeMetadataGroup allocWithZone:zone] initWithItems:self.items startDate:_startDate endDate:_endDate];
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    return [[AVMutableDateRangeMetadataGroup allocWithZone:zone] initWithItems:self.items startDate:_startDate endDate:_endDate];
}
- (void)dealloc { [_startDate release];[_endDate release];[super dealloc]; }
@end

@implementation AVMutableDateRangeMetadataGroup
@dynamic items,startDate,endDate;
- (void)setItems:(NSArray *)items { [self mineSetItems:items]; }
- (void)setStartDate:(NSDate *)start { [self mineSetStart:start end:self.endDate]; }
- (void)setEndDate:(NSDate *)end { [self mineSetStart:self.startDate end:end]; }
@end
