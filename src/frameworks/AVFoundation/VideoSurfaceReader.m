/* SPDX-License-Identifier: MIT -- demux into VideoToolbox and return its original surface. */
#import <AVFoundation/AVFoundation.h>
#import "MineAVVideoComposition.h"
#import "MineAVAssetReaderInternal.h"
#import <VideoToolbox/VideoToolbox.h>
#include <mine/asset_reader_abi.h>
#include <fcntl.h>
#include <string.h>
#include <unistd.h>

@interface AVAssetTrack (MineSurfaceTrack)
- (int32_t)mineStreamIndex;
@end
static BOOL finiteSurfaceTime(CMTime t){
    return CMTIME_IS_VALID(t) && !(t.flags&kCMTimeFlags_ImpliedValueFlagsMask) && t.timescale>0 && !t.epoch;
}
static CMTime fromPacketTime(mine_reader_time t){return t.valid?CMTimeMake(t.value,t.scale):kCMTimeInvalid;}
static NSError *surfaceError(NSString *message,OSStatus status){
    return [NSError errorWithDomain:AVFoundationErrorDomain code:-11838 userInfo:@{
        NSLocalizedDescriptionKey:message,NSUnderlyingErrorKey:[NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:nil]}];
}
static NSDictionary *formatExtensions(mine_reader_video_config config,const mine_hdr10_metadata *hdr,BOOL rangeAware){
    NSMutableDictionary *fields=[NSMutableDictionary dictionary];
    NSString *atom=config.codec==kCMVideoCodecType_AV1?@"av1C":
        config.codec==kCMVideoCodecType_HEVC?@"hvcC":@"avcC";
    fields[(id)kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms]=@{atom:[NSData dataWithBytes:config.configuration length:config.length]};
    // ISO/IEC 23091-2 code points as reported by the demuxed stream.
    if(config.primaries==1)fields[(id)kCVImageBufferColorPrimariesKey]=(id)kCVImageBufferColorPrimaries_ITU_R_709_2;
    if(config.primaries==9)fields[(id)kCVImageBufferColorPrimariesKey]=(id)kCVImageBufferColorPrimaries_ITU_R_2020;
    if(config.transfer==1)fields[(id)kCVImageBufferTransferFunctionKey]=(id)kCVImageBufferTransferFunction_ITU_R_709_2;
    if(config.transfer==14 || config.transfer==15)fields[(id)kCVImageBufferTransferFunctionKey]=(id)kCVImageBufferTransferFunction_ITU_R_2020;
    if(config.transfer==16)fields[(id)kCVImageBufferTransferFunctionKey]=(id)kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ;
    if(config.transfer==18)fields[(id)kCVImageBufferTransferFunctionKey]=(id)kCVImageBufferTransferFunction_ITU_R_2100_HLG;
    if(config.matrix==1)fields[(id)kCVImageBufferYCbCrMatrixKey]=(id)kCVImageBufferYCbCrMatrix_ITU_R_709_2;
    if(config.matrix==5 || config.matrix==6)fields[(id)kCVImageBufferYCbCrMatrixKey]=(id)kCVImageBufferYCbCrMatrix_ITU_R_601_4;
    if(config.matrix==9)fields[(id)kCVImageBufferYCbCrMatrixKey]=(id)kCVImageBufferYCbCrMatrix_ITU_R_2020;
    if(rangeAware && config.color_range!=MINE_READER_COLOR_RANGE_UNSPECIFIED)
        fields[(id)kCMFormatDescriptionExtension_FullRangeVideo]=(id)(
            config.color_range==MINE_READER_COLOR_RANGE_FULL?kCFBooleanTrue:kCFBooleanFalse);
    mineAVAddHDR10Extensions(fields,hdr);
    return fields;
}
@implementation MineAVSurfaceReader {
    void *_packets;CMVideoFormatDescriptionRef _format;VTDecompressionSessionRef _session;
    NSDictionary *_settings;CMTime _duration;NSArray *_ranges;NSUInteger _index;
    NSMutableArray *_frames;NSError *_error;BOOL _drained,_discarding,_requiresHardware;
}
- (NSError *)error{return _error;}
- (void)fail:(NSString *)message status:(OSStatus)status{
    if(!_error)_error=[surfaceError(message,status)retain];
}
- (instancetype)initWithTrack:(AVAssetTrack *)track settings:(NSDictionary *)settings error:(NSError **)error{
    if(error)*error=nil;if(!(self=[super init]))return nil;
    OSType pixelFormat=[settings[(id)kCVPixelBufferPixelFormatTypeKey]unsignedIntValue];
    BOOL p010=pixelFormat==kCVPixelFormatType_420YpCbCr10BiPlanarFullRange || pixelFormat==kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange;
    BOOL fullRange=pixelFormat==kCVPixelFormatType_420YpCbCr10BiPlanarFullRange || pixelFormat==kCVPixelFormatType_420YpCbCr8BiPlanarFullRange;
    AVURLAsset *asset=(AVURLAsset *)track.asset;
    int fd=-1;OSStatus status=MINE_READER_UNSUPPORTED;
    if([asset isKindOfClass:AVURLAsset.class] && asset.URL.fileURL)fd=open(asset.URL.fileSystemRepresentation,O_RDONLY|O_NONBLOCK|O_CLOEXEC);
    if(fd>=0){
        mine_reader_video_config config={0};
        mine_hdr10_metadata hdr={0};
        status=mine_host_asset_reader_video_open_with_hdr(fd,track.mineStreamIndex,&_packets,&config,&hdr);close(fd);
        _requiresHardware=p010 || config.codec==kCMVideoCodecType_AV1 || fullRange;
        if(!status && _requiresHardware && config.color_range!=MINE_READER_COLOR_RANGE_UNSPECIFIED &&
           fullRange!=(config.color_range==MINE_READER_COLOR_RANGE_FULL))
            status=kVTVideoDecoderUnsupportedDataFormatErr;
        if(!status)status=CMVideoFormatDescriptionCreate(NULL,config.codec,config.width,config.height,
                                                        (CFDictionaryRef)formatExtensions(config,&hdr,_requiresHardware),&_format);
    }
    if(status){if(error)*error=surfaceError(@"The file does not supply a supported hardware video stream.",status);[self release];return nil;}
    _duration=asset.duration;_settings=[settings copy];_frames=[NSMutableArray new];return self;
}
- (void)stopSession{
    if(_session){_discarding=YES;VTDecompressionSessionInvalidate(_session);CFRelease(_session);_session=NULL;_discarding=NO;}
    [_frames removeAllObjects];_drained=NO;
}
- (void)acceptPixel:(CVPixelBufferRef)pixel status:(OSStatus)result time:(CMTime)pts duration:(CMTime)d{
    if(_discarding)return;
    if(result || !pixel){[self fail:@"Hardware decoding failed." status:result?:kVTVideoDecoderBadDataErr];return;}
    CMVideoFormatDescriptionRef format=NULL;CMSampleBufferRef sample=NULL;
    CMSampleTimingInfo timing={d,pts,kCMTimeInvalid};
    result=CMVideoFormatDescriptionCreateForImageBuffer(NULL,pixel,&format);
    if(!result)result=CMSampleBufferCreateReadyWithImageBuffer(NULL,pixel,format,&timing,&sample);
    if(format)CFRelease(format);
    if(result){[self fail:@"Unable to wrap the decoded video surface." status:result];return;}
    [_frames addObject:(id)sample];CFRelease(sample);
}
static void decoded(void *reader,void *source,OSStatus status,VTDecodeInfoFlags flags,CVImageBufferRef pixel,CMTime pts,CMTime duration){
    if(!status && !pixel && (flags&kVTDecodeInfo_FrameDropped))return;
    [(MineAVSurfaceReader *)reader acceptPixel:(CVPixelBufferRef)pixel status:status time:pts duration:duration];
}
- (BOOL)openRange{
    [self stopSession];if(_index>=_ranges.count)return YES;
    CMTime start=[_ranges[_index]CMTimeRangeValue].start;
    OSStatus status=mine_host_asset_reader_video_seek(_packets,(mine_reader_time){start.value,start.timescale,1});
    VTDecompressionOutputCallbackRecord callback={decoded,self};
    NSDictionary *specification=_requiresHardware ? @{(id)kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder:@YES} : nil;
    if(!status)status=VTDecompressionSessionCreate(NULL,_format,(CFDictionaryRef)specification,
                                                   (CFDictionaryRef)_settings,&callback,&_session);
    if(status)[self fail:@"The selected GPU cannot supply this hardware video surface." status:status];
    return !status;
}
- (BOOL)setTimeRanges:(NSArray<NSValue *> *)ranges error:(NSError **)error{
    if(error)*error=nil;NSMutableArray *valid=[NSMutableArray array];
    for(NSValue *value in ranges){
        if(![value isKindOfClass:NSValue.class] || strcmp(value.objCType,@encode(CMTimeRange)))goto invalid;
        CMTimeRange r=value.CMTimeRangeValue;
        if(!finiteSurfaceTime(r.start)||r.start.value<0)goto invalid;
        if(r.duration.flags&kCMTimeFlags_PositiveInfinity)r.duration=CMTimeSubtract(_duration,r.start);
        else if(!finiteSurfaceTime(r.duration)||r.duration.value<0)goto invalid;
        CMTime end=CMTimeRangeGetEnd(r);if(!finiteSurfaceTime(end))goto invalid;
        if(CMTimeCompare(end,_duration)>0)r.duration=CMTimeSubtract(_duration,r.start);
        if(r.duration.value>0)[valid addObject:[NSValue valueWithCMTimeRange:r]];
    }
    [_error release];_error=nil;[_ranges release];_ranges=[valid copy];_index=0;
    if(![self openRange]){if(error)*error=_error;return NO;}return YES;
invalid:
    if(error)*error=surfaceError(@"Invalid video reader time range.",kVTParameterErr);return NO;
}
- (OSStatus)decodeNextPacket{
    mine_reader_video_packet unit={0};int status=mine_host_asset_reader_video_next(_packets,&unit);
    if(status==MINE_READER_END){_drained=YES;return VTDecompressionSessionWaitForAsynchronousFrames(_session);}
    if(status)return status;
    CMSampleTimingInfo timing={fromPacketTime(unit.duration),fromPacketTime(unit.pts),fromPacketTime(unit.dts)};
    size_t length=unit.length;CMBlockBufferRef block=NULL;CMSampleBufferRef sample=NULL;
    // The demuxer owns these compressed bytes until the next packet call. The
    // synchronous VideoToolbox submission has consumed them before that point.
    status=CMBlockBufferCreateWithMemoryBlock(NULL,(void *)unit.data,length,kCFAllocatorNull,NULL,0,length,0,&block);
    if(!status)status=CMSampleBufferCreate(NULL,block,1,NULL,NULL,_format,1,1,&timing,1,&length,&sample);
    if(!status)status=VTDecompressionSessionDecodeFrame(_session,sample,kVTDecodeFrame_EnableTemporalProcessing,NULL,NULL);
    if(sample)CFRelease(sample);if(block)CFRelease(block);return status;
}
- (CMSampleBufferRef)copyNextSampleBuffer{
    while(!_error && _index<_ranges.count){
        CMTimeRange span=[_ranges[_index]CMTimeRangeValue];
        while(!_frames.count && !_drained && !_error){
            OSStatus status=[self decodeNextPacket];if(status)[self fail:@"Unable to decode a compressed video sample." status:status];
        }
        if(_error)return NULL;
        if(_frames.count){
            CMSampleBufferRef sample=(CMSampleBufferRef)CFRetain((CFTypeRef)_frames[0]);[_frames removeObjectAtIndex:0];
            CMTime t=CMSampleBufferGetPresentationTimeStamp(sample);
            if(CMTimeRangeContainsTime(span,t))return sample;
            BOOL early=CMTimeCompare(t,span.start)<0;CFRelease(sample);if(early)continue;
        }
        ++_index;if(![self openRange])return NULL;
    }
    return NULL;
}
- (void)dealloc{
    [self stopSession];if(_format)CFRelease(_format);mine_host_asset_reader_video_close(_packets);
    [_settings release];[_frames release];[_ranges release];[_error release];[super dealloc];
}
@end
