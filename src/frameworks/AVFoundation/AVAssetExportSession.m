/* SPDX-License-Identifier: MIT -- packet-preserving and rendered asynchronous asset export. */
#import <AVFoundation/AVFoundation.h>
#import <dispatch/dispatch.h>
#import <VideoToolbox/VideoToolbox.h>
#import "MineAVCompositionInternal.h"
#import <AudioToolbox/AudioToolbox.h>
#include <math.h>
#include <mine/asset_export_abi.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static uint32_t exportType(NSString *type) {
    if([type isEqual:AVFileTypeQuickTimeMovie])return MINE_EXPORT_MOV;
    if([type isEqual:AVFileTypeMPEG4])return MINE_EXPORT_MP4;
    if([type isEqual:AVFileTypeAppleM4A])return MINE_EXPORT_M4A;
    if([type isEqual:AVFileTypeWAVE])return MINE_EXPORT_WAVE;
    return 0;
}
static int inputDescriptor(AVAsset *asset) {
    if(![asset isKindOfClass:AVURLAsset.class])return -1;
    NSURL *url=((AVURLAsset *)asset).URL;
    if(!url.isFileURL || (url.host.length && ![url.host.lowercaseString isEqual:@"localhost"]))return -1;
    return open(url.fileSystemRepresentation,O_RDONLY|O_CLOEXEC|O_NONBLOCK);
}
static NSArray *fileTypes(AVAsset *asset) {
    int fd=inputDescriptor(asset);if(fd<0)return @[];
    uint32_t mask=mine_host_asset_export_types(fd);close(fd);
    NSMutableArray *types=[NSMutableArray array];
    for(NSString *type in @[AVFileTypeQuickTimeMovie,AVFileTypeMPEG4,AVFileTypeAppleM4A,AVFileTypeWAVE])
        if(mask&exportType(type))[types addObject:type];
    return [[types copy]autorelease];
}
static NSError *exportError(NSInteger code,NSString *message,NSError *underlying) {
    NSMutableDictionary *info=[NSMutableDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey];
    if(underlying)info[NSUnderlyingErrorKey]=underlying;
    return [NSError errorWithDomain:AVFoundationErrorDomain code:code userInfo:info];
}
static NSError *posixExportError(int code,NSString *message) {
    return exportError(code==EEXIST?-11823:-11800,message,[NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil]);
}
static NSError *bridgeExportError(int32_t status) {
    return exportError(status==MINE_EXPORT_UNSUPPORTED?-11838:-11800,
        status==MINE_EXPORT_UNSUPPORTED?@"The requested container cannot preserve the asset's compressed media.":@"The media export could not be completed.",nil);
}
static BOOL exportTime(CMTime time) {
    return CMTIME_IS_VALID(time) && !(time.flags & kCMTimeFlags_ImpliedValueFlagsMask) &&
        time.timescale>0 && !time.epoch && time.value>=0;
}
static NSArray *enabledTracks(AVAsset *asset,NSString *type) {
    NSMutableArray *tracks=[NSMutableArray array];
    for(AVAssetTrack *track in [asset tracksWithMediaType:type])
        if(![track isKindOfClass:AVCompositionTrack.class] || [(AVCompositionTrack *)track isEnabled])[tracks addObject:track];
    return tracks;
}
@interface AVAssetTrack (MineExportAudioFormat)
- (uint32_t)mineAudioChannels;
- (uint32_t)mineAudioSampleRate;
@end
static NSArray *renderPresets(void) {
    if(!mine_host_asset_export_aac_available())return @[AVAssetExportPresetHighestQuality];
    return @[AVAssetExportPresetHighestQuality,AVAssetExportPresetMediumQuality,AVAssetExportPreset960x540,AVAssetExportPreset1280x720,AVAssetExportPresetAppleM4A];
}
static CGSize presetBounds(NSString *preset) {
    if([preset isEqual:AVAssetExportPreset960x540])return CGSizeMake(960,540);
    if([preset isEqual:AVAssetExportPreset1280x720] || [preset isEqual:AVAssetExportPresetMediumQuality])return CGSizeMake(1280,720);
    return CGSizeZero;
}
static CGSize outputSize(NSString *preset,CGSize logical,double *renderScale) {
    CGSize bounds=presetBounds(preset);double scale=*renderScale;
    if(bounds.width && logical.width>0 && logical.height>0) {
        if(logical.width<logical.height)bounds=CGSizeMake(bounds.height,bounds.width);
        scale=fmin(scale,fmin(bounds.width/logical.width,bounds.height/logical.height));
    }
    *renderScale=scale;
    CGSize size=CGSizeMake(round(logical.width*scale),round(logical.height*scale));
    if(bounds.width){size.width=2*floor(size.width/2);size.height=2*floor(size.height/2);}
    return size;
}
static void sourceAudioFormat(NSArray *tracks,uint32_t *rate,uint32_t *channels) {
    uint32_t layout=0,sampleRate=0;
    for(AVAssetTrack *track in tracks) {
        NSArray *sources=[track isKindOfClass:AVCompositionTrack.class]?[(AVCompositionTrack *)track segments]:@[track];
        for(id entry in sources) {
            AVAssetTrack *source=[entry isKindOfClass:AVCompositionTrackSegment.class]?[entry mineSourceTrack]:entry;
            if(!source)continue;
            layout=MAX(layout,source.mineAudioChannels);
            uint32_t value=source.mineAudioSampleRate;
            if(value && !sampleRate)sampleRate=value;else if(value && value!=sampleRate)sampleRate=48000;
        }
    }
    NSArray *rates=@[@7350,@8000,@11025,@12000,@16000,@22050,@24000,@32000,@44100,@48000,@64000,@88200,@96000];
    *rate=[rates containsObject:@(sampleRate)]?sampleRate:48000;*channels=layout==1?1:2;
}
static void capabilityFrame(void *context,void *frame,OSStatus status,VTEncodeInfoFlags flags,CMSampleBufferRef sample) {
    (void)context;(void)frame;(void)status;(void)flags;(void)sample;
}
static NSArray *renderTypes(AVAsset *asset,AVVideoComposition *composition,NSString *preset,BOOL checkEncoder) {
    if(composition && ![composition isKindOfClass:AVVideoComposition.class])return @[];
    if(![asset isKindOfClass:AVURLAsset.class] && ![asset isKindOfClass:AVComposition.class])return @[];
    if(!exportTime(asset.duration) || !asset.duration.value)return @[];
    NSArray *videos=enabledTracks(asset,AVMediaTypeVideo),*audio=enabledTracks(asset,AVMediaTypeAudio);
    for(AVAssetTrack *track in audio)if([track isKindOfClass:AVCompositionTrack.class])
        for(AVCompositionTrackSegment *clip in [(AVCompositionTrack *)track segments])
            if(!clip.empty && CMTimeCompare(clip.timeMapping.source.duration,clip.timeMapping.target.duration))return @[];
    if([preset isEqual:AVAssetExportPresetAppleM4A])return audio.count && mine_host_asset_export_aac_available()?@[AVFileTypeAppleM4A]:@[];
    if(!videos.count)return [preset isEqual:AVAssetExportPresetHighestQuality] && audio.count && !composition?@[AVFileTypeQuickTimeMovie]:@[];
    CGSize size=composition?composition.renderSize:asset.naturalSize;
    double scale=composition?composition.renderScale:1;
    CGSize dimensions=outputSize(preset,size,&scale);double width=dimensions.width,height=dimensions.height;
    if(!(width>=2 && height>=2 && width<=16384 && height<=16384) || ((int)width&1) || ((int)height&1))return @[];
    if(checkEncoder) {
        VTCompressionSessionRef session=NULL;
        NSDictionary *attributes=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)};
        OSStatus status=VTCompressionSessionCreate(NULL,(int)width,(int)height,kCMVideoCodecType_H264,NULL,(CFDictionaryRef)attributes,NULL,capabilityFrame,NULL,&session);
        if(!status)status=VTCompressionSessionPrepareToEncodeFrames(session);
        if(session){VTCompressionSessionInvalidate(session);CFRelease(session);}
        if(status)return @[];
    }
    return audio.count && !mine_host_asset_export_aac_available()?@[AVFileTypeQuickTimeMovie]:@[AVFileTypeQuickTimeMovie,AVFileTypeMPEG4];
}
static AVVideoComposition *defaultVideoComposition(AVAsset *asset,NSArray *tracks) {
    AVMutableVideoComposition *video=[AVMutableVideoComposition videoComposition];
    video.renderSize=asset.naturalSize;video.renderScale=1;
    double rate=0;
    NSMutableArray *layers=[NSMutableArray arrayWithCapacity:tracks.count];
    for(AVAssetTrack *track in tracks) {
        AVMutableVideoCompositionLayerInstruction *layer=[AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:track];
        if([track isKindOfClass:AVCompositionTrack.class])
            [layer setTransform:[(AVCompositionTrack *)track preferredTransform] atTime:kCMTimeZero];
        [layers addObject:layer];rate=fmax(rate,track.nominalFrameRate);
    }
    if(!(rate>=1 && rate<=240))rate=30;
    video.frameDuration=CMTimeMakeWithSeconds(1/rate,600000);
    AVMutableVideoCompositionInstruction *instruction=[AVMutableVideoCompositionInstruction videoCompositionInstruction];
    instruction.timeRange=CMTimeRangeMake(kCMTimeZero,asset.duration);instruction.layerInstructions=layers;
    video.instructions=@[instruction];return video;
}
static AVAssetReader *startReader(AVAsset *asset,AVAssetReaderOutput *output,CMTimeRange range,NSError **error) {
    AVAssetReader *reader=[AVAssetReader assetReaderWithAsset:asset error:error];
    if(!reader)return nil;
    if(!output || ![reader canAddOutput:output]){*error=exportError(-11838,@"The source tracks cannot produce the requested export format.",nil);return nil;}
    reader.timeRange=range;[reader addOutput:output];
    if(![reader startReading]){*error=reader.error;return nil;}
    return reader;
}
@implementation AVAssetExportSession {
    AVAsset *_asset;
    NSString *_presetName;
    AVAssetExportSessionStatus _status;
    float _progress;
    NSError *_error;
    BOOL _cancelRequested;
}
@synthesize asset=_asset,presetName=_presetName;
+ (NSArray *)allExportPresets { return [@[AVAssetExportPresetPassthrough]arrayByAddingObjectsFromArray:renderPresets()]; }
+ (NSArray *)exportPresetsCompatibleWithAsset:(AVAsset *)asset {
    NSMutableArray *presets=[NSMutableArray array];
    if(fileTypes(asset).count)[presets addObject:AVAssetExportPresetPassthrough];
    for(NSString *preset in renderPresets())if(renderTypes(asset,nil,preset,YES).count)[presets addObject:preset];
    return presets;
}
+ (void)determineCompatibilityOfExportPreset:(NSString *)preset withAsset:(AVAsset *)asset
                            outputFileType:(NSString *)type completionHandler:(void (^)(BOOL))handler {
    if(!handler)return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
        handler(([preset isEqual:AVAssetExportPresetPassthrough] && [fileTypes(asset)containsObject:type]) ||
                ([renderPresets()containsObject:preset] && [renderTypes(asset,nil,preset,YES)containsObject:type]));
    }});
}
+ (instancetype)exportSessionWithAsset:(AVAsset *)asset presetName:(NSString *)preset {
    return [[[self alloc]initWithAsset:asset presetName:preset]autorelease];
}
- (instancetype)initWithAsset:(AVAsset *)asset presetName:(NSString *)preset {
    if(!(self=[super init]))return nil;
    if(!([asset isKindOfClass:AVURLAsset.class] && [preset isEqual:AVAssetExportPresetPassthrough]) &&
       !(([asset isKindOfClass:AVURLAsset.class] || [asset isKindOfClass:AVComposition.class]) && [renderPresets()containsObject:preset])){[self release];return nil;}
    _asset=[asset retain];_presetName=[preset copy];_timeRange=CMTimeRangeMake(kCMTimeZero,kCMTimePositiveInfinity);
    return self;
}
- (NSArray *)supportedFileTypes { return [_presetName isEqual:AVAssetExportPresetPassthrough]?fileTypes(_asset):renderTypes(_asset,_videoComposition,_presetName,YES); }
- (AVAssetExportSessionStatus)status { @synchronized(self){return _status;} }
- (float)progress { @synchronized(self){return _progress;} }
- (NSError *)error { @synchronized(self){return [[_error retain]autorelease];} }
- (int64_t)estimatedOutputFileLength {
    int fd=inputDescriptor(_asset);if(fd<0)return 0;struct stat st;int result=fstat(fd,&st);close(fd);return result?0:st.st_size;
}
- (void)determineCompatibleFileTypesWithCompletionHandler:(void (^)(NSArray<NSString *> *))handler {
    if(!handler)return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{handler(self.supportedFileTypes);}});
}
- (BOOL)mineFinish:(NSError *)error {
    @synchronized(self) {
        if(_cancelRequested)_status=AVAssetExportSessionStatusCancelled;
        else if(error){_status=AVAssetExportSessionStatusFailed;_error=[error retain];}
        else {_status=AVAssetExportSessionStatusCompleted;_progress=1;}
        return _status==AVAssetExportSessionStatusCancelled;
    }
}
- (BOOL)mineCancelled { @synchronized(self){return _cancelRequested;} }
- (BOOL)mineRenderVideo:(AVAssetReaderOutput *)video to:(AVAssetWriterInput *)videoInput
                  audio:(AVAssetReaderOutput *)audio to:(AVAssetWriterInput *)audioInput range:(CMTimeRange)range {
    CMSampleBufferRef v=NULL,a=NULL;
    BOOL videoDone=!video,audioDone=!audio,valid=YES;
    @try {
        while(valid && ![self mineCancelled]) {
            @autoreleasepool {
                if(!videoDone && !v){v=[video copyNextSampleBuffer];videoDone=!v;}
                if(!audioDone && !a){a=[audio copyNextSampleBuffer];audioDone=!a;}
                if(videoDone && audioDone)break;
                BOOL takeVideo=v && (!a || CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(v),CMSampleBufferGetPresentationTimeStamp(a))<=0);
                CMSampleBufferRef sample=takeVideo?v:a;
                valid=[(takeVideo?videoInput:audioInput) appendSampleBuffer:sample];
                if(valid) {
                    CMTime end=CMTimeAdd(CMSampleBufferGetPresentationTimeStamp(sample),CMSampleBufferGetDuration(sample));
                    double fraction=CMTimeGetSeconds(CMTimeSubtract(end,range.start))/CMTimeGetSeconds(range.duration);
                    @synchronized(self){if(isfinite(fraction))_progress=fmax(_progress,fmin(.999,fraction));}
                }
                if(takeVideo){CFRelease(v);v=NULL;}else{CFRelease(a);a=NULL;}
            }
        }
    } @finally {if(v)CFRelease(v);if(a)CFRelease(a);}
    return valid;
}
- (void)mineRenderAsset:(AVAsset *)asset video:(AVVideoComposition *)video audio:(AVAudioMix *)mix
                    url:(NSURL *)url type:(NSString *)type range:(CMTimeRange)range optimize:(BOOL)optimize
     unsupportedOptions:(BOOL)unsupported {
    NSError *error=nil;AVAssetWriter *writer=nil;AVAssetReader *videoReader=nil,*audioReader=nil;
    @try {
        if(!url.isFileURL || (url.host.length && ![url.host.lowercaseString isEqual:@"localhost"]) || !url.path.length)
            error=exportError(-11800,@"A local output file URL is required.",nil);
        if(!error && unsupported)
            error=exportError(-11838,@"The export settings, custom metadata or file-length limit are unavailable for this preset.",nil);
        if(!error && (![renderTypes(asset,video,_presetName,NO)containsObject:type] || !exportTime(range.start)))
            error=exportError(-11838,@"The asset, file type or starting time is unavailable for this preset.",nil);
        if(!error) {
            CMTime remaining=CMTimeSubtract(asset.duration,range.start);
            if((range.duration.flags&kCMTimeFlags_PositiveInfinity) || (exportTime(range.duration) && CMTimeCompare(range.duration,remaining)>0))range.duration=remaining;
            if(!exportTime(range.duration) || range.duration.value<=0)error=exportError(-11838,@"The export time range must intersect the asset.",nil);
        }
        if(!error && ![self mineCancelled]) {
            NSArray *videos=enabledTracks(asset,AVMediaTypeVideo),*audios=enabledTracks(asset,AVMediaTypeAudio);
            if([_presetName isEqual:AVAssetExportPresetAppleM4A])videos=@[];
            AVAssetReaderOutput *videoOutput=nil;AVAssetReaderAudioMixOutput *audioOutput=nil;
            AVAssetWriterInput *videoInput=nil,*audioInput=nil;
            writer=[AVAssetWriter assetWriterWithURL:url fileType:type error:&error];writer.shouldOptimizeForNetworkUse=optimize;
            if(!error && videos.count) {
                AVAssetTrack *single=videos.firstObject;
                BOOL direct=!video && videos.count==1 && [asset isKindOfClass:AVURLAsset.class] &&
                    CMTimeCompare(range.start,kCMTimeZero)==0 && CMTimeCompare(single.timeRange.start,kCMTimeZero)==0 &&
                    CMTimeCompare(range.duration,single.timeRange.duration)==0;
                if(!video)video=defaultVideoComposition(asset,videos);
                double scale=video.renderScale;CGSize size=outputSize(_presetName,video.renderSize,&scale);
                if(scale!=video.renderScale || round(video.renderSize.width*scale)!=size.width || round(video.renderSize.height*scale)!=size.height) {
                    AVMutableVideoComposition *scaled=[[video mutableCopy]autorelease];scaled.renderScale=(float)scale;
                    scaled.renderSize=CGSizeMake(size.width/scaled.renderScale,size.height/scaled.renderScale);video=scaled;direct=NO;
                }
                if(direct) {
                    NSDictionary *surface=@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
                        (id)kCVPixelBufferMetalCompatibilityKey:@YES};
                    videoOutput=[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:single outputSettings:surface];
                    videoReader=startReader(asset,videoOutput,range,&error);
                    if(!videoReader) {
                        error=nil;
                        videoOutput=[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:single outputSettings:
                            @{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)}];
                        videoReader=startReader(asset,videoOutput,range,&error);
                    }
                }else {
                    AVAssetReaderVideoCompositionOutput *composed=[AVAssetReaderVideoCompositionOutput assetReaderVideoCompositionOutputWithVideoTracks:videos
                        videoSettings:@{(id)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)}];
                    composed.videoComposition=video;videoOutput=composed;videoReader=startReader(asset,videoOutput,range,&error);
                }
                NSDictionary *settings=@{AVVideoCodecKey:AVVideoCodecTypeH264,AVVideoWidthKey:@(lround(video.renderSize.width*video.renderScale)),
                    AVVideoHeightKey:@(lround(video.renderSize.height*video.renderScale)),AVVideoCompressionPropertiesKey:
                    @{AVVideoExpectedSourceFrameRateKey:@(1/CMTimeGetSeconds(video.frameDuration)),AVVideoQualityKey:@([_presetName isEqual:AVAssetExportPresetMediumQuality]?.55:.9)}};
                videoInput=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
                videoInput.mediaTimeScale=60000;
                if(!error && [writer canAddInput:videoInput])[writer addInput:videoInput];
                else if(!error)error=exportError(-11838,@"The video encoder does not accept the requested output settings.",nil);
            }
            if(!error && audios.count) {
                BOOL aac=![type isEqual:AVFileTypeQuickTimeMovie] || ![_presetName isEqual:AVAssetExportPresetHighestQuality];
                uint32_t rate=48000,channels=2;if(aac)sourceAudioFormat(audios,&rate,&channels);
                NSDictionary *pcm=@{AVFormatIDKey:@(kAudioFormatLinearPCM),AVSampleRateKey:@(rate),AVNumberOfChannelsKey:@(channels),AVLinearPCMBitDepthKey:@16};
                unsigned perChannel=[_presetName isEqual:AVAssetExportPresetMediumQuality]?64000:96000;
                NSDictionary *encoding=aac?@{AVFormatIDKey:@(kAudioFormatMPEG4AAC),AVSampleRateKey:@(rate),AVNumberOfChannelsKey:@(channels),
                    AVEncoderBitRateKey:@(MIN(perChannel*channels,6*rate*channels))}:pcm;
                audioOutput=[AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:audios audioSettings:pcm];audioOutput.audioMix=mix;
                audioReader=startReader(asset,audioOutput,range,&error);
                audioInput=[AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:encoding];
                if(!error && [writer canAddInput:audioInput])[writer addInput:audioInput];
                else if(!error)error=exportError(-11838,@"The output container does not accept the mixed audio.",nil);
            }
            if(!error && ![self mineCancelled]) {
                if(![writer startWriting])error=writer.error;
                else {
                    [writer startSessionAtSourceTime:range.start];
                    @synchronized(self){if(!_cancelRequested)_status=AVAssetExportSessionStatusExporting;}
                    BOOL wrote=[self mineRenderVideo:videoOutput to:videoInput audio:audioOutput to:audioInput range:range];
                    error=videoReader.error?:audioReader.error?:writer.error;
                    if(!wrote && !error)error=exportError(-11800,@"A rendered sample could not be appended to the export.",nil);
                    if(!error && ![self mineCancelled] && ![writer finishWriting])error=writer.error?:exportError(-11800,@"The output movie could not be finalized.",nil);
                }
            }
        }
    } @catch(NSException *exception) {error=exportError(-11800,exception.reason,nil);}
    [videoReader cancelReading];[audioReader cancelReading];
    if(writer.status==AVAssetWriterStatusWriting)[writer cancelWriting];
    BOOL cancelled=[self mineFinish:error];
    if(cancelled && writer.status==AVAssetWriterStatusCompleted)unlink(url.fileSystemRepresentation);
}
- (void)mineRunExport {
    NSError *error=nil;int source=-1,target=-1;void *native=NULL;BOOL created=NO;
    NSURL *url=[_outputURL copy];NSString *type=[_outputFileType copy];
    // A packet-preserving exporter must not silently omit composition, mixing,
    // exact non-keyframe trims, or newly supplied metadata. These requests need
    // the transcoding/composition path and report an explicit AVFoundation error.
    BOOL whole=CMTIME_IS_VALID(_timeRange.start) && CMTimeCompare(_timeRange.start,kCMTimeZero)==0 &&
        ((_timeRange.duration.flags&kCMTimeFlags_PositiveInfinity) ||
         (CMTIME_IS_VALID(_asset.duration) && CMTIME_IS_VALID(_timeRange.duration) && CMTimeCompare(_timeRange.duration,_asset.duration)==0));
    if(!url.isFileURL || !url.path.length || (url.host.length && ![url.host.lowercaseString isEqual:@"localhost"]) || !exportType(type))
        error=exportError(-11800,@"A supported output file type and local file URL are required.",nil);
    else if(!whole || _audioMix || _videoComposition || _metadata.count || _fileLengthLimit)
        error=exportError(-11838,@"This export request requires media transformation beyond packet-preserving export.",nil);
    if(!error) {
        source=inputDescriptor(_asset);
        if(source<0)error=posixExportError(errno,@"The source asset could not be opened.");
    }
    @synchronized(self){if(_cancelRequested)error=exportError(-11847,@"The export was cancelled.",nil);}
    if(!error) {
        target=open(url.fileSystemRepresentation,O_RDWR|O_CREAT|O_EXCL|O_CLOEXEC,0666);
        if(target<0)error=posixExportError(errno,@"The output file could not be created.");else created=YES;
    }
    if(!error) {
        uint32_t flags=_shouldOptimizeForNetworkUse?MINE_EXPORT_OPTIMIZE_NETWORK:0;
        int32_t status=mine_host_asset_export_open(source,target,exportType(type),flags,&native);
        if(status)error=bridgeExportError(status);
    }
    if(!error) {
        @synchronized(self){if(!_cancelRequested)_status=AVAssetExportSessionStatusExporting;}
        for(;;) {
            @synchronized(self){if(_cancelRequested)break;}
            float fraction=0;int32_t status=mine_host_asset_export_step(native,&fraction);
            @synchronized(self){_progress=fraction;}
            if(status==MINE_EXPORT_END)break;
            if(status!=MINE_EXPORT_OK){error=bridgeExportError(status);break;}
        }
    }
    if(native)mine_host_asset_export_close(native);
    if(source>=0)close(source);
    if(target>=0){if(!error && fsync(target))error=posixExportError(errno,@"The output file could not be synchronized.");close(target);}
    BOOL cancelled=[self mineFinish:error];
    if(created && (error || cancelled))unlink(url.fileSystemRepresentation);
    [url release];[type release];
}
- (void)exportAsynchronouslyWithCompletionHandler:(void (^)(void))handler {
    @synchronized(self) {
        if(_status!=AVAssetExportSessionStatusUnknown)
            @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"An export session can be started only once." userInfo:nil];
        _status=AVAssetExportSessionStatusWaiting;
    }
    if(![_presetName isEqual:AVAssetExportPresetPassthrough]) {
        AVAsset *asset=[_asset isKindOfClass:AVComposition.class]?[[(AVComposition *)_asset copy]autorelease]:_asset;
        BOOL validMix=!_audioMix || [_audioMix isKindOfClass:AVAudioMix.class];
        BOOL validVideo=!_videoComposition || [_videoComposition isKindOfClass:AVVideoComposition.class];
        AVAudioMix *mix=validMix?[[_audioMix copy]autorelease]:nil;AVVideoComposition *video=validVideo?[[_videoComposition copy]autorelease]:nil;
        NSURL *url=[[_outputURL copy]autorelease];NSString *type=[[_outputFileType copy]autorelease];CMTimeRange range=_timeRange;
        BOOL optimize=_shouldOptimizeForNetworkUse,unsupported=!validMix || !validVideo || _metadata.count || _fileLengthLimit;
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
            [self mineRenderAsset:asset video:video audio:mix url:url type:type range:range optimize:optimize unsupportedOptions:unsupported];
            if(handler)handler();
        }});
    }else {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{@autoreleasepool{
            [self mineRunExport];if(handler)handler();
        }});
    }
}
- (void)cancelExport {
    @synchronized(self) {
        if(_status==AVAssetExportSessionStatusWaiting || _status==AVAssetExportSessionStatusExporting)_cancelRequested=YES;
    }
}
- (void)dealloc {
    [_asset release];[_presetName release];[_error release];[_outputURL release];[_outputFileType release];
    [_metadata release];[_audioMix release];[_videoComposition release];[super dealloc];
}
@end
