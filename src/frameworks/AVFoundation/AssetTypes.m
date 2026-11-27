/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVAsset.h>
#import "../CoreMedia/MediaPlugins.h"

@implementation AVURLAsset (MineAssetTypes)
+ (NSArray<NSString *> *)audiovisualTypes {
    /* Containers supported by the built-in AVAsset media readers. */
    NSMutableArray *types = [NSMutableArray arrayWithArray:@[
        @"com.apple.quicktime-movie", @"public.mpeg-4", @"com.apple.m4a-audio",
        @"public.mp3", @"public.aac-audio", @"com.microsoft.waveform-audio",
        @"public.aiff-audio", @"public.au-audio", @"com.apple.coreaudio-format",
        @"org.xiph.flac", @"org.xiph.ogg"
    ]];
    for (MineCMMediaPlugin *plugin in MineCMRegisteredMediaPlugins(MineCMFormatReaderClass)) {
        id matches = plugin.declaration[@"CMMatchingInfo"][@"MTUTTypeArray"];
        if (![matches isKindOfClass:[NSArray class]]) continue;
        for (NSString *type in matches)
            if ([type isKindOfClass:[NSString class]] && type.length && ![types containsObject:type])
                [types addObject:type];
    }
    return [[types copy] autorelease];
}
@end

#import <AVFoundation/AVAssetTrack.h>
#import "MineAVAssetReaderInternal.h"
#import "../MediaToolbox/ReaderInternal.h"
#include <mine/asset_reader_abi.h>
@interface AVAssetTrack (MineRegisteredReaderInitializer)
- (instancetype)initWithMineAsset:(AVAsset *)asset metadata:(mine_reader_track)metadata;
@end
static CMTime componentTime(CMBaseObjectRef component, CFStringRef key) {
    CFTypeRef property = MineMTCopyComponentProperty(component,key);
    CMTime time = property && CFGetTypeID(property)==CFDictionaryGetTypeID() ?
        CMTimeMakeFromDictionary((CFDictionaryRef)property) : kCMTimeInvalid;
    if (property) CFRelease(property);
    return time;
}
static double componentNumber(CMBaseObjectRef component, CFStringRef key) {
    id property=(id)MineMTCopyComponentProperty(component,key);
    double number=[property isKindOfClass:NSNumber.class] ? [property doubleValue] : 0;
    [property release];
    return number;
}
NSArray *MineAVCopyRegisteredTracks(AVURLAsset *asset, NSURL *url, int fd, CMTime *duration, CGSize *size,
                                    MTPluginFormatReaderRef *retainedReader) {
    *retainedReader=NULL;
    MTPluginFormatReaderRef reader=MineMTCopyRegisteredReader(url,fd);
    if (!reader) return nil;
    CFArrayRef tracks=MineMTCopyReaderTracks(reader);
    NSMutableArray *result=[NSMutableArray array];
    *size=NSZeroSize;
    *duration=componentTime((CMBaseObjectRef)reader,kMTPluginFormatReaderProperty_Duration);
    for (id item in (NSArray *)tracks) {
        MTPluginTrackReaderRef track=(MTPluginTrackReaderRef)item;
        CMBaseObjectRef base=MTPluginTrackReaderGetCMBaseObject(track);
        const CMBaseVTable *table=CMBaseObjectGetVTable(base);
        const MTPluginTrackReaderClass *methods=table?table->derivedClass:NULL;
        // A registered reader's stream numbers are independent of libavformat indexes.
        mine_reader_track metadata={.index=-1};
        if (!methods || !methods->getTrackInfo || methods->getTrackInfo(track,&metadata.identifier,&metadata.media_type)) continue;
        CMTime trackTime=componentTime(base,kMTPluginTrackReaderProperty_UneditedDuration);
        if (CMTIME_IS_VALID(trackTime) && trackTime.timescale>0) {
            metadata.duration=(mine_reader_time){trackTime.value,trackTime.timescale,1};
            if (!CMTIME_IS_VALID(*duration) || CMTimeCompare(trackTime,*duration)>0) *duration=trackTime;
        }
        metadata.frame_rate=componentNumber(base,kMTPluginTrackReaderProperty_NominalFrameRate);
        metadata.bit_rate=componentNumber(base,kMTPluginTrackReaderProperty_EstimatedDataRate);
        NSArray *formats=(id)MineMTCopyComponentProperty(base,kMTPluginTrackReaderProperty_FormatDescriptionArray);
        if ([formats isKindOfClass:NSArray.class] && formats.count) {
            CMFormatDescriptionRef format=(CMFormatDescriptionRef)formats[0];
            if (metadata.media_type=='vide') {
                CMVideoDimensions dimensions=CMVideoFormatDescriptionGetDimensions(format);
                if (dimensions.width>0 && dimensions.height>0) {
                    metadata.width=dimensions.width;metadata.height=dimensions.height;
                    if (!size->width) *size=NSMakeSize(dimensions.width,dimensions.height);
                }
            } else if (metadata.media_type=='soun') {
                const AudioStreamBasicDescription *audio=CMAudioFormatDescriptionGetStreamBasicDescription(format);
                if (audio && audio->mSampleRate>0 && audio->mSampleRate<16777216 && audio->mChannelsPerFrame<256)
                    metadata.audio_format=((uint32_t)audio->mSampleRate<<8)|audio->mChannelsPerFrame;
            }
        }
        AVAssetTrack *value=[[AVAssetTrack alloc] initWithMineAsset:asset metadata:metadata];
        if ([formats isKindOfClass:NSArray.class]) [value mineSetFormatDescriptions:formats];
        [formats release];
        if (value) [result addObject:value];
        [value release];
    }
    if (tracks) CFRelease(tracks);
    if (!result.count) { CFRelease(reader); return nil; }
    *retainedReader=reader;
    return [result copy];
}
