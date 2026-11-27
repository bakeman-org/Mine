// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import "../../../src/frameworks/AVFoundation/MineAVCaptureSynchronizerInternal.h"
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"Output synchronizer line %d: %s\n",__LINE__,#test); exit(1); \
} } while (0)

@interface AVCaptureInputPort (Fixture)
- (instancetype)mineInitWithInput:(AVCaptureInput *)input mediaType:(AVMediaType)mediaType;
@end
@interface AVCaptureOutput (Fixture)
- (void)mineAttachInputs:(NSArray *)inputs session:(AVCaptureSession *)session;
- (BOOL)mineDeliver:(CMSampleBufferRef)sample;
- (void)mineStopDelivery;
@end

@interface FixtureInput : AVCaptureInput {
    NSArray *_ports;
}
- (instancetype)initWithMediaType:(AVMediaType)type;
@end
@implementation FixtureInput
- (instancetype)initWithMediaType:(AVMediaType)type {
    if((self=[super init])) {
        AVCaptureInputPort *port=[[AVCaptureInputPort alloc] mineInitWithInput:self mediaType:type];
        _ports=@[port];[_ports retain];[port release];
    }
    return self;
}
- (NSArray *)ports { return _ports; }
- (void)dealloc { [_ports release];[super dealloc]; }
@end

@interface FixtureSession : AVCaptureSession
@end
@implementation FixtureSession
- (BOOL)isRunning { return YES; }
@end

static void waitFor(dispatch_semaphore_t semaphore) {
    CHECK(!dispatch_semaphore_wait(semaphore,dispatch_time(DISPATCH_TIME_NOW,3500000000LL)));
}

static CMSampleBufferRef videoSample(CMTime timestamp) {
    CVPixelBufferRef image=NULL;
    CHECK(!CVPixelBufferCreate(NULL,4,4,kCVPixelFormatType_32BGRA,NULL,&image));
    CHECK(!CVPixelBufferLockBaseAddress(image,0));
    *(uint8_t *)CVPixelBufferGetBaseAddress(image)=0xb7;
    CHECK(!CVPixelBufferUnlockBaseAddress(image,0));
    CMVideoFormatDescriptionRef format=NULL;
    CHECK(!CMVideoFormatDescriptionCreateForImageBuffer(NULL,image,&format));
    CMSampleTimingInfo timing={CMTimeMake(1,30),timestamp,kCMTimeInvalid};
    CMSampleBufferRef sample=NULL;
    CHECK(!CMSampleBufferCreateReadyWithImageBuffer(NULL,image,format,&timing,&sample));
    CFRelease(format);CVPixelBufferRelease(image);
    return sample;
}

static CMSampleBufferRef audioSample(CMTime timestamp) {
    AudioStreamBasicDescription pcm={44100,kAudioFormatLinearPCM,kAudioFormatFlagIsPacked|kAudioFormatFlagIsSignedInteger,
                                     2,1,2,1,16,0};
    CMAudioFormatDescriptionRef format=NULL;
    CHECK(!CMAudioFormatDescriptionCreate(NULL,&pcm,0,NULL,0,NULL,NULL,&format));
    CMBlockBufferRef block=NULL;
    int16_t payload[]={1478,-919};
    size_t stride=sizeof(*payload);
    CHECK(!CMBlockBufferCreateWithMemoryBlock(NULL,NULL,sizeof(payload),NULL,NULL,0,sizeof(payload),0,&block));
    CHECK(!CMBlockBufferReplaceDataBytes(payload,block,0,sizeof(payload)));
    CMSampleTimingInfo timing={CMTimeMake(1,44100),timestamp,kCMTimeInvalid};
    CMSampleBufferRef sample=NULL;
    CHECK(!CMSampleBufferCreateReady(NULL,block,format,2,1,&timing,1,&stride,&sample));
    CFRelease(block);CFRelease(format);
    return sample;
}

static void videoAt(AVCaptureVideoDataOutput *output,int milliseconds) {
    CMSampleBufferRef sample=videoSample(CMTimeMake(milliseconds,1000));
    CHECK([output mineDeliver:sample]);CFRelease(sample);
}
static void audioAt(AVCaptureAudioDataOutput *output,int milliseconds) {
    // Different timescales expose implementations that compare CMTime tuples.
    CMSampleBufferRef sample=audioSample(CMTimeMake(24*milliseconds,24000));
    CHECK([output mineDeliver:sample]);CFRelease(sample);
}

static void droppedVideoAt(AVCaptureDataOutputSynchronizer *synchronizer,AVCaptureVideoDataOutput *output,
                           int milliseconds,AVCaptureOutputDataDroppedReason reason) {
    CMSampleBufferRef sample=videoSample(CMTimeMake(milliseconds,1000));
    [synchronizer mineReceiveSample:sample fromOutput:output reason:reason];
    CFRelease(sample);
}

static char rawIdentity,syncIdentity;
typedef struct Entry {
    int milliseconds;
    BOOL video,audio;
    AVCaptureOutputDataDroppedReason videoReason;
} Entry;

@interface Observer : NSObject <AVCaptureDataOutputSynchronizerDelegate,AVCaptureAudioDataOutputSampleBufferDelegate,
                               AVCaptureVideoDataOutputSampleBufferDelegate> {
@public
    AVCaptureVideoDataOutput *video;
    AVCaptureAudioDataOutput *audio;
    AVCaptureVideoDataOutput *other;
    AVCaptureDataOutputSynchronizer *synchronizer;
    dispatch_semaphore_t delivered,entered,releaseCallback;
    Entry entries[24];
    unsigned count,checked,ordinary;
    int blockTime;
}
@end

@implementation Observer
- (instancetype)init {
    if((self=[super init])) {
        delivered=dispatch_semaphore_create(0);entered=dispatch_semaphore_create(0);
        releaseCallback=dispatch_semaphore_create(0);
    }
    return self;
}
- (void)dealloc {
    dispatch_release(delivered);dispatch_release(entered);dispatch_release(releaseCallback);
    [super dealloc];
}
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
    CHECK(dispatch_get_specific(&rawIdentity)==&rawIdentity && (output==video || output==audio));
    CHECK(connection.output==output && connection.active && CMSampleBufferDataIsReady(sample));
    ++ordinary;
}
- (void)dataOutputSynchronizer:(AVCaptureDataOutputSynchronizer *)source
    didOutputSynchronizedDataCollection:(AVCaptureSynchronizedDataCollection *)collection {
    CHECK(source==synchronizer && dispatch_get_specific(&syncIdentity)==&syncIdentity);
    AVCaptureSynchronizedSampleBufferData *picture=(id)collection[video];
    AVCaptureSynchronizedSampleBufferData *sound=(id)[collection synchronizedDataForCaptureOutput:audio];
    CHECK(!collection[other] && (picture || sound) && collection.count==(picture!=nil)+(sound!=nil));
    CMTime timestamp=(picture ?: sound).timestamp;
    CMTime milliseconds=CMTimeConvertScale(timestamp,1000,kCMTimeRoundingMethod_Default);
    CHECK(CMTIME_IS_NUMERIC(timestamp) && CMTimeCompare(timestamp,milliseconds)==0);
    size_t index=0;
    for(AVCaptureSynchronizedData *data in collection) {
        CHECK(data==(!index && picture ? picture : sound));
        ++index;
    }
    CHECK(index==collection.count);
    AVCaptureOutputDataDroppedReason reason=AVCaptureOutputDataDroppedReasonNone;
    if(picture) {
        CHECK([picture isKindOfClass:AVCaptureSynchronizedSampleBufferData.class]);
        CMSampleBufferRef sample=picture.sampleBuffer;
        CHECK(sample && CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sample),timestamp)==0);
        CHECK(CMTimeCompare(CMSampleBufferGetDuration(sample),CMTimeMake(1,30))==0);
        CHECK(CMFormatDescriptionGetMediaSubType(CMSampleBufferGetFormatDescription(sample))==kCVPixelFormatType_32BGRA);
        reason=picture.droppedReason;
        CVPixelBufferRef image=CMSampleBufferGetImageBuffer(sample);
        if(picture.sampleBufferWasDropped) {
            const CFStringRef attachments[]={NULL,kCMSampleBufferDroppedFrameReason_FrameWasLate,
                kCMSampleBufferDroppedFrameReason_OutOfBuffers,kCMSampleBufferDroppedFrameReason_Discontinuity};
            CHECK(reason>=AVCaptureOutputDataDroppedReasonLateData && reason<=AVCaptureOutputDataDroppedReasonDiscontinuity);
            CHECK(!image && !CMSampleBufferGetDataBuffer(sample) && CMSampleBufferGetNumSamples(sample)==1);
            CHECK(CFEqual(CMGetAttachment(sample,kCMSampleBufferAttachmentKey_DroppedFrameReason,NULL),attachments[reason]));
        } else {
            CHECK(reason==AVCaptureOutputDataDroppedReasonNone && image);
            CHECK(!CVPixelBufferLockBaseAddress(image,kCVPixelBufferLock_ReadOnly));
            CHECK(*(const uint8_t *)CVPixelBufferGetBaseAddress(image)==0xb7);
            CHECK(!CVPixelBufferUnlockBaseAddress(image,kCVPixelBufferLock_ReadOnly));
        }
    }
    if(sound) {
        CHECK([sound isKindOfClass:AVCaptureSynchronizedSampleBufferData.class]);
        CHECK(!sound.sampleBufferWasDropped && sound.droppedReason==AVCaptureOutputDataDroppedReasonNone);
        CHECK(CMTimeCompare(sound.timestamp,timestamp)==0 &&
              CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sound.sampleBuffer),timestamp)==0);
        int16_t payload[2]={0};
        CHECK(!CMBlockBufferCopyDataBytes(CMSampleBufferGetDataBuffer(sound.sampleBuffer),0,sizeof(payload),payload));
        CHECK(payload[0]==1478 && payload[1]==-919);
    }
    CHECK(count<sizeof(entries)/sizeof(*entries));
    entries[count++]=(Entry){(int)milliseconds.value,picture!=nil,sound!=nil,reason};
    if(blockTime==milliseconds.value) {
        dispatch_semaphore_signal(entered);
        waitFor(releaseCallback);
    }
    dispatch_semaphore_signal(delivered);
}
@end

static void expect(Observer *observer,int milliseconds,BOOL video,BOOL audio,
                   AVCaptureOutputDataDroppedReason reason) {
    waitFor(observer->delivered);
    unsigned index=observer->checked++;
    Entry entry=observer->entries[index];
    if(entry.milliseconds!=milliseconds || entry.video!=video || entry.audio!=audio || entry.videoReason!=reason)
        fprintf(stderr,"collection %u got %dms video=%d audio=%d reason=%ld, expected %dms %d/%d/%ld\n",
                index,entry.milliseconds,entry.video,entry.audio,(long)entry.videoReason,
                milliseconds,video,audio,(long)reason);
    CHECK(entry.milliseconds==milliseconds && entry.video==video && entry.audio==audio && entry.videoReason==reason);
}

int main(void) {
    @autoreleasepool {
        FixtureSession *session=[[[FixtureSession alloc] init] autorelease];
        FixtureInput *videoInput=[[[FixtureInput alloc] initWithMediaType:AVMediaTypeVideo] autorelease];
        FixtureInput *audioInput=[[[FixtureInput alloc] initWithMediaType:AVMediaTypeAudio] autorelease];
        NSArray *inputs=@[audioInput,videoInput];
        Observer *observer=[[[Observer alloc] init] autorelease];
        AVCaptureVideoDataOutput *video=[[[AVCaptureVideoDataOutput alloc] init] autorelease];
        AVCaptureAudioDataOutput *audio=[[[AVCaptureAudioDataOutput alloc] init] autorelease];
        observer->video=video;observer->audio=audio;
        observer->other=[[[AVCaptureVideoDataOutput alloc] init] autorelease];
        [video mineAttachInputs:inputs session:session];
        [audio mineAttachInputs:inputs session:session];
        video.alwaysDiscardsLateVideoFrames=NO;
        dispatch_queue_t raw=dispatch_queue_create("ordinary data callbacks",DISPATCH_QUEUE_SERIAL);
        dispatch_queue_t aligned=dispatch_queue_create("synchronized data callbacks",DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(raw,&rawIdentity,&rawIdentity,NULL);
        dispatch_queue_set_specific(aligned,&syncIdentity,&syncIdentity,NULL);
        [video setSampleBufferDelegate:observer queue:raw];
        [audio setSampleBufferDelegate:observer queue:raw];
        videoAt(video,1);audioAt(audio,1);
        dispatch_sync(raw,^{});
        CHECK(observer->ordinary==2);

        dispatch_async(raw,^{dispatch_semaphore_signal(observer->entered);waitFor(observer->releaseCallback);});
        waitFor(observer->entered);
        videoAt(video,3);audioAt(audio,3);
        AVCaptureDataOutputSynchronizer *sync=[[AVCaptureDataOutputSynchronizer alloc] initWithDataOutputs:@[video,audio]];
        observer->synchronizer=sync;
        CHECK(sync && ([sync.dataOutputs isEqual:@[video,audio]]));
        [sync setDelegate:observer queue:aligned];
        CHECK(sync.delegate==observer && sync.delegateCallbackQueue==aligned);
        dispatch_semaphore_signal(observer->releaseCallback);
        audioAt(audio,5);videoAt(video,10);audioAt(audio,10);
        videoAt(video,20);audioAt(audio,30);videoAt(video,30);
        AVCaptureOutputDataDroppedReason none=AVCaptureOutputDataDroppedReasonNone;
        expect(observer,5,NO,YES,none);
        expect(observer,10,YES,YES,none);
        expect(observer,20,YES,NO,none);
        expect(observer,30,YES,YES,none);
        // A stalled route must not indefinitely hold known captures.
        videoAt(video,35);
        expect(observer,35,YES,NO,none);

        // Disabling a route publishes its already-waiting peer. Re-enabling
        // it cannot retroactively join that collection at the same timestamp.
        AVCaptureConnection *videoConnection=[video connectionWithMediaType:AVMediaTypeVideo];
        CHECK(videoConnection.active);
        audioAt(audio,50);
        videoConnection.enabled=NO;
        CHECK(!videoConnection.active);
        videoAt(video,55);
        videoConnection.enabled=YES;
        CHECK(videoConnection.active);
        videoAt(video,50);
        videoAt(video,60);audioAt(audio,60);
        expect(observer,50,NO,YES,none);
        expect(observer,60,YES,YES,none);

        AVCaptureConnection *audioConnection=[audio connectionWithMediaType:AVMediaTypeAudio];
        AVCaptureInputPort *audioPort=audioConnection.inputPorts.firstObject;
        CHECK(audioConnection.active && audioPort.enabled);
        videoAt(video,70);
        audioPort.enabled=NO;
        CHECK(audioConnection.enabled && !audioConnection.active);
        audioAt(audio,75);
        audioPort.enabled=YES;
        CHECK(audioConnection.active);
        audioAt(audio,70);
        videoAt(video,80);audioAt(audio,80);
        expect(observer,70,YES,NO,none);
        expect(observer,80,YES,YES,none);

        droppedVideoAt(sync,video,90,AVCaptureOutputDataDroppedReasonOutOfBuffers);audioAt(audio,90);
        droppedVideoAt(sync,video,95,AVCaptureOutputDataDroppedReasonDiscontinuity);audioAt(audio,95);
        expect(observer,90,YES,YES,AVCaptureOutputDataDroppedReasonOutOfBuffers);
        expect(observer,95,YES,YES,AVCaptureOutputDataDroppedReasonDiscontinuity);
        dispatch_sync(raw,^{});dispatch_sync(aligned,^{});
        CHECK(observer->ordinary==2 && observer->count==observer->checked);

        [sync setDelegate:nil queue:NULL];
        videoAt(video,40);audioAt(audio,40);
        dispatch_sync(raw,^{});
        CHECK(observer->ordinary==4);

        video.alwaysDiscardsLateVideoFrames=YES;
        observer->blockTime=100;
        [sync setDelegate:observer queue:aligned];
        videoAt(video,100);audioAt(audio,100);
        waitFor(observer->entered);
        videoAt(video,110);audioAt(audio,110);
        dispatch_semaphore_signal(observer->releaseCallback);
        expect(observer,100,YES,YES,none);
        expect(observer,110,YES,YES,AVCaptureOutputDataDroppedReasonLateData);
        dispatch_sync(aligned,^{});

        // Queue a matched old-run pair behind an occupied app queue and stop
        // both outputs before it starts. The next run may begin at a lower PTS.
        dispatch_async(aligned,^{dispatch_semaphore_signal(observer->entered);waitFor(observer->releaseCallback);});
        waitFor(observer->entered);
        videoAt(video,120);audioAt(audio,120);
        [video mineStopDelivery];[audio mineStopDelivery];
        dispatch_semaphore_signal(observer->releaseCallback);
        dispatch_sync(aligned,^{});
        CHECK(observer->count==observer->checked);
        [video mineAttachInputs:inputs session:session];
        [audio mineAttachInputs:inputs session:session];
        videoAt(video,2);audioAt(audio,2);
        expect(observer,2,YES,YES,none);
        dispatch_sync(aligned,^{});
        dispatch_sync(raw,^{});
        CHECK(observer->count==observer->checked && observer->ordinary==4);

        [sync setDelegate:nil queue:NULL];
        [sync release];
        [video setSampleBufferDelegate:nil queue:NULL];
        [audio setSampleBufferDelegate:nil queue:NULL];
        dispatch_release(aligned);dispatch_release(raw);
    }
    puts("ordered early and equal samples, tracked disabled connections and ports, distinguished absence from three drop reasons, and verified delegate restoration and restart");
    return 0;
}
