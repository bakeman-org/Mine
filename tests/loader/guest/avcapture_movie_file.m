// SPDX-License-Identifier: MIT
#import <AVFoundation/AVFoundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <mine/capture_abi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define CHECK(test) do { if (!(test)) { \
    fprintf(stderr,"Movie capture line %d: %s\n",__LINE__,#test); exit(1); \
} } while (0)

@interface AVCaptureDevice (LoopbackFixture)
- (instancetype)mineInitWithIdentifier:(NSString *)identifier name:(NSString *)name kind:(int)kind;
@end

typedef enum { started, paused, resumed, stopped } RecordingEvent;
typedef enum { stopFile, stopSession, durationLimit } StopMode;

@interface MovieDelegate : NSObject <AVCaptureFileOutputRecordingDelegate> {
@public
    AVCaptureMovieFileOutput *movie;
    NSURL *destination;
    NSArray *expectedConnections;
    dispatch_semaphore_t changed;
    unsigned events;
    BOOL expectPause;
    StopMode stopMode;
}
@end

@implementation MovieDelegate
- (instancetype)init {
    if((self=[super init]))changed=dispatch_semaphore_create(0);
    return self;
}
- (void)dealloc {
    dispatch_release(changed);
    [super dealloc];
}
- (void)check:(RecordingEvent)event output:(AVCaptureFileOutput *)output url:(NSURL *)url
   connections:(NSArray *)connections {
    CHECK(output==movie && [url isEqual:destination]);
    CHECK(connections.count==expectedConnections.count);
    for(AVCaptureConnection *connection in expectedConnections)CHECK([connections containsObject:connection]);
    static const RecordingEvent ordinary[]={started,stopped}, withPause[]={started,paused,resumed,stopped};
    unsigned count=expectPause?4:2;
    CHECK(events<count && (expectPause?withPause:ordinary)[events]==event);
    ++events;
    dispatch_semaphore_signal(changed);
}
- (void)captureOutput:(AVCaptureFileOutput *)output didStartRecordingToOutputFileAtURL:(NSURL *)url
       fromConnections:(NSArray *)connections {
    [self check:started output:output url:url connections:connections];
}
- (void)captureOutput:(AVCaptureFileOutput *)output didPauseRecordingToOutputFileAtURL:(NSURL *)url
       fromConnections:(NSArray *)connections {
    [self check:paused output:output url:url connections:connections];
}
- (void)captureOutput:(AVCaptureFileOutput *)output didResumeRecordingToOutputFileAtURL:(NSURL *)url
       fromConnections:(NSArray *)connections {
    [self check:resumed output:output url:url connections:connections];
}
- (void)captureOutput:(AVCaptureFileOutput *)output didFinishRecordingToOutputFileAtURL:(NSURL *)url
       fromConnections:(NSArray *)connections error:(NSError *)error {
    if(stopMode==durationLimit) {
        CHECK(error.code==-11810 && [error.domain isEqual:AVFoundationErrorDomain] &&
              [error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] boolValue]);
    } else {
        if(error)fprintf(stderr,"Movie capture error %ld: %s\n",(long)error.code,error.description.UTF8String);
        CHECK(!error);
    }
    [self check:stopped output:output url:url connections:connections];
}
@end

static void wait_event(MovieDelegate *delegate) {
    CHECK(!dispatch_semaphore_wait(delegate->changed,dispatch_time(DISPATCH_TIME_NOW,6000000000LL)));
}

static double clock_seconds(void) {
    return CMTimeGetSeconds(CMClockGetTime(CMClockGetHostTimeClock()));
}

static double wait_duration(AVCaptureMovieFileOutput *output,double seconds) {
    double end=clock_seconds()+6;
    do {
        double recorded=CMTimeGetSeconds(output.recordedDuration);
        if(recorded>=seconds)return recorded;
        CHECK(output.recording);
        usleep(10000);
    } while(clock_seconds()<end);
    CHECK(NO);
    return 0;
}

static void record(AVCaptureSession *session,AVCaptureMovieFileOutput *movie,NSString *directory,
                   NSString *name,BOOL expectPause,StopMode stopMode) {
    [session startRunning];
    CHECK(session.running);
    for(AVCaptureConnection *connection in movie.connections)CHECK(connection.active);
    // Let the independent fixture acquire links before beginning the recording.
    usleep(250000);
    MovieDelegate *delegate=[[[MovieDelegate alloc] init] autorelease];
    delegate->movie=movie;
    delegate->destination=[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:name]];
    delegate->expectedConnections=movie.connections;
    delegate->expectPause=expectPause;
    delegate->stopMode=stopMode;
    double wallStart=clock_seconds(), pausedWall=0;
    [movie startRecordingToOutputFileURL:delegate->destination recordingDelegate:delegate];
    CHECK(movie.recording && [movie.outputFileURL isEqual:delegate->destination]);
    wait_event(delegate);
    double before=wait_duration(movie,stopMode==stopSession?.55:.34);
    if(expectPause) {
        [movie pauseRecording];
        wait_event(delegate);
        CHECK(movie.recordingPaused && movie.recording);
        CMTime pausedDuration=movie.recordedDuration;
        double pauseBegin=clock_seconds();
        usleep(750000);
        CHECK(CMTimeCompare(pausedDuration,movie.recordedDuration)==0);
        [movie resumeRecording];
        wait_event(delegate);
        pausedWall=clock_seconds()-pauseBegin;
        CHECK(!movie.recordingPaused && movie.recording);
        wait_duration(movie,CMTimeGetSeconds(pausedDuration)+.34);
    }
    double activeWall=clock_seconds()-wallStart-pausedWall;
    if(stopMode==stopSession)[session stopRunning];
    else if(stopMode==stopFile)[movie stopRecording];
    wait_event(delegate);
    if(stopMode==durationLimit)activeWall=clock_seconds()-wallStart;
    CHECK(!movie.recording && !movie.recordingPaused && movie.recordedFileSize>0);
    double duration=CMTimeGetSeconds(movie.recordedDuration);
    CHECK(isfinite(duration) && duration>=before && fabs(duration-activeWall)<.23);
    if(stopMode==durationLimit)CHECK(fabs(duration-.40)<.002);
    if(stopMode!=stopSession) {
        CHECK(session.running);
        [session stopRunning];
    }
    CHECK(!session.running);
    CHECK(dispatch_semaphore_wait(delegate->changed,DISPATCH_TIME_NOW)!=0);
    printf("%s duration=%.6f active_wall=%.6f paused_wall=%.6f bytes=%lld\n",name.UTF8String,duration,
           activeWall,pausedWall,(long long)movie.recordedFileSize);
    fflush(stdout);
}

static void encoder_probe_callback(void *user,void *frame,OSStatus status,VTEncodeInfoFlags info,
                                   CMSampleBufferRef sample) {
    (void)user;(void)frame;(void)status;(void)info;(void)sample;
}

static int encoder_available(int width,int height) {
    VTCompressionSessionRef encoder=NULL;
    OSStatus status=VTCompressionSessionCreate(NULL,width,height,kCMVideoCodecType_H264,
                                                NULL,NULL,NULL,encoder_probe_callback,NULL,&encoder);
    if(!status)status=VTCompressionSessionPrepareToEncodeFrames(encoder);
    if(encoder) {
        VTCompressionSessionInvalidate(encoder);
        CFRelease(encoder);
    }
    if(status==kVTCouldNotFindVideoEncoderErr || status==kVTVideoEncoderNotAvailableNowErr)return 77;
    if(status)fprintf(stderr,"H.264 preflight status %d\n",status);
    return status?1:0;
}

static void check_connection(AVCaptureMovieFileOutput *output,AVCaptureDeviceInput *input,AVMediaType type) {
    AVCaptureConnection *connection=[output connectionWithMediaType:type];
    CHECK(connection && connection.output==output && connection.inputPorts.count==1 &&
          connection.inputPorts.firstObject.input==input && !connection.active);
}

static void holdFragmentedMovie(AVCaptureSession *session,AVCaptureMovieFileOutput *movie,NSString *directory) {
    CMTime interval=CMTimeMake(3,10);
    movie.movieFragmentInterval=interval;
    CHECK(CMTimeCompare(movie.movieFragmentInterval,interval)==0);
    [session startRunning];
    CHECK(session.running);
    usleep(250000);
    MovieDelegate *delegate=[[[MovieDelegate alloc] init] autorelease];
    delegate->movie=movie;
    delegate->destination=[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:@"live.mov"]];
    delegate->expectedConnections=movie.connections;
    delegate->expectPause=YES;
    [movie startRecordingToOutputFileURL:delegate->destination recordingDelegate:delegate];
    wait_event(delegate);
    wait_duration(movie,.62);
    // An active recording keeps the interval it was started with.
    movie.movieFragmentInterval=kCMTimeInvalid;
    CHECK(!CMTIME_IS_VALID(movie.movieFragmentInterval));
    wait_duration(movie,1.52);
    [movie pauseRecording];
    wait_event(delegate);
    CHECK(movie.recording && movie.recordingPaused);
    puts("ACTIVE");fflush(stdout);
    CHECK(getchar()=='F');
    [movie resumeRecording];
    wait_event(delegate);
    [movie stopRecording];
    wait_event(delegate);
    [session stopRunning];
}

int main(int argc,char **argv) {
    @autoreleasepool {
        if(argc==4 && !strcmp(argv[1],"probe"))return encoder_available(atoi(argv[2]),atoi(argv[3]));
        CHECK(argc==4 || (argc==5 && !strcmp(argv[4],"fragments")));
        NSString *node=[NSString stringWithUTF8String:argv[1]], *audioID=[NSString stringWithUTF8String:argv[2]];
        NSString *directory=[NSString stringWithUTF8String:argv[3]];
        // Host checks this idle loopback's identity. Selection avoids opening
        // unrelated physical camera devices while enumerating video sources.
        AVCaptureDevice *camera=[[[AVCaptureDevice alloc] mineInitWithIdentifier:node name:@"Test loopback"
                                                                          kind:MINE_CAPTURE_VIDEO] autorelease];
        AVCaptureDevice *microphone=nil;
        for(AVCaptureDevice *candidate in [AVCaptureDevice devicesWithMediaType:AVMediaTypeAudio])
            if([candidate.uniqueID isEqual:audioID]){microphone=candidate;break;}
        CHECK(camera && microphone);
        NSError *error=nil;
        AVCaptureDeviceInput *video=[AVCaptureDeviceInput deviceInputWithDevice:camera error:&error];
        CHECK(video && !error);
        AVCaptureDeviceInput *audio=[AVCaptureDeviceInput deviceInputWithDevice:microphone error:&error];
        CHECK(audio && !error);
        AVCaptureSession *session=[[[AVCaptureSession alloc] init] autorelease];
        AVCaptureMovieFileOutput *movie=[[[AVCaptureMovieFileOutput alloc] init] autorelease];
        CHECK(CMTimeCompare(movie.movieFragmentInterval,CMTimeMake(10,1))==0);
        @try {
            movie.movieFragmentInterval=kCMTimeZero;
            CHECK(NO);
        } @catch(NSException *error) {
            CHECK([error.name isEqual:NSInvalidArgumentException]);
        }
        CHECK([session canAddInput:audio]);[session addInput:audio];
        CHECK([session canAddOutput:movie]);[session addOutput:movie];
        CHECK([session canAddInput:video]);[session addInput:video];
        CHECK(movie.connections.count==2);
        check_connection(movie,video,AVMediaTypeVideo);
        check_connection(movie,audio,AVMediaTypeAudio);
        CHECK([movie.availableVideoCodecTypes containsObject:AVVideoCodecH264]);
        AVCaptureConnection *audioConnection=[movie connectionWithMediaType:AVMediaTypeAudio];
        NSDictionary *audioSettings=@{AVEncoderBitRateKey:@128000};
        CHECK([[movie supportedOutputSettingsKeysForConnection:audioConnection] containsObject:AVEncoderBitRateKey]);
        [movie setOutputSettings:audioSettings forConnection:audioConnection];
        CHECK([[movie outputSettingsForConnection:audioConnection] isEqual:audioSettings]);
        if(argc==5) {
            holdFragmentedMovie(session,movie,directory);
            return 0;
        }
        movie.movieFragmentInterval=kCMTimeInvalid;
        CHECK(!CMTIME_IS_VALID(movie.movieFragmentInterval));
        record(session,movie,directory,@"dual.mov",YES,stopFile);
        [session removeInput:audio];
        CHECK(movie.connections.count==1 && ![movie connectionWithMediaType:AVMediaTypeAudio]);
        check_connection(movie,video,AVMediaTypeVideo);
        record(session,movie,directory,@"video.mov",NO,stopSession);
        [session removeInput:video];
        CHECK([session canAddInput:audio]);[session addInput:audio];
        CHECK(movie.connections.count==1 && ![movie connectionWithMediaType:AVMediaTypeVideo]);
        check_connection(movie,audio,AVMediaTypeAudio);
        movie.maxRecordedDuration=CMTimeMake(2,5);
        record(session,movie,directory,@"audio.mov",NO,durationLimit);
    }
    return 0;
}
