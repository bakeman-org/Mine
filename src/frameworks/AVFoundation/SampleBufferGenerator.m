/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CMFormatDescriptionBridge.h>
#import "MineAVAssetReaderInternal.h"
#import "MineMovieBox.h"
#import "../CoreMedia/MineSampleBuffer.h"
#include <dispatch/dispatch.h>
#include <mine/asset_reader_abi.h>
#include <mine/prores_abi.h>
#include <fcntl.h>
#include <stdlib.h>
#include <sys/stat.h>

typedef struct { int64_t time;uint32_t decodeIndex; } PresentationPosition;
typedef struct { uint32_t priorKey,priorLatest,followingEarliest; } SampleOrder;

@interface MineAVSampleTable : NSObject {
@public
    NSURL *url;
    int descriptor;
    CMFormatDescriptionRef format;
    mine_reader_sample *samples;
    uint32_t count;
    CMTimeScale timescale;
    PresentationPosition *presentation;
    uint32_t *presentationIndex;
    SampleOrder *order;
}
@end

static BOOL describesTrack(int descriptor,MovieBox box,int32_t trackID,MovieBox *sampleDescriptions) {
    MovieBox header,media,information,table;
    uint8_t identity[24];
    return findBox(descriptor,box,'tkhd',&header) && header.end-header.begin>=sizeof(identity) &&
           readAt(descriptor,header.begin,identity,sizeof(identity)) && identity[0]<=1 &&
           big32(identity+(identity[0] ? 20 : 12))==(uint32_t)trackID &&
           findBox(descriptor,box,'mdia',&media) && findBox(descriptor,media,'minf',&information) &&
           findBox(descriptor,information,'stbl',&table) && findBox(descriptor,table,'stsd',sampleDescriptions);
}

static CMFormatDescriptionRef copyBoxedMetadataFormat(int descriptor,int32_t trackID) {
    struct stat file;
    if (fstat(descriptor,&file) || file.st_size<8)return NULL;
    MovieBox movie;
    if (!findBox(descriptor,(MovieBox){0,(uint64_t)file.st_size,0},'moov',&movie))return NULL;
    for (uint64_t position=movie.begin;position<movie.end;) {
        MovieBox track,table;
        if (!boxAt(descriptor,position,movie.end,&track))break;
        position=track.end;
        if (track.kind!='trak' || !describesTrack(descriptor,track,trackID,&table))continue;
        uint8_t count[4];
        MovieBox entry;
        if (table.end-table.begin<24 || !readAt(descriptor,table.begin+4,count,sizeof(count)) || big32(count)!=1 ||
            !boxAt(descriptor,table.begin+8,table.end,&entry) || entry.kind!='mebx' || entry.begin!=table.begin+16 ||
            entry.end!=table.end || entry.end-table.begin>UINT32_MAX)return NULL;
        size_t length=entry.end-table.begin-8;
        NSMutableData *bytes=[NSMutableData dataWithLength:length];
        if (!bytes || !readAt(descriptor,table.begin+8,bytes.mutableBytes,length))return NULL;
        CMMetadataFormatDescriptionRef format=NULL;
        return CMMetadataFormatDescriptionCreateFromBigEndianMetadataDescriptionData(NULL,bytes.bytes,length,NULL,&format)
               ? NULL : format;
    }
    return NULL;
}

CMFormatDescriptionRef mineAVCopyTrackFormat(mine_reader_sample_table info,const mine_hdr10_metadata *hdr,
                                             int descriptor,int32_t trackID) {
    if (info.media_type=='meta' && info.codec=='mebx')return copyBoxedMetadataFormat(descriptor,trackID);
    NSData *config=info.configuration_length ? [NSData dataWithBytes:info.configuration length:info.configuration_length] : nil;
    CMFormatDescriptionRef format=NULL;
    if (info.media_type=='vide') {
        NSMutableDictionary *extensions=[NSMutableDictionary dictionary];
        NSMutableDictionary *atoms=[NSMutableDictionary dictionary];
        NSString *atomName=nil;
        if (info.codec=='avc1' || info.codec=='avc3')atomName=@"avcC";
        else if (info.codec=='hvc1' || info.codec=='hev1')atomName=@"hvcC";
        else if (info.codec==kCMVideoCodecType_AV1)atomName=@"av1C";
        if (atomName) {
            BOOL av1=info.codec==kCMVideoCodecType_AV1;
            if (config.length<(av1?4:7) || *(const uint8_t *)config.bytes!=(av1?0x81:1))return NULL;
            atoms[atomName]=config;
        }
        BOOL full=info.color_range==MINE_READER_COLOR_RANGE_FULL;
        BOOL hasRange=full || info.color_range==MINE_READER_COLOR_RANGE_VIDEO;
        if(hasRange || info.primaries!=2 || info.transfer!=2 || info.matrix!=2) {
            uint8_t color[]={'n','c','l',hasRange?'x':'c',0,info.primaries,0,info.transfer,0,info.matrix,full?0x80:0};
            atoms[@"colr"]=[NSData dataWithBytes:color length:hasRange?11:10];
        }
        if(atoms.count)extensions[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms]=atoms;
        if (info.aspect_width && info.aspect_height)extensions[(id)kCMFormatDescriptionExtension_PixelAspectRatio]=@{
            (id)kCVImageBufferPixelAspectRatioHorizontalSpacingKey:@(info.aspect_width),
            (id)kCVImageBufferPixelAspectRatioVerticalSpacingKey:@(info.aspect_height)};
        CFStringRef primaries=CVColorPrimariesGetStringForIntegerCodePoint(info.primaries);
        CFStringRef transfer=CVTransferFunctionGetStringForIntegerCodePoint(info.transfer);
        CFStringRef matrix=info.matrix==5?kCVImageBufferYCbCrMatrix_ITU_R_601_4:
            CVYCbCrMatrixGetStringForIntegerCodePoint(info.matrix);
        if(primaries)extensions[(id)kCVImageBufferColorPrimariesKey]=(id)primaries;
        if(transfer)extensions[(id)kCVImageBufferTransferFunctionKey]=(id)transfer;
        if(matrix)extensions[(id)kCVImageBufferYCbCrMatrixKey]=(id)matrix;
        if(mine_prores_profile(info.codec)>=0 && (info.sample_entry_depth==24 || info.sample_entry_depth==32))
            extensions[(id)kCMFormatDescriptionExtension_Depth]=@(info.sample_entry_depth);
        if(hasRange)extensions[(id)kCMFormatDescriptionExtension_FullRangeVideo]=(id)(full?kCFBooleanTrue:kCFBooleanFalse);
        mineAVAddHDR10Extensions(extensions,hdr);
        CMVideoFormatDescriptionCreate(NULL,info.codec,info.width,info.height,(CFDictionaryRef)extensions,&format);
    } else if (info.media_type=='soun') {
        if (!info.channels || !info.sample_rate || !config.length)return NULL;
        AudioStreamBasicDescription audio={0};
        audio.mSampleRate=info.sample_rate;
        audio.mFormatID=info.codec;
        audio.mChannelsPerFrame=info.channels;
        audio.mFramesPerPacket=info.frames_per_packet;
        CMAudioFormatDescriptionCreate(NULL,&audio,0,NULL,config.length,config.bytes,NULL,&format);
    } else {
        NSDictionary *extensions=config ? @{@"SampleDescriptionData":config} : nil;
        CMFormatDescriptionCreate(NULL,info.media_type,info.codec,(CFDictionaryRef)extensions,&format);
    }
    return format;
}

static BOOL presentationAfter(PresentationPosition a,PresentationPosition b) {
    return a.time>b.time || (a.time==b.time && a.decodeIndex>b.decodeIndex);
}

static void siftPresentationDown(PresentationPosition *items,uint32_t index,uint32_t count) {
    PresentationPosition value=items[index];
    while (index<count/2) {
        uint32_t child=index*2+1;
        if (child+1<count && presentationAfter(items[child+1],items[child])) ++child;
        if (!presentationAfter(items[child],value)) break;
        items[index]=items[child];
        index=child;
    }
    items[index]=value;
}

static void sortPresentation(PresentationPosition *items,uint32_t count) {
    uint32_t index=1;
    while (index<count && !presentationAfter(items[index-1],items[index])) ++index;
    if (index>=count) return;
    // Decode order is often already presentation order. For reordered
    // tracks sort the index in place without a cross-ABI comparator.
    for (index=count/2;index>0;--index) siftPresentationDown(items,index-1,count);
    for (index=count-1;index>0;--index) {
        PresentationPosition maximum=items[0];
        items[0]=items[index];
        items[index]=maximum;
        siftPresentationDown(items,0,index);
    }
}

@implementation MineAVSampleTable
- (instancetype)initWithURL:(NSURL *)source stream:(int32_t)stream trackID:(int32_t)trackID {
    if (!(self=[super init]))return nil;
    descriptor=-1;
    if (!source.isFileURL || (source.host.length && [source.host caseInsensitiveCompare:@"localhost"]!=NSOrderedSame)) {
        [self release];return nil;
    }
    descriptor=open(source.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
    mine_reader_sample_table info={0};
    mine_hdr10_metadata hdr={0};
    if (descriptor<0 || mine_host_asset_reader_sample_table_with_hdr(descriptor,stream,&samples,&info,&hdr) ||
        !(format=mineAVCopyTrackFormat(info,&hdr,descriptor,trackID))) {
        [self release];return nil;
    }
    url=[source copy];count=info.count;timescale=info.time_scale;
    presentation=malloc((size_t)count*sizeof(*presentation));
    presentationIndex=malloc((size_t)count*sizeof(*presentationIndex));
    order=malloc((size_t)count*sizeof(*order));
    if (!presentation || !presentationIndex || !order) { [self release];return nil; }
    uint32_t key=UINT32_MAX,latest=0,earliest=count-1;
    for (uint32_t index=0;index<count;++index) {
        presentation[index]=(PresentationPosition){samples[index].pts,index};
        if (samples[index].flags&MINE_READER_SAMPLE_KEY)key=index;
        if (samples[index].pts>samples[latest].pts)latest=index;
        order[index].priorKey=key;
        order[index].priorLatest=latest;
        uint32_t reverse=count-1-index;
        if (samples[reverse].pts<samples[earliest].pts)earliest=reverse;
        order[reverse].followingEarliest=earliest;
    }
    sortPresentation(presentation,count);
    for (uint32_t index=0;index<count;++index)presentationIndex[presentation[index].decodeIndex]=index;
    return self;
}
- (void)dealloc {
    if (descriptor>=0)close(descriptor);
    [url release];CFRelease(format);free(samples);free(presentation);free(presentationIndex);free(order);
    [super dealloc];
}
@end

MineAVSampleTable *mineAVOpenSampleTable(NSURL *url,int32_t stream,int32_t trackID) {
    return [[MineAVSampleTable alloc] initWithURL:url stream:stream trackID:trackID];
}

static BOOL numeric(CMTime time) {
    return CMTIME_IS_VALID(time) && !(time.flags&kCMTimeFlags_ImpliedValueFlagsMask) && time.timescale>0 && !time.epoch;
}
static int compareToStamp(int64_t stamp,CMTimeScale scale,CMTime time) {
    __int128 file=(__int128)stamp*time.timescale,target=(__int128)time.value*scale;
    return (file>target)-(file<target);
}
static int64_t timeAt(MineAVSampleTable *table,uint32_t position,BOOL byPresentation) {
    return byPresentation ? table->presentation[position].time : table->samples[position].dts;
}
static uint32_t positionAtOrBefore(MineAVSampleTable *table,CMTime time,BOOL byPresentation) {
    uint32_t first=0,end=table->count;
    while (first<end) {
        uint32_t middle=first+(end-first)/2;
        if (compareToStamp(timeAt(table,middle,byPresentation),table->timescale,time)<=0)first=middle+1;
        else end=middle;
    }
    return first ? first-1 : 0;
}

@interface AVSampleCursor () {
@package
    MineAVSampleTable *_table;
    AVAsset *_asset;
    uint32_t _position;
}
- (instancetype)mineInitWithAsset:(AVAsset *)asset table:(MineAVSampleTable *)table position:(uint32_t)position;
@end

static AVSampleCursorSyncInfo syncInfo(mine_reader_sample sample) {
    return (AVSampleCursorSyncInfo){!!(sample.flags&MINE_READER_SAMPLE_KEY),NO,!!(sample.flags&MINE_READER_SAMPLE_DISPOSABLE)};
}
static AVSampleCursorDependencyInfo dependencyInfo(mine_reader_sample sample) {
    AVSampleCursorSyncInfo sync=syncInfo(sample);
    return (AVSampleCursorDependencyInfo){sync.sampleIsDroppable,NO,sync.sampleIsFullSync,NO,NO,NO};
}
static NSDictionary *dependencyAttachments(mine_reader_sample sample) {
    NSMutableDictionary *attachments=[NSMutableDictionary dictionary];
    AVSampleCursorSyncInfo sync=syncInfo(sample);
    if (!sync.sampleIsFullSync)attachments[(id)kCMSampleAttachmentKey_NotSync]=@YES;
    else attachments[(id)kCMSampleAttachmentKey_DependsOnOthers]=@NO;
    if (sync.sampleIsDroppable)attachments[(id)kCMSampleAttachmentKey_IsDependedOnByOthers]=@NO;
    return attachments;
}

void mineAVSampleReferenceBounds(MineAVSampleTable *table, CMTimeRange range, uint32_t *first, uint32_t *limit) {
    *first = table->count;
    *limit = 0;
    if (numeric(range.duration) && range.duration.value == 0) return;
    CMTime end = CMTimeRangeGetEnd(range);
    if(table->count && compareToStamp(table->presentation[0].time,table->timescale,range.start)>=0 &&
       ((end.flags&kCMTimeFlags_PositiveInfinity) ||
        (numeric(end) && compareToStamp(table->presentation[table->count-1].time,table->timescale,end)<0))) {
        *first=0;
        *limit=table->count;
        return;
    }
    uint32_t start = positionAtOrBefore(table, range.start, YES);
    while (start && compareToStamp(table->presentation[start - 1].time, table->timescale, range.start) >= 0)
        --start;
    for (uint32_t position = start; position < table->count; ++position) {
        PresentationPosition entry = table->presentation[position];
        CMTime pts = CMTimeMake(entry.time, table->timescale);
        if (CMTimeCompare(pts, end) >= 0) break;
        if (CMTimeCompare(pts, range.start) < 0) continue;
        *first = MIN(*first, entry.decodeIndex);
        *limit = MAX(*limit, entry.decodeIndex + 1);
    }
}

static OSStatus loadSampleData(CMSampleBufferRef sample,MineAVSampleTable *table,uint32_t first,uint32_t count);
static BOOL timeInRanges(CMTime pts,NSArray<NSValue *> *ranges) {
    NSUInteger first=0,end=ranges.count;
    while(first<end) {
        NSUInteger middle=first+(end-first)/2;
        CMTimeRange range=ranges[middle].CMTimeRangeValue;
        if(CMTimeCompare(pts,range.start)<0)end=middle;
        else if(CMTimeCompare(pts,CMTimeRangeGetEnd(range))>=0)first=middle+1;
        else return YES;
    }
    return NO;
}
static OSStatus nextStoredSample(MineAVSampleTable *table,CMTimeRange range,NSArray<NSValue *> *ranges,
                                 uint32_t *index,uint32_t limit,CMSampleBufferRef *out) {
    *out = NULL;
    BOOL multiple=ranges.count>1;
    if(ranges.count==1)range=ranges.firstObject.CMTimeRangeValue;
    CMTime end = CMTimeRangeGetEnd(range);
    while (*index < limit) {
        mine_reader_sample entry = table->samples[(*index)++];
        CMTime pts = CMTimeMake(entry.pts, table->timescale);
        if (multiple ? !timeInRanges(pts,ranges) :
            CMTimeCompare(pts,range.start)<0 || CMTimeCompare(pts,end)>=0)continue;
        CMSampleTimingInfo timing = {CMTimeMake(entry.duration, table->timescale), pts,
                                     CMTimeMake(entry.dts, table->timescale)};
        size_t length = entry.length;
        CMSampleBufferRef sample = NULL;
        OSStatus status = CMSampleBufferCreate(NULL, NULL, false, NULL, NULL, table->format, 1, 1, &timing, 1, &length, &sample);
        if (status) return status;
        if(ranges) {
            status=loadSampleData(sample,table,*index-1,1);
            if(!status)status=CMSampleBufferSetDataReady(sample);
            if(status){CFRelease(sample);return status;}
        } else {
            CMSetAttachment(sample, kCMSampleBufferAttachmentKey_SampleReferenceURL, (CFURLRef)table->url.absoluteURL,
                            kCMAttachmentMode_ShouldPropagate);
            CMSetAttachment(sample, kCMSampleBufferAttachmentKey_SampleReferenceByteOffset, (CFNumberRef)@(entry.position),
                            kCMAttachmentMode_ShouldPropagate);
        }
        NSArray *attachments = (id)CMSampleBufferGetSampleAttachmentsArray(sample, YES);
        [attachments.firstObject addEntriesFromDictionary:dependencyAttachments(entry)];
        *out = sample;
        return 0;
    }
    return 0;
}

OSStatus mineAVSampleReferenceNext(MineAVSampleTable *table,CMTimeRange range,uint32_t *index,
                                  uint32_t limit,CMSampleBufferRef *out) {
    return nextStoredSample(table,range,nil,index,limit,out);
}
OSStatus mineAVStoredSampleNext(MineAVSampleTable *table,NSArray<NSValue *> *ranges,uint32_t *index,
                               uint32_t limit,CMSampleBufferRef *out) {
    return nextStoredSample(table,kCMTimeRangeInvalid,ranges,index,limit,out);
}

@implementation AVSampleCursor
- (instancetype)mineInitWithAsset:(AVAsset *)asset table:(MineAVSampleTable *)table position:(uint32_t)position {
    if ((self=[super init])) { _table=[table retain];_asset=[asset retain];_position=position; }
    return self;
}
- (void)dealloc { [_table release];[_asset release];[super dealloc]; }
- (id)copyWithZone:(NSZone *)zone {
    return [[[self class] allocWithZone:zone] mineInitWithAsset:_asset table:_table position:_position];
}
- (CMTime)decodeTimeStamp { return CMTimeMake(_table->samples[_position].dts,_table->timescale); }
- (CMTime)presentationTimeStamp { return CMTimeMake(_table->samples[_position].pts,_table->timescale); }
- (CMTime)currentSampleDuration { return CMTimeMake(_table->samples[_position].duration,_table->timescale); }
- (AVSampleCursorSyncInfo)currentSampleSyncInfo { return syncInfo(_table->samples[_position]); }
- (AVSampleCursorDependencyInfo)currentSampleDependencyInfo { return dependencyInfo(_table->samples[_position]); }
- (NSDictionary *)currentSampleDependencyAttachments { return dependencyAttachments(_table->samples[_position]); }
- (NSInteger)samplesRequiredForDecoderRefresh {
    uint32_t key=_table->order[_position].priorKey;
    return key==UINT32_MAX ? (NSInteger)_position : _position-key;
}
- (AVSampleCursorChunkInfo)currentChunkInfo { return (AVSampleCursorChunkInfo){1,YES,YES,YES}; }
- (AVSampleCursorStorageRange)currentSampleStorageRange {
    const mine_reader_sample *sample=_table->samples+_position;
    return (AVSampleCursorStorageRange){sample->position,sample->length};
}
- (AVSampleCursorStorageRange)currentChunkStorageRange { return self.currentSampleStorageRange; }
- (NSURL *)currentChunkStorageURL { return _table->url; }
- (int64_t)currentSampleIndexInChunk { return 0; }
- (CMFormatDescriptionRef)copyCurrentSampleFormatDescription { return (CMFormatDescriptionRef)CFRetain(_table->format); }
- (int64_t)mineStepCount:(int64_t)count byPresentation:(BOOL)byPresentation {
    uint32_t start=byPresentation ? _table->presentationIndex[_position] : _position;
    int64_t move=count;
    if (move<-(int64_t)start)move=-(int64_t)start;
    if (move>(int64_t)(_table->count-1-start))move=_table->count-1-start;
    uint32_t next=(uint32_t)(start+move);
    _position=byPresentation ? _table->presentation[next].decodeIndex : next;
    return move;
}
- (int64_t)stepInDecodeOrderByCount:(int64_t)count { return [self mineStepCount:count byPresentation:NO]; }
- (int64_t)stepInPresentationOrderByCount:(int64_t)count { return [self mineStepCount:count byPresentation:YES]; }
- (CMTime)mineStepTime:(CMTime)time pinned:(BOOL *)pinned byPresentation:(BOOL)byPresentation {
    if (pinned)*pinned=NO;
    CMTime old=byPresentation ? self.presentationTimeStamp : self.decodeTimeStamp;
    if (!numeric(time) || !time.value)return numeric(time) ? kCMTimeZero : kCMTimeInvalid;
    CMTime target=CMTimeAdd(old,time);
    if (!numeric(target))return kCMTimeInvalid;
    uint32_t position=positionAtOrBefore(_table,target,byPresentation);
    if (pinned)*pinned=compareToStamp(timeAt(_table,0,byPresentation),_table->timescale,target)>0 ||
        compareToStamp(timeAt(_table,_table->count-1,byPresentation),_table->timescale,target)<0;
    _position=byPresentation ? _table->presentation[position].decodeIndex : position;
    return CMTimeSubtract(byPresentation ? self.presentationTimeStamp : self.decodeTimeStamp,old);
}
- (CMTime)stepByDecodeTime:(CMTime)time wasPinned:(BOOL *)pinned { return [self mineStepTime:time pinned:pinned byPresentation:NO]; }
- (CMTime)stepByPresentationTime:(CMTime)time wasPinned:(BOOL *)pinned { return [self mineStepTime:time pinned:pinned byPresentation:YES]; }
- (NSComparisonResult)comparePositionInDecodeOrderWithPositionOfCursor:(AVSampleCursor *)cursor {
    if (!cursor || cursor->_table!=_table)return NSOrderedSame;
    return (NSComparisonResult)((_position>cursor->_position)-(_position<cursor->_position));
}
- (BOOL)samplesWithEarlierDecodeTimeStampsMayHaveLaterPresentationTimeStampsThanCursor:(AVSampleCursor *)cursor {
    return _position && cursor && cursor->_table==_table &&
        _table->samples[_table->order[_position-1].priorLatest].pts>_table->samples[cursor->_position].pts;
}
- (BOOL)samplesWithLaterDecodeTimeStampsMayHaveEarlierPresentationTimeStampsThanCursor:(AVSampleCursor *)cursor {
    return _position+1<_table->count && cursor && cursor->_table==_table &&
        _table->samples[_table->order[_position+1].followingEarliest].pts<_table->samples[cursor->_position].pts;
}
@end

@implementation AVAssetTrack (AVSampleCursor)
- (BOOL)canProvideSampleCursors { return self.mineSampleTable!=nil; }
- (AVSampleCursor *)makeSampleCursorWithPresentationTimeStamp:(CMTime)time {
    if (!numeric(time))return nil;
    MineAVSampleTable *table=self.mineSampleTable;
    if (!table)return nil;
    uint32_t index=positionAtOrBefore(table,time,YES);
    return [[[AVSampleCursor alloc] mineInitWithAsset:self.asset table:table position:table->presentation[index].decodeIndex] autorelease];
}
- (AVSampleCursor *)makeSampleCursorAtFirstSampleInDecodeOrder {
    MineAVSampleTable *table=self.mineSampleTable;
    return table ? [[[AVSampleCursor alloc] mineInitWithAsset:self.asset table:table position:0] autorelease] : nil;
}
- (AVSampleCursor *)makeSampleCursorAtLastSampleInDecodeOrder {
    MineAVSampleTable *table=self.mineSampleTable;
    return table ? [[[AVSampleCursor alloc] mineInitWithAsset:self.asset table:table position:table->count-1] autorelease] : nil;
}
@end

@implementation AVSampleBufferRequest {
    AVSampleCursor *_startCursor;
}
- (instancetype)initWithStartCursor:(AVSampleCursor *)cursor {
    if (!(self=[super init]))return nil;
    if (![cursor isKindOfClass:AVSampleCursor.class] || !cursor->_table) { [self release];return nil; }
    _startCursor=[cursor copy];
    _overrideTime=kCMTimeInvalid;
    return self;
}
- (AVSampleCursor *)startCursor { return [[_startCursor copy] autorelease]; }
- (void)dealloc { [_startCursor release];[_limitCursor release];[super dealloc]; }
@end

static NSError *generatorError(OSStatus status) {
    return [NSError errorWithDomain:AVFoundationErrorDomain code:-11800 userInfo:@{
        NSLocalizedDescriptionKey:@"The requested media samples could not be loaded.",
        NSUnderlyingErrorKey:[NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil]}];
}

static void releaseSampleBytes(void *context,void *bytes,size_t length) { (void)context;(void)length;free(bytes); }

static OSStatus loadSampleData(CMSampleBufferRef sample,MineAVSampleTable *table,uint32_t first,uint32_t count) {
    CMBlockBufferRef data=NULL;
    OSStatus status=CMBlockBufferCreateEmpty(NULL,0,0,&data);
    for (uint32_t cursor=first,end=first+count;!status && cursor<end;) {
        int64_t start=table->samples[cursor].position;
        size_t length=table->samples[cursor++].length;
        while (cursor<end && (uint64_t)table->samples[cursor].position==(uint64_t)start+length &&
               table->samples[cursor].length<=SIZE_MAX-length)length+=table->samples[cursor++].length;
        void *bytes=malloc(length);
        if (!bytes) { status=kCMSampleBufferError_AllocationFailed;break; }
        CMBlockBufferCustomBlockSource memory={kCMBlockBufferCustomBlockSourceVersion,NULL,releaseSampleBytes,NULL};
        if (!readAt(table->descriptor,(uint64_t)start,bytes,length))status=kCMSampleBufferError_DataFailed;
        else status=CMBlockBufferAppendMemoryBlock(data,bytes,length,NULL,&memory,0,length,0);
        if (status)free(bytes);
    }
    if (!status)status=CMSampleBufferSetDataBuffer(sample,data);
    CFRelease(data);
    return status;
}

@interface AVSampleBufferGeneratorBatch () {
    __weak AVSampleBufferGenerator *_generator;
    NSMutableArray *_samples;
    BOOL _started,_cancelled;
}
- (instancetype)mineInitWithGenerator:(AVSampleBufferGenerator *)generator;
- (BOOL)mineAdd:(CMSampleBufferRef)sample generator:(AVSampleBufferGenerator *)generator;
@end

@implementation AVSampleBufferGeneratorBatch
- (instancetype)mineInitWithGenerator:(AVSampleBufferGenerator *)generator {
    if ((self=[super init])) { _generator=generator;_samples=[NSMutableArray new]; }
    return self;
}
- (BOOL)mineAdd:(CMSampleBufferRef)sample generator:(AVSampleBufferGenerator *)generator {
    @synchronized(self) {
        if (_started || _cancelled || generator!=_generator)return NO;
        [_samples addObject:(id)sample];
        return YES;
    }
}
- (void)makeDataReadyWithCompletionHandler:(void (^)(NSError *))handler {
    NSArray *samples;
    @synchronized(self) {
        if (_started) {
            if (handler)dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{ handler(generatorError(-50)); });
            return;
        }
        _started=YES;
        samples=[_samples copy];
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        @autoreleasepool {
            OSStatus firstError=0;
            for (id item in samples) {
                CMSampleBufferRef sample=(CMSampleBufferRef)item;
                OSStatus status=CMSampleBufferMakeDataReady(sample);
                if (status) {
                    if (status!=kCMSampleBufferError_BufferNotReady)CMSampleBufferSetDataFailed(sample,status);
                    if (!firstError)firstError=status;
                }
            }
            @synchronized(self) {
                if (_cancelled)firstError=kCMSampleBufferError_DataFailed;
                [_samples removeAllObjects];
            }
            if (handler)handler(firstError ? generatorError(firstError) : nil);
        }
    });
    [samples release];
}
- (void)cancel {
    NSArray *samples;
    @synchronized(self) {
        if (_cancelled)return;
        _cancelled=YES;
        samples=[_samples copy];
        [_samples removeAllObjects];
    }
    for (id sample in samples)if (!CMSampleBufferDataIsReady((CMSampleBufferRef)sample))
        CMSampleBufferSetDataFailed((CMSampleBufferRef)sample,kCMSampleBufferError_DataFailed);
    [samples release];
}
- (void)dealloc { [_samples release];[super dealloc]; }
@end

@implementation AVSampleBufferGenerator {
    AVAsset *_asset;
    CMTimebaseRef _timebase;
}
- (instancetype)initWithAsset:(AVAsset *)asset timebase:(CMTimebaseRef)timebase {
    if (!(self=[super init]))return nil;
    if (![asset isKindOfClass:AVAsset.class] || (timebase && CFGetTypeID(timebase)!=CMTimebaseGetTypeID())) {
        [self release];return nil;
    }
    _asset=[asset retain];
    _timebase=(CMTimebaseRef)CFRetain(timebase);
    return self;
}
- (void)dealloc { [_asset release];CFRelease(_timebase);[super dealloc]; }
- (AVSampleBufferGeneratorBatch *)makeBatch {
    return [[[AVSampleBufferGeneratorBatch alloc] mineInitWithGenerator:self] autorelease];
}
- (CMSampleBufferRef)createSampleBufferForRequest:(AVSampleBufferRequest *)request {
    return [self createSampleBufferForRequest:request addingToBatch:nil error:NULL];
}
- (CMSampleBufferRef)createSampleBufferForRequest:(AVSampleBufferRequest *)request error:(NSError **)error {
    return [self createSampleBufferForRequest:request addingToBatch:nil error:error];
}
- (CMSampleBufferRef)createSampleBufferForRequest:(AVSampleBufferRequest *)request
                                  addingToBatch:(AVSampleBufferGeneratorBatch *)batch error:(NSError **)error {
    if (error)*error=nil;
    if (![request isKindOfClass:AVSampleBufferRequest.class]) {
        if (error)*error=generatorError(-50);
        return NULL;
    }
    AVSampleCursor *start=request.startCursor;
    AVSampleCursor *limit=request.limitCursor;
    AVSampleBufferRequestDirection direction=request.direction;
    AVSampleBufferRequestMode mode=request.mode;
    if (!start || start->_asset!=_asset ||
        (limit && (![limit isKindOfClass:AVSampleCursor.class] || limit->_table!=start->_table)) ||
        direction<AVSampleBufferRequestDirectionReverse || direction>AVSampleBufferRequestDirectionForward ||
        mode<AVSampleBufferRequestModeImmediate || mode>AVSampleBufferRequestModeOpportunistic ||
        request.preferredMinSampleCount<0 || request.maxSampleCount<0 ||
        (batch && ![batch isKindOfClass:AVSampleBufferGeneratorBatch.class])) {
        if (error)*error=generatorError(-50);
        return NULL;
    }
    MineAVSampleTable *table=start->_table;
    uint32_t first=start->_position,available=1;
    if (direction==AVSampleBufferRequestDirectionForward) {
        uint32_t end=limit ? limit->_position : table->count-1;
        if (end>=first)available=end-first+1;
    } else if (direction==AVSampleBufferRequestDirectionReverse) {
        uint32_t lower=limit ? limit->_position : 0;
        if (lower<=first)available=first-lower+1;
    }
    uint32_t count=(uint32_t)MIN((uint64_t)available,(uint64_t)MAX(1,request.preferredMinSampleCount));
    if (request.maxSampleCount)count=(uint32_t)MIN((uint64_t)count,(uint64_t)request.maxSampleCount);
    if (direction==AVSampleBufferRequestDirectionReverse)first-=count-1;
    CMSampleTimingInfo *timing=malloc((size_t)count*sizeof(*timing));
    size_t *sizes=malloc((size_t)count*sizeof(*sizes));
    CMSampleBufferRef sample=NULL;
    OSStatus status=kCMSampleBufferError_AllocationFailed;
    if (timing && sizes) {
        for (uint32_t index=0;index<count;++index) {
            mine_reader_sample entry=table->samples[first+index];
            timing[index]=(CMSampleTimingInfo){CMTimeMake(entry.duration,table->timescale),
                CMTimeMake(entry.pts,table->timescale),CMTimeMake(entry.dts,table->timescale)};
            sizes[index]=entry.length;
        }
        status=CMSampleBufferCreateWithMakeDataReadyHandler(NULL,NULL,NO,table->format,count,count,timing,count,sizes,&sample,
            ^OSStatus(CMSampleBufferRef pending){ return loadSampleData(pending,table,first,count); });
    }
    free(timing);free(sizes);
    if (!status) {
        NSArray *attachments=(id)CMSampleBufferGetSampleAttachmentsArray(sample,YES);
        for (uint32_t index=0;index<count;++index)
            [attachments[index] addEntriesFromDictionary:dependencyAttachments(table->samples[first+index])];
        if (numeric(request.overrideTime))CMSampleBufferSetOutputPresentationTimeStamp(sample,request.overrideTime);
        if (batch) {
            if (![batch mineAdd:sample generator:self])status=-50;
        } else if (!_timebase || mode==AVSampleBufferRequestModeImmediate) {
            status=CMSampleBufferMakeDataReady(sample);
        } else {
            dispatch_queue_t queue=dispatch_get_global_queue(mode==AVSampleBufferRequestModeOpportunistic ?
                DISPATCH_QUEUE_PRIORITY_LOW : DISPATCH_QUEUE_PRIORITY_DEFAULT,0);
            id retained=(id)sample;
            dispatch_async(queue,^{
                @autoreleasepool {
                    OSStatus read=CMSampleBufferMakeDataReady((CMSampleBufferRef)retained);
                    if (read && read!=kCMSampleBufferError_BufferNotReady)
                        CMSampleBufferSetDataFailed((CMSampleBufferRef)retained,read);
                }
            });
        }
    }
    if (status) {
        if (error)*error=generatorError(status);
        CFRelease(sample);
        return NULL;
    }
    return sample;
}
+ (void)notifyOfDataReadyForSampleBuffer:(CMSampleBufferRef)sample completionHandler:(void (^)(BOOL,NSError *))handler {
    if (!handler)return;
    mineCMSampleBufferObserveDataReady(sample,^(OSStatus status){
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
            @autoreleasepool { handler(!status,status ? generatorError(status) : nil); }
        });
    });
}
@end
