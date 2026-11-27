// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import "avcapture_fixture.h"
#include <dispatch/dispatch.h>
#include <math.h>
#include <mine/capture_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"A/V capture line %d: %s\n",__LINE__,#test); exit(1); \
} } while (0)

enum { sampleRate=44100, minimumToneFrames=13500, minimumVideoFrames=9 };
typedef enum { stopFromMain, stopFromDelegate, stopOnDisconnect } StopMode;
static char callbackQueueKey, videoQueueValue, audioQueueValue;

@interface AVCaptureDevice (LoopbackFixture)
- (instancetype)mineInitWithIdentifier:(NSString *)identifier name:(NSString *)name kind:(int)kind;
@end

static BOOL waitFor(dispatch_semaphore_t semaphore) {
    return dispatch_semaphore_wait(semaphore,dispatch_time(DISPATCH_TIME_NOW,6000000000LL))==0;
}

typedef struct VideoStats {
    unsigned frames, skipped, firstPhase;
    BOOL varied;
    double first, last, maxDistance;
} VideoStats;

typedef struct AudioStats {
    uint64_t frames, toneFrames;
    double first, last, maxDistance, energy[2], toneEnergy[2][2];
} AudioStats;

@interface CaptureProbe : NSObject <AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate,
                                    AVCaptureDataOutputSynchronizerDelegate> {
@public
    AVCaptureSession *session;
    AVCaptureVideoDataOutput *videoOutput;
    AVCaptureAudioDataOutput *audioOutput;
    AVCaptureDeviceInput *camera, *microphone;
    AVCaptureConnection *videoConnection, *audioConnection;
    AVCaptureDataOutputSynchronizer *synchronizer;
    NSLock *lock;
    dispatch_semaphore_t started, stopped, failed, ready;
    unsigned starts, stops, errors, callbackCount;
    unsigned collections, ordinaryCallbacks;
    CMTime lastCollection;
    size_t width, height;
    OSType pixelFormat;
    BOOL collecting;
    StopMode mode;
    VideoStats video;
    AudioStats audio;
}
- (void)beginMode:(StopMode)next;
- (unsigned)callbacks;
- (void)checkResult:(const char *)label;
@end

@implementation CaptureProbe
- (instancetype)init {
    if((self=[super init])) {
        lock=[NSLock new];
        started=dispatch_semaphore_create(0);stopped=dispatch_semaphore_create(0);
        failed=dispatch_semaphore_create(0);ready=dispatch_semaphore_create(0);
    }
    return self;
}
- (void)dealloc {
    [lock release];
    dispatch_release(started);dispatch_release(stopped);dispatch_release(failed);dispatch_release(ready);
    [super dealloc];
}
- (void)startNotice:(NSNotification *)notification {
    CHECK(notification.object==session);
    [lock lock];++starts;[lock unlock];
    dispatch_semaphore_signal(started);
}
- (void)stopNotice:(NSNotification *)notification {
    CHECK(notification.object==session);
    [lock lock];++stops;[lock unlock];
    dispatch_semaphore_signal(stopped);
}
- (void)errorNotice:(NSNotification *)notification {
    CHECK(notification.object==session && [notification.userInfo[AVCaptureSessionErrorKey] isKindOfClass:NSError.class]);
    [lock lock];++errors;[lock unlock];
    dispatch_semaphore_signal(failed);
}
- (void)beginMode:(StopMode)next {
    [lock lock];
    video=(VideoStats){0};audio=(AudioStats){0};
    lastCollection=kCMTimeInvalid;collections=0;
    mode=next;collecting=YES;
    [lock unlock];
}
- (unsigned)callbacks {
    [lock lock];unsigned count=callbackCount;[lock unlock];return count;
}
- (void)recordVideo:(CMSampleBufferRef)sample timestamp:(double)pts distance:(double)distance {
    CVPixelBufferRef pixels=CMSampleBufferGetImageBuffer(sample);
    CHECK(pixels && CMVideoFormatDescriptionMatchesImageBuffer(CMSampleBufferGetFormatDescription(sample),pixels));
    unsigned phase=0;
    if(!fixturePixel(pixels,width,height,pixelFormat,&phase)) {
        // The loopback may expose a cleared frame on its first STREAMON.
        CHECK(!video.frames && ++video.skipped<=8);
        return;
    }
    if(!video.frames) {video.first=pts;video.firstPhase=phase;}
    else CHECK(video.last<pts);
    video.last=pts;
    video.varied|=phase!=video.firstPhase;
    video.maxDistance=fmax(video.maxDistance,fabs(distance));
    ++video.frames;
}
- (void)recordAudio:(CMSampleBufferRef)sample timestamp:(double)pts distance:(double)distance {
    CHECK(!CMSampleBufferGetImageBuffer(sample));
    const AudioStreamBasicDescription *description=CMAudioFormatDescriptionGetStreamBasicDescription(CMSampleBufferGetFormatDescription(sample));
    CHECK(description && description->mFormatID==kAudioFormatLinearPCM && description->mSampleRate==sampleRate &&
          description->mChannelsPerFrame==2 && description->mBitsPerChannel==32 && description->mBytesPerFrame==8 &&
          (description->mFormatFlags&kAudioFormatFlagIsFloat));
    CMItemCount count=CMSampleBufferGetNumSamples(sample);
    CMTime duration=CMSampleBufferGetDuration(sample);
    CHECK(count>0 && CMTimeCompare(duration,CMTimeMake(count,sampleRate))==0);
    if(!audio.frames)audio.first=pts;
    else CHECK(fabs(pts-(audio.first+(double)audio.frames/sampleRate))<.000001);
    audio.frames+=count;
    audio.last=pts+CMTimeGetSeconds(duration);
    audio.maxDistance=fmax(audio.maxDistance,fabs(distance));

    AudioBufferList buffers={0};
    CMBlockBufferRef block=NULL;
    size_t needed=0;
    CHECK(!CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(sample,&needed,&buffers,sizeof(buffers),
          NULL,NULL,0,&block));
    CHECK(block && buffers.mNumberBuffers==1 && buffers.mBuffers[0].mData &&
          buffers.mBuffers[0].mNumberChannels==2 && buffers.mBuffers[0].mDataByteSize==(size_t)count*8);
    const float *pcm=buffers.mBuffers[0].mData;
    double energy[2]={0};
    // Measure each fragment independently. A Pulse fragment can start at a
    // new phase when PipeWire adjusts its graph, so don't count crossings over
    // fragment boundaries. Test both tones on both channels to catch swaps.
    const double radiansPerHertz=6.283185307179586/sampleRate;
    const double coefficients[]={2*cos(523*radiansPerHertz),2*cos(997*radiansPerHertz)};
    double previous[2][2]={0},beforePrevious[2][2]={0};
    for(CMItemCount frame=0;frame<count;frame++) {
        for(unsigned channel=0;channel<2;channel++) {
            double value=pcm[2*frame+channel];
            CHECK(isfinite(value) && fabs(value)<1);
            energy[channel]+=value*value;
            for(unsigned tone=0;tone<2;tone++) {
                double filtered=value+coefficients[tone]*previous[channel][tone]-beforePrevious[channel][tone];
                beforePrevious[channel][tone]=previous[channel][tone];
                previous[channel][tone]=filtered;
            }
        }
    }
    if(count>=256 && energy[0]+energy[1]>.02*count) {
        for(unsigned channel=0;channel<2;channel++) {
            audio.energy[channel]+=energy[channel];
            for(unsigned tone=0;tone<2;tone++) {
                double a=previous[channel][tone],b=beforePrevious[channel][tone];
                audio.toneEnergy[channel][tone]+=2*(a*a+b*b-coefficients[tone]*a*b)/count;
            }
        }
        audio.toneFrames+=count;
    }
    CFRelease(block);
}
- (void)recordSample:(CMSampleBufferRef)sample output:(AVCaptureOutput *)output
          connection:(AVCaptureConnection *)connection {
    BOOL cameraSample=output==videoOutput;
    CHECK(cameraSample || output==audioOutput);
    AVCaptureDeviceInput *expected=cameraSample?camera:microphone;
    CHECK(connection==(cameraSample?videoConnection:audioConnection) && connection.active &&
          connection.output==output && connection.inputPorts.count==1 &&
          connection.inputPorts.firstObject.input==expected &&
          [connection.inputPorts.firstObject.mediaType isEqual:cameraSample?AVMediaTypeVideo:AVMediaTypeAudio]);
    CMTime timestamp=CMSampleBufferGetPresentationTimeStamp(sample);
    CMTime now=CMClockGetTime(CMClockGetHostTimeClock());
    CHECK(CMSampleBufferDataIsReady(sample) && CMTIME_IS_NUMERIC(timestamp) && CMTIME_IS_NUMERIC(now));
    double pts=CMTimeGetSeconds(timestamp);
    double distance=CMTimeGetSeconds(CMTimeSubtract(now,timestamp));
    if(!(distance>=-.25 && distance<=.8))
        fprintf(stderr,"%s PTS differs from host clock by %.6f seconds\n",cameraSample?"video":"audio",distance);
    CHECK(distance>=-.25 && distance<=.8);
    if(cameraSample)[self recordVideo:sample timestamp:pts distance:distance];
    else [self recordAudio:sample timestamp:pts distance:distance];
}
- (void)finishCallback {
    BOOL complete=video.frames>=minimumVideoFrames && video.varied && audio.toneFrames>=minimumToneFrames;
    if(complete)collecting=NO;
    BOOL reentrant=complete && mode==stopFromDelegate;
    [lock unlock];
    if(reentrant)[session stopRunning];
    if(complete)dispatch_semaphore_signal(ready);
}
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
    [lock lock];
    ++callbackCount;++ordinaryCallbacks;
    CHECK(!synchronizer);
    if(!collecting){[lock unlock];return;}
    CHECK(dispatch_get_specific(&callbackQueueKey)==(output==videoOutput?&videoQueueValue:&audioQueueValue));
    [self recordSample:sample output:output connection:connection];
    [self finishCallback];
}
- (void)dataOutputSynchronizer:(AVCaptureDataOutputSynchronizer *)source
    didOutputSynchronizedDataCollection:(AVCaptureSynchronizedDataCollection *)collection {
    [lock lock];
    ++callbackCount;
    CHECK(source==synchronizer && dispatch_get_specific(&callbackQueueKey)==&videoQueueValue);
    if(!collecting){[lock unlock];return;}
    AVCaptureSynchronizedSampleBufferData *picture=(id)[collection synchronizedDataForCaptureOutput:videoOutput];
    AVCaptureSynchronizedSampleBufferData *sound=(id)[collection synchronizedDataForCaptureOutput:audioOutput];
    CHECK((picture || sound) && collection.count==(picture!=nil)+(sound!=nil));
    CMTime timestamp=(picture ?: sound).timestamp;
    CHECK(CMTIME_IS_NUMERIC(timestamp) && (!CMTIME_IS_VALID(lastCollection) || CMTimeCompare(timestamp,lastCollection)>0));
    lastCollection=timestamp;
    ++collections;
    if(picture && !picture.sampleBufferWasDropped) {
        CHECK(CMTimeCompare(timestamp,CMSampleBufferGetPresentationTimeStamp(picture.sampleBuffer))==0);
        [self recordSample:picture.sampleBuffer output:videoOutput connection:videoConnection];
    }
    if(sound && !sound.sampleBufferWasDropped) {
        CHECK(CMTimeCompare(timestamp,CMSampleBufferGetPresentationTimeStamp(sound.sampleBuffer))==0);
        [self recordSample:sound.sampleBuffer output:audioOutput connection:audioConnection];
    }
    [self finishCallback];
}
- (void)checkResult:(const char *)label {
    [lock lock];
    double overlap=fmin(video.last,audio.last)-fmax(video.first,audio.first);
    double rms[2]={0},matched[2]={0},other[2]={0};
    if(audio.toneFrames)for(unsigned c=0;c<2;c++) {
        rms[c]=sqrt(audio.energy[c]/audio.toneFrames);
        matched[c]=audio.toneEnergy[c][c]/audio.energy[c];
        other[c]=audio.toneEnergy[c][1-c]/audio.energy[c];
    }
    printf("%s video=%u tone_frames=%llu 523/997Hz power=%.3f/%.3f rms=%.3f/%.3f overlap=%.3fs host_delta=%.3f/%.3fs\n",
           label,video.frames,(unsigned long long)audio.toneFrames,matched[0],matched[1],rms[0],rms[1],
           overlap,video.maxDistance,audio.maxDistance);
    fflush(stdout);
    CHECK(video.frames>=minimumVideoFrames && video.varied && audio.toneFrames>=minimumToneFrames && overlap>=.1);
    CHECK(matched[0]>.80 && matched[1]>.80 && other[0]<.15 && other[1]<.15 &&
          rms[0]>.15 && rms[0]<.40 && rms[1]>.15 && rms[1]<.40);
    if(synchronizer) {
        CHECK(collections>=video.frames && !ordinaryCallbacks);
        printf("%s synchronizer_collections=%u raw_delegate_calls=%u\n",label,collections,ordinaryCallbacks);
        fflush(stdout);
    }
    [lock unlock];
}
@end

static void routes(CaptureProbe *probe,BOOL audioFirst) {
    AVCaptureSession *session=probe->session;
    AVCaptureDeviceInput *first=audioFirst?probe->microphone:probe->camera;
    AVCaptureDeviceInput *second=audioFirst?probe->camera:probe->microphone;
    CHECK([session canAddInput:first]);[session addInput:first];
    if(audioFirst) {
        CHECK([session canAddInput:second]);[session addInput:second];
    }
    CHECK([session canAddOutput:probe->videoOutput]);[session addOutput:probe->videoOutput];
    CHECK([session canAddOutput:probe->audioOutput]);[session addOutput:probe->audioOutput];
    if(!audioFirst) {
        CHECK(![probe->audioOutput connectionWithMediaType:AVMediaTypeAudio]);
        CHECK([session canAddInput:second]);[session addInput:second];
    }
    CHECK(([session.inputs isEqual:@[first,second]]));
    CHECK([probe->videoOutput.availableVideoCVPixelFormatTypes isEqual:@[@(probe->pixelFormat)]]);
    probe->videoConnection=[probe->videoOutput connectionWithMediaType:AVMediaTypeVideo];
    probe->audioConnection=[probe->audioOutput connectionWithMediaType:AVMediaTypeAudio];
    CHECK(probe->videoConnection && probe->audioConnection && probe->videoConnection!=probe->audioConnection);
    CHECK(![probe->videoOutput connectionWithMediaType:AVMediaTypeAudio] &&
          ![probe->audioOutput connectionWithMediaType:AVMediaTypeVideo]);
    CHECK(probe->videoConnection.inputPorts.firstObject.input==probe->camera &&
          probe->audioConnection.inputPorts.firstObject.input==probe->microphone);
}

static void capture(CaptureProbe *probe,StopMode mode,unsigned expected,const char *label,
                    dispatch_queue_t videoQueue,dispatch_queue_t audioQueue) {
    AVCaptureSession *session=probe->session;
    CHECK(!session.running && !session.synchronizationClock && !session.masterClock);
    CHECK(!probe->videoConnection.active && !probe->audioConnection.active);
    [probe beginMode:mode];
    [session startRunning];
    CHECK(waitFor(probe->started) && session.running && probe->videoConnection.active && probe->audioConnection.active);
    CHECK(session.synchronizationClock==CMClockGetHostTimeClock() && session.masterClock==session.synchronizationClock);
    if(!waitFor(probe->ready)) {
        [probe checkResult:"capture timed out"];
        CHECK(NO);
    }
    [probe checkResult:label];
    if(mode==stopFromMain)[session stopRunning];
    if(mode==stopOnDisconnect) {
        CHECK(session.running);
        puts("DISCONNECT PRIVATE PULSE");fflush(stdout);
        CHECK(waitFor(probe->failed));
    }
    CHECK(waitFor(probe->stopped) && !session.running && !session.synchronizationClock && !session.masterClock);
    CHECK(!probe->videoConnection.active && !probe->audioConnection.active);
    dispatch_sync(videoQueue,^{});
    dispatch_sync(audioQueue,^{});
    unsigned calls=[probe callbacks];
    usleep(100000);
    dispatch_sync(videoQueue,^{});
    dispatch_sync(audioQueue,^{});
    CHECK(calls==[probe callbacks]);
    [probe->lock lock];
    CHECK(probe->starts==expected && probe->stops==expected && probe->errors==(mode==stopOnDisconnect?1:0));
    [probe->lock unlock];
}

int main(int argc,char **argv) {
    CHECK(argc==6 || argc==7);
    @autoreleasepool {
        NSString *node=[NSString stringWithUTF8String:argv[1]];
        NSString *audioID=[NSString stringWithUTF8String:argv[2]];
        // The host verifies this idle loopback. Select it directly so device
        // enumeration does not open unrelated physical video devices.
        AVCaptureDevice *camera=[[[AVCaptureDevice alloc] mineInitWithIdentifier:node name:@"Test loopback"
                                                                          kind:MINE_CAPTURE_VIDEO] autorelease];
        AVCaptureDevice *microphone=nil;
        for(AVCaptureDevice *candidate in [AVCaptureDevice devicesWithMediaType:AVMediaTypeAudio])
            if([candidate.uniqueID isEqual:audioID]){microphone=candidate;break;}
        CHECK(camera && microphone);
        CaptureProbe *probe=[[[CaptureProbe alloc] init] autorelease];
        NSError *error=nil;
        probe->camera=[AVCaptureDeviceInput deviceInputWithDevice:camera error:&error];
        CHECK(probe->camera && !error);
        probe->microphone=[AVCaptureDeviceInput deviceInputWithDevice:microphone error:&error];
        CHECK(probe->microphone && !error);
        probe->width=strtoul(argv[3],NULL,10);probe->height=strtoul(argv[4],NULL,10);
        probe->pixelFormat=argv[5][0]=='y'?kCVPixelFormatType_422YpCbCr8:kCVPixelFormatType_32BGRA;
        probe->videoOutput=[[[AVCaptureVideoDataOutput alloc] init] autorelease];
        probe->audioOutput=[[[AVCaptureAudioDataOutput alloc] init] autorelease];
        probe->videoOutput.videoSettings=@{(id)kCVPixelBufferPixelFormatTypeKey:@(probe->pixelFormat)};
        probe->audioOutput.audioSettings=@{
            AVFormatIDKey:@(kAudioFormatLinearPCM), AVSampleRateKey:@(sampleRate), AVNumberOfChannelsKey:@2,
            AVLinearPCMIsFloatKey:@YES, AVLinearPCMBitDepthKey:@32
        };
        probe->session=[[[AVCaptureSession alloc] init] autorelease];
        if(argc==7)probe->videoOutput.alwaysDiscardsLateVideoFrames=NO;
        dispatch_queue_t videoQueue=dispatch_queue_create("capture test video callbacks",DISPATCH_QUEUE_SERIAL);
        dispatch_queue_t audioQueue=dispatch_queue_create("capture test audio callbacks",DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(videoQueue,&callbackQueueKey,&videoQueueValue,NULL);
        dispatch_queue_set_specific(audioQueue,&callbackQueueKey,&audioQueueValue,NULL);
        [probe->videoOutput setSampleBufferDelegate:probe queue:videoQueue];
        [probe->audioOutput setSampleBufferDelegate:probe queue:audioQueue];
        NSNotificationCenter *notifications=NSNotificationCenter.defaultCenter;
        [notifications addObserver:probe selector:@selector(startNotice:) name:AVCaptureSessionDidStartRunningNotification object:probe->session];
        [notifications addObserver:probe selector:@selector(stopNotice:) name:AVCaptureSessionDidStopRunningNotification object:probe->session];
        [notifications addObserver:probe selector:@selector(errorNotice:) name:AVCaptureSessionRuntimeErrorNotification object:probe->session];

        routes(probe,YES);
        if(argc==7) {
            probe->synchronizer=[[AVCaptureDataOutputSynchronizer alloc] initWithDataOutputs:@[probe->videoOutput,probe->audioOutput]];
            CHECK(probe->synchronizer);
            [probe->synchronizer setDelegate:probe queue:videoQueue];
        }
        capture(probe,stopFromMain,1,"audio-first / main-thread stop",videoQueue,audioQueue);
        capture(probe,stopFromDelegate,2,"audio-first / restart and delegate stop",videoQueue,audioQueue);
        [probe->session removeOutput:probe->audioOutput];
        [probe->session removeOutput:probe->videoOutput];
        [probe->session removeInput:probe->microphone];
        [probe->session removeInput:probe->camera];
        routes(probe,NO);
        capture(probe,stopOnDisconnect,3,"video-first / private microphone disconnect",videoQueue,audioQueue);
        [probe->synchronizer setDelegate:nil queue:NULL];
        [probe->synchronizer release];probe->synchronizer=nil;
        [notifications removeObserver:probe];
        [probe->videoOutput setSampleBufferDelegate:nil queue:NULL];
        [probe->audioOutput setSampleBufferDelegate:nil queue:NULL];
        dispatch_release(videoQueue);
        dispatch_release(audioQueue);
    }
    return 0;
}
