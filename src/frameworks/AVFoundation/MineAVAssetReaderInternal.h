/* SPDX-License-Identifier: MIT */
#pragma once
#import <AVFoundation/AVAsset.h>
#import <AVFoundation/AVAssetTrack.h>
#include <mine/asset_reader_abi.h>
@class MineAVSampleTable;
@interface AVAssetTrack (MineSampleTable)
- (MineAVSampleTable *)mineSampleTable;
- (void)mineSetFormatDescriptions:(NSArray *)formats;
@end
static inline void mineAVAddHDR10Extensions(NSMutableDictionary *extensions,const mine_hdr10_metadata *hdr) {
    if (hdr->flags&MINE_HDR10_MASTERING)
        extensions[(id)kCMFormatDescriptionExtension_MasteringDisplayColorVolume]=
            [NSData dataWithBytes:hdr->mastering length:sizeof(hdr->mastering)];
    if (hdr->flags&MINE_HDR10_CONTENT_LIGHT)
        extensions[(id)kCMFormatDescriptionExtension_ContentLightLevelInfo]=
            [NSData dataWithBytes:hdr->light length:sizeof(hdr->light)];
}
CMFormatDescriptionRef mineAVCopyTrackFormat(mine_reader_sample_table,const mine_hdr10_metadata *,
                                             int descriptor,int32_t trackID)
    __attribute__((cf_returns_retained));
MineAVSampleTable *mineAVOpenSampleTable(NSURL *url,int32_t stream,int32_t trackID) __attribute__((ns_returns_retained));
void mineAVSampleReferenceBounds(MineAVSampleTable *table, CMTimeRange range, uint32_t *first, uint32_t *limit);
OSStatus mineAVSampleReferenceNext(MineAVSampleTable *table, CMTimeRange range, uint32_t *index, uint32_t limit, CMSampleBufferRef *sample);
OSStatus mineAVStoredSampleNext(MineAVSampleTable *table,NSArray<NSValue *> *ranges,uint32_t *index,uint32_t limit,CMSampleBufferRef *sample);
/* Returns owned records from real host demux metadata, or nil on failure. */
NSArray *mineAVAssetCopyTracks(AVURLAsset *asset) __attribute__((ns_returns_retained));
