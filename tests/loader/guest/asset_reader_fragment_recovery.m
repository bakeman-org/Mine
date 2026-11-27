/* SPDX-License-Identifier: MIT */
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"Fragment reader check %d: %s\n",__LINE__,#test); return 1; \
} } while (0)

static void printTime(CMTime time) {
    printf(" %lld %d",(long long)time.value,time.timescale);
}
int main(int argc,char **argv) {
    if (argc!=4) return 2;
    @autoreleasepool {
        NSURL *url=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
        AVMovie *movie=[AVMovie movieWithURL:url options:nil];
        AVURLAsset *asset=[AVURLAsset URLAssetWithURL:url options:nil];
        CHECK(asset && movie && movie.canContainMovieFragments && movie.containsMovieFragments);
        CHECK(movie.tracks.count==2 && asset.tracks.count==2 && CMTimeCompare(movie.duration,asset.duration)==0);
        CHECK(CMTIME_IS_NUMERIC(movie.duration) && movie.duration.value>0);
        BOOL video=argv[2][0]=='v';
        NSString *type=video ? AVMediaTypeVideo : AVMediaTypeAudio;
        AVAssetTrack *track=[asset tracksWithMediaType:type].firstObject;
        AVAssetTrack *movieTrack=[movie trackWithTrackID:track.trackID];
        CHECK(track && movieTrack && [movieTrack.mediaType isEqual:type]);
        CHECK(CMTimeCompare(track.timeRange.start,movieTrack.timeRange.start)==0 &&
              CMTimeCompare(track.timeRange.duration,movieTrack.timeRange.duration)==0);
        printf("movie");printTime(movie.duration);printTime(movieTrack.timeRange.start);
        printTime(movieTrack.timeRange.duration);puts("");

        NSError *error=nil;
        AVAssetReader *reader=[AVAssetReader assetReaderWithAsset:asset error:&error];
        AVAssetReaderTrackOutput *output=[AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track
                                                                                   outputSettings:nil];
        CHECK(reader && !error && [reader canAddOutput:output]);
        output.alwaysCopiesSampleData=NO;
        [reader addOutput:output];
        CHECK([reader startReading]);
        FILE *payload=fopen(argv[3],"wb");
        CHECK(payload);
        unsigned samples=0;
        while (YES) {
            CMSampleBufferRef sample=[output copyNextSampleBuffer];
            if (!sample) break;
            CHECK(samples<200 && CMSampleBufferDataIsReady(sample) &&
                  CMSampleBufferGetNumSamples(sample)==1);
            CMFormatDescriptionRef format=CMSampleBufferGetFormatDescription(sample);
            CHECK(CMFormatDescriptionGetMediaSubType(format)==(video?'avc1':'aac '));
            const size_t bytes=CMSampleBufferGetSampleSize(sample,0);
            CMBlockBufferRef block=CMSampleBufferGetDataBuffer(sample);
            CHECK(bytes && bytes==CMBlockBufferGetDataLength(block));
            for (size_t offset=0;offset<bytes;) {
                uint8_t buffer[4096];
                size_t size=MIN(sizeof(buffer),bytes-offset);
                CHECK(!CMBlockBufferCopyDataBytes(block,offset,size,buffer));
                CHECK(fwrite(buffer,1,size,payload)==size);
                offset+=size;
            }
            printf("packet %zu",bytes);printTime(CMSampleBufferGetPresentationTimeStamp(sample));
            printTime(CMSampleBufferGetDecodeTimeStamp(sample));puts("");
            CFRelease(sample);++samples;
        }
        CHECK(samples && !fclose(payload) && reader.status==AVAssetReaderStatusCompleted && !reader.error);
    }
    return 0;
}
