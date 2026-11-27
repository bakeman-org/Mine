/* SPDX-License-Identifier: MIT -- original bounded ISO BMFF metadata reader. */
#import <AVFoundation/AVFoundation.h>
#import <mine/avasset_inspection.h>
#import "MineAVAssetReaderInternal.h"
#import "../MediaToolbox/ReaderInternal.h"
extern NSArray *MineAVCopyRegisteredTracks(AVURLAsset *,NSURL *,int,CMTime *,CGSize *,MTPluginFormatReaderRef *);
#include <mine/asset_reader_abi.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/stat.h>
#include <unistd.h>

#import "MineMovieBox.h"
#import "MineAVMetadataInternal.h"

static uint32_t trackMediaType(int fd, MovieBox track) {
    MovieBox media, handler;
    uint8_t bytes[12];
    if (!findBox(fd,track,FOURCC('m','d','i','a'),&media) ||
        !findBox(fd,media,FOURCC('h','d','l','r'),&handler) || handler.end-handler.begin<12 ||
        !readAt(fd,handler.begin,bytes,sizeof(bytes))) return 0;
    return big32(bytes+8);
}

static BOOL trackSize(int fd, MovieBox track, CGSize *size) {
    MovieBox header;
    uint8_t bytes[96];
    if (!findBox(fd,track,FOURCC('t','k','h','d'),&header) || header.end-header.begin<84 ||
        !readAt(fd,header.begin,bytes,1)) return NO;
    unsigned offset = bytes[0] == 0 ? 76 : 88;
    if (bytes[0]>1 || header.end-header.begin<offset+8 || !readAt(fd,header.begin,bytes,offset+8)) return NO;
    CGFloat width=(CGFloat)big32(bytes+offset)/65536, height=(CGFloat)big32(bytes+offset+4)/65536;
    if (width<=0 || height<=0) return NO;
    *size=NSMakeSize(width,height);
    return YES;
}

static BOOL movieInfo(int fd, CMTime *duration, CGSize *size,
                      MineAVAssetTrackInventory *inventory) {
    struct stat st;
    if (fstat(fd,&st) || !S_ISREG(st.st_mode) || st.st_size<8) return NO;
    MovieBox file={0,(uint64_t)st.st_size,0}, movie, header, data, fragment;
    uint8_t bytes[32];
    if (!findBox(fd,file,FOURCC('m','o','o','v'),&movie) ||
        findBox(fd,movie,FOURCC('m','v','e','x'),&fragment) ||
        !findBox(fd,file,FOURCC('m','d','a','t'),&data) || data.begin==data.end ||
        !findBox(fd,movie,FOURCC('m','v','h','d'),&header) || header.end-header.begin<20 ||
        !readAt(fd,header.begin,bytes,20) || bytes[0]>1) return NO;
    BOOL wide=bytes[0]==1;
    if (wide && (header.end-header.begin<32 || !readAt(fd,header.begin,bytes,32))) return NO;
    uint32_t scale=big32(bytes+(wide?20:12));
    uint64_t ticks=wide ? big64(bytes+24) : big32(bytes+16);
    if (!scale || scale>INT32_MAX || !ticks || ticks>INT64_MAX || (!wide && ticks==UINT32_MAX)) return NO;
    unsigned videoTracks=0;
    BOOL foundSize=NO, ordinary=YES;
    uint64_t position=movie.begin;
    for (unsigned count=0; position<movie.end && count<4096; count++) {
        MovieBox track;
        if (!boxAt(fd,position,movie.end,&track)) break;
        position=track.end;
        if (track.kind!=FOURCC('t','r','a','k')) continue;
        switch (trackMediaType(fd,track)) {
        case FOURCC('v','i','d','e'):
            videoTracks++;
            if (!foundSize) foundSize=trackSize(fd,track,size);
            break;
        case FOURCC('s','o','u','n'):
        case FOURCC('t','e','x','t'):
        case FOURCC('s','b','t','l'):
        case FOURCC('s','u','b','t'):
        case FOURCC('t','m','c','d'):
        case FOURCC('c','l','c','p'):
            break;
        default:
            ordinary=NO;
            break;
        }
    }
    if (!foundSize) return NO;
    if (ordinary && position==movie.end && videoTracks==1)
        *inventory=MineAVAssetTrackInventoryOrdinaryMovie;
    *duration=CMTimeMake((int64_t)ticks,(int32_t)scale);
    return YES;
}

/* Audio-only MP4/M4A, WAV, AIFF and other enabled media containers share the
 * same source-built demuxer as AVAssetReader. Requiring an ISO movie video
 * header here would incorrectly reject ordinary audio assets before export. */
static BOOL demuxInfo(int fd,CMTime *duration,CGSize *size) {
    mine_reader_track *tracks=NULL;uint32_t count=0;
    int32_t status=mine_host_asset_reader_probe(fd,&tracks,&count);
    if(status || !count){free(tracks);return NO;}
    *duration=kCMTimeInvalid;*size=NSZeroSize;
    for(uint32_t i=0;i<count;++i) {
        mine_reader_track t=tracks[i];
        if(t.media_type=='vide' && size->width==0)*size=NSMakeSize(t.width,t.height);
        if(t.duration.valid && t.duration.scale>0) {
            CMTime end=CMTimeMake(t.duration.value,t.duration.scale);
            if(t.start.valid && t.start.scale>0 && t.start.value>0)end=CMTimeAdd(end,CMTimeMake(t.start.value,t.start.scale));
            if(!CMTIME_IS_VALID(*duration) || CMTimeCompare(end,*duration)>0)*duration=end;
        }
    }
    free(tracks);return YES;
}

@interface AVAsset ()
- (CMTime)mineKnownDuration;
@end

static NSError *assetPropertyError(NSString *key) {
    BOOL duration = [key isEqualToString:@"duration"];
    BOOL tracks = [key isEqualToString:@"tracks"];
    NSString *reason = duration ? @"The asset has no loaded duration."
                                : tracks ? @"The asset tracks could not be read."
                                : @"This asset does not provide the requested property.";
    return [NSError errorWithDomain:AVFoundationErrorDomain
                              code:(duration || tracks) ? -11800 : -11838
                          userInfo:@{NSLocalizedDescriptionKey: reason}];
}

@implementation AVAsset {
    BOOL _mineDurationRequested;
}
+ (instancetype)assetWithURL:(NSURL *)url { return (id)[AVURLAsset URLAssetWithURL:url options:nil]; }
- (NSArray *)tracksWithMediaType:(NSString *)mediaType { (void)mediaType;return nil; }
- (NSArray *)tracks { return @[]; }
- (NSArray *)metadata { return @[]; }
- (NSArray *)commonMetadata { return mineAVCommonMetadata(self.metadata); }
- (NSArray *)availableMetadataFormats { return mineAVMetadataFormats(self.metadata); }
- (NSArray *)metadataForFormat:(NSString *)format { return mineAVMetadataForFormat(self.metadata, format); }
- (AVAssetTrack *)trackWithTrackID:(CMPersistentTrackID)trackID {for(AVAssetTrack *track in self.tracks)if(track.trackID==trackID)return track;return nil;}
- (CMTime)duration { return kCMTimeInvalid; }
- (CGSize)naturalSize { return NSZeroSize; }
- (BOOL)isPlayable {
    for (AVAssetTrack *track in self.tracks) {
        NSDictionary *settings = nil;
        if ([track.mediaType isEqual:AVMediaTypeVideo])
            settings = @{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)};
        else if ([track.mediaType isEqual:AVMediaTypeAudio])
            settings = @{AVFormatIDKey:@(kAudioFormatLinearPCM)};
        if (!settings) continue;
        AVAssetReader *reader = [[AVAssetReader alloc] initWithAsset:self error:NULL];
        AVAssetReaderTrackOutput *output = [[AVAssetReaderTrackOutput alloc] initWithTrack:track outputSettings:settings];
        BOOL playable = NO;
        if ([reader canAddOutput:output]) {
            [reader addOutput:output];
            playable = [reader startReading];
            [reader cancelReading];
        }
        [output release]; [reader release];
        if (playable) return YES;
    }
    return NO;
}
- (CMTime)mineKnownDuration { return kCMTimeInvalid; }
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError **)outError {
    if (outError) *outError = nil;
    if ([key isEqual:@"playable"]) return AVKeyValueStatusLoaded;
    if ([key isEqual:@"tracks"]) return AVKeyValueStatusLoaded;
    if ([@[@"metadata", @"commonMetadata", @"availableMetadataFormats"] containsObject:key]) {
        return self.metadata ? AVKeyValueStatusLoaded : AVKeyValueStatusFailed;
    }
    if (![key isKindOfClass:NSString.class] || ![key isEqualToString:@"duration"]) {
        if (outError) *outError = assetPropertyError(nil);
        return AVKeyValueStatusFailed;
    }
    if (CMTIME_IS_VALID([self mineKnownDuration])) return AVKeyValueStatusLoaded;
    BOOL requested;
    @synchronized(self) { requested = _mineDurationRequested; }
    if (!requested) return AVKeyValueStatusUnknown;
    if (outError) *outError = assetPropertyError(key);
    return AVKeyValueStatusFailed;
}
- (void)loadValuesAsynchronouslyForKeys:(NSArray<NSString *> *)keys
                      completionHandler:(void (^)(void))handler {
    // The file reader resolves duration during asset creation. Every supported
    // request is ready, or fails immediately without another file read.
    if (!CMTIME_IS_VALID([self mineKnownDuration]) && [keys containsObject:@"duration"]) {
        @synchronized(self) { _mineDurationRequested = YES; }
    }
    if (handler) handler();
}
@end

@interface AVURLAsset ()
- (instancetype)mineInitWithURL:(NSURL *)url descriptor:(int)fd;
- (NSArray *)mineLoadTracks;
- (NSArray *)mineFinishLoadingTracks;
@end

@implementation AVURLAsset {
    NSURL *_URL;
    NSArray *_readerTracks;
    NSCondition *_trackCondition;
    AVKeyValueStatus _trackStatus;
    NSMutableArray *_trackCompletions;
    MTPluginFormatReaderRef _formatReader;
    NSArray *_fileMetadata;
    CMTime _duration;
    CGSize _naturalSize;
    MineAVAssetTrackInventory _trackInventory;
    BOOL _playabilityChecked, _playable;
}
@synthesize URL=_URL, duration=_duration, naturalSize=_naturalSize;

+ (instancetype)URLAssetWithURL:(NSURL *)url options:(NSDictionary *)options {
    return [[[self alloc] initWithURL:url options:options] autorelease];
}
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
    if (!url.isFileURL || (options && ![options isKindOfClass:NSDictionary.class])) { [self release]; return nil; }
    for(id key in options) {
        if(![key isEqual:AVURLAssetPreferPreciseDurationAndTimingKey] || ![options[key]isKindOfClass:NSNumber.class]){[self release];return nil;}
    }
    int fd=open(url.path.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK);
    if(fd<0){[self release];return nil;}
    id result=[self mineInitWithURL:url descriptor:fd];
    close(fd);
    return result;
}
- (instancetype)mineInitWithURL:(NSURL *)url descriptor:(int)fd {
    if (!(self=[super init])) return nil;
    if (!url.isFileURL) { [self release]; return nil; }
    if (!movieInfo(fd,&_duration,&_naturalSize,&_trackInventory) && !demuxInfo(fd,&_duration,&_naturalSize)) {
        _readerTracks=MineAVCopyRegisteredTracks(self,url,fd,&_duration,&_naturalSize,&_formatReader);
        if (!_readerTracks) { [self release]; return nil; }
    }
    _URL=[url retain];
    _trackCondition = [NSCondition new];
    if (!_trackCondition) { [self release]; return nil; }
    if (_readerTracks) _trackStatus = AVKeyValueStatusLoaded;
    return self;
}
- (NSArray *)mineLoadTracks {
    if (!_trackCondition) return nil;
    [_trackCondition lock];
    while (_trackStatus == AVKeyValueStatusLoading) [_trackCondition wait];
    if (_trackStatus != AVKeyValueStatusUnknown) {
        NSArray *tracks = [_readerTracks retain];
        [_trackCondition unlock];
        return [tracks autorelease];
    }
    _trackStatus = AVKeyValueStatusLoading;
    [_trackCondition unlock];
    return [self mineFinishLoadingTracks];
}

- (NSArray *)mineFinishLoadingTracks {
    NSArray *tracks = nil;
    @try {
        tracks = mineAVAssetCopyTracks(self);
    } @finally {
        [_trackCondition lock];
        _readerTracks = tracks;
        _trackStatus = tracks ? AVKeyValueStatusLoaded : AVKeyValueStatusFailed;
        NSArray *completions = _trackCompletions;
        _trackCompletions = nil;
        [_trackCondition broadcast];
        [_trackCondition unlock];
        if (completions.count) {
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                @autoreleasepool {
                    for (void (^complete)(void) in completions) complete();
                }
            });
        }
        [completions release];
    }
    return [[tracks retain] autorelease];
}
- (NSArray *)tracks {
    return [self mineLoadTracks] ?: @[];
}
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError **)outError {
    if (![key isEqual:@"tracks"]) return [super statusOfValueForKey:key error:outError];
    [_trackCondition lock];
    AVKeyValueStatus status = _trackCondition ? _trackStatus : AVKeyValueStatusFailed;
    [_trackCondition unlock];
    if (outError) *outError = status == AVKeyValueStatusFailed ? assetPropertyError(key) : nil;
    return status;
}
- (void)loadValuesAsynchronouslyForKeys:(NSArray<NSString *> *)keys
                      completionHandler:(void (^)(void))handler {
    if (![keys containsObject:@"tracks"]) {
        [super loadValuesAsynchronouslyForKeys:keys completionHandler:handler];
        return;
    }
    [super loadValuesAsynchronouslyForKeys:keys completionHandler:nil];

    [_trackCondition lock];
    AVKeyValueStatus status = _trackCondition ? _trackStatus : AVKeyValueStatusFailed;
    BOOL start = status == AVKeyValueStatusUnknown;
    if (start || status == AVKeyValueStatusLoading) {
        if (handler) {
            if (!_trackCompletions) _trackCompletions = [NSMutableArray new];
            id completion = [handler copy];
            [_trackCompletions addObject:completion];
            [completion release];
        }
        if (start) _trackStatus = AVKeyValueStatusLoading;
    }
    [_trackCondition unlock];

    if (!start) {
        if (status != AVKeyValueStatusLoading && handler)
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), handler);
        return;
    }
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            @try { [self mineFinishLoadingTracks]; }
            @catch (NSException *exception) { (void)exception; }
        }
    });
}
- (BOOL)isPlayable {
    @synchronized(self) {
        if (!_playabilityChecked) { _playable = [super isPlayable]; _playabilityChecked = YES; }
        return _playable;
    }
}
- (NSArray *)metadata {
    @synchronized(self) {
        if (!_fileMetadata) _fileMetadata = [mineAVReadMetadata(_URL, -1, 0) retain];
        return _fileMetadata ?: @[];
    }
}
- (NSArray *)tracksWithMediaType:(NSString *)mediaType {
    if(![mediaType isKindOfClass:NSString.class])return nil;
    NSArray *tracks = [self mineLoadTracks];
    if (!tracks) return nil;
    NSMutableArray *found = [NSMutableArray array];
    for (AVAssetTrack *track in tracks)
        if ([track.mediaType isEqualToString:mediaType]) [found addObject:track];
    return [[found copy] autorelease];
}
- (CMTime)mineKnownDuration { return _duration; }
- (MineAVAssetTrackInventory)mineTrackInventory { return _trackInventory; }
- (void)dealloc { if (_formatReader) CFRelease(_formatReader); [_readerTracks release]; [_trackCondition release]; [_trackCompletions release]; [_fileMetadata release]; [_URL release]; [super dealloc]; }
@end
