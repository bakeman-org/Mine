/* SPDX-License-Identifier: MIT -- real asynchronous export and timed image snapshots. */
#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <dispatch/dispatch.h>
#include <stdio.h>
#include <math.h>
static unsigned checks,failures;
static void check(BOOL okay,const char *name){++checks;if(!okay){++failures;fprintf(stderr,"FAIL %s\n",name);}}
int main(int argc,char **argv){@autoreleasepool{
    if(argc!=4)return 2;
    NSURL *input=[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]];
    NSString *output=[NSString stringWithUTF8String:argv[2]];
    AVURLAsset *asset=[AVURLAsset URLAssetWithURL:input options:@{AVURLAssetPreferPreciseDurationAndTimingKey:@YES}];
    check(asset && CMTimeGetSeconds(asset.duration)>0,"file asset and precise-duration option");
    check([[AVAssetExportSession exportPresetsCompatibleWithAsset:asset]containsObject:AVAssetExportPresetPassthrough],"real source has a compatible passthrough preset");
    check(![AVAssetExportSession exportSessionWithAsset:asset presetName:AVAssetExportPreset1280x720],"unavailable transcoding preset is not advertised");
    AVAssetExportSession *session=[AVAssetExportSession exportSessionWithAsset:asset presetName:AVAssetExportPresetPassthrough];
    check(session.status==AVAssetExportSessionStatusUnknown && session.progress==0 && !session.error,"export session begins in unknown state");
    check([session.supportedFileTypes containsObject:AVFileTypeMPEG4],"source codecs can be preserved in MPEG4");
    session.outputURL=[NSURL fileURLWithPath:[output stringByAppendingPathComponent:@"guest-export.mp4"]];
    session.outputFileType=AVFileTypeMPEG4;session.shouldOptimizeForNetworkUse=YES;
    dispatch_semaphore_t done=dispatch_semaphore_create(0);__block unsigned completions=0;
    [session exportAsynchronouslyWithCompletionHandler:^{++completions;dispatch_semaphore_signal(done);}];
    check(!dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC)),"asynchronous export completion arrives");
    check(completions==1 && session.status==AVAssetExportSessionStatusCompleted && session.progress==1 && !session.error,"completed export reports real final state once");
    AVURLAsset *exported=[AVURLAsset URLAssetWithURL:session.outputURL options:nil];
    check(exported && fabs(CMTimeGetSeconds(exported.duration)-CMTimeGetSeconds(asset.duration))<.002,"exported movie can be reopened with preserved duration");
    AVAssetExportSession *existing=[AVAssetExportSession exportSessionWithAsset:asset presetName:AVAssetExportPresetPassthrough];
    existing.outputURL=session.outputURL;existing.outputFileType=AVFileTypeMPEG4;
    [existing exportAsynchronouslyWithCompletionHandler:^{dispatch_semaphore_signal(done);}];
    check(!dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC)) && existing.status==AVAssetExportSessionStatusFailed && existing.error.code==-11823,"existing output fails without replacement");
    AVURLAsset *audio=[AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[3]]]options:nil];
    check(audio && [audio tracksWithMediaType:AVMediaTypeAudio].count==1 && audio.naturalSize.width==0,"audio-only asset uses common demuxer metadata");
    AVAssetImageGenerator *generator=[AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
    generator.maximumSize=NSMakeSize(256,128);generator.appliesPreferredTrackTransform=YES;
    CMTime actual=kCMTimeInvalid;NSError *error=nil;
    CGImageRef image=[generator copyCGImageAtTime:kCMTimeZero actualTime:&actual error:&error];
    check(image && !error && CMTimeCompare(actual,kCMTimeZero)==0,"synchronous generator returns the requested real frame");
    check(CGImageGetWidth(image)<=256 && CGImageGetHeight(image)<=128,"generated image fits maximum size");
    CFDataRef pixels=CGDataProviderCopyData(CGImageGetDataProvider(image));
    check(pixels && CFDataGetLength(pixels)==CGImageGetWidth(image)*CGImageGetHeight(image)*4,"generated CGImage owns a complete immutable snapshot");
    if(pixels)CFRelease(pixels);CGImageRelease(image);
    generator.requestedTimeToleranceBefore=CMTimeMake(2,100);generator.requestedTimeToleranceAfter=CMTimeMake(2,100);
    CMTime t=CMTimeMake(505,1000);NSValue *value=[NSValue valueWithBytes:&t objCType:@encode(CMTime)];
    __block BOOL generated=NO;
    [generator generateCGImagesAsynchronouslyForTimes:@[value] completionHandler:^(CMTime requested,CGImageRef frame,CMTime received,AVAssetImageGeneratorResult result,NSError *failure){
        generated=frame && !failure && result==AVAssetImageGeneratorSucceeded && fabs(CMTimeGetSeconds(received)-.505)<=.02001;
        dispatch_semaphore_signal(done);
    }];
    check(!dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,10*NSEC_PER_SEC)) && generated,"asynchronous image callback preserves time tolerance and image lifetime");
    generator.requestedTimeToleranceBefore=kCMTimeZero;generator.requestedTimeToleranceAfter=kCMTimeZero;
    image=[generator copyCGImageAtTime:t actualTime:&actual error:&error];
    check(!image && error.code==-11832 && !CMTIME_IS_VALID(actual),"zero tolerance fails when no exact frame timestamp exists");
    dispatch_release(done);
    printf("asset_export_image: %u checks, %u failures\n",checks,failures);return failures?1:0;
}}
