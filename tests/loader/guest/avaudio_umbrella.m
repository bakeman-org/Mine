/* SPDX-License-Identifier: MIT -- linked only to AVFoundation umbrella, not directly AVFAudio. */
#import <Foundation/Foundation.h>
#import <AVFoundation/AVFoundation.h>
#include <stdio.h>
int main(void){@autoreleasepool{
    AVAudioFormat *format=[[AVAudioFormat alloc]initStandardFormatWithSampleRate:48000 channels:2];
    AVAudioPCMBuffer *buffer=[[AVAudioPCMBuffer alloc]initWithPCMFormat:format frameCapacity:8];
    buffer.frameLength=2;buffer.floatChannelData[1][1]=.75f;
    BOOL ok=format && buffer && buffer.format==format && [buffer isKindOfClass:[AVAudioBuffer class]] &&
        NSClassFromString(@"AVAudioFormat")==[AVAudioFormat class] &&
        NSClassFromString(@"AVAudioPCMBuffer")==[AVAudioPCMBuffer class] &&
        buffer.floatChannelData[1][1]==.75f && [AVMediaTypeAudio isEqual:@"soun"] && [AVCaptureDevice class]!=Nil;
    printf("umbrella shared_classes=%d legacy_capture_class=%d sample=%g\n",ok,[AVCaptureDevice class]!=Nil,buffer.floatChannelData[1][1]);
    [buffer release];[format release];return ok?0:1;
}}
