/* SPDX-License-Identifier: MIT -- real Guest PCM -> model -> result callback smoke. */
#import <SoundAnalysis/SoundAnalysis.h>
#include <stdio.h>
@interface Observe:NSObject<SNResultsObserving>{@public unsigned results,done,failed;double silence;}
@end
@implementation Observe
- (void)request:(id<SNRequest>)r didProduceResult:(id<SNResult>)v{(void)r;results++;SNClassificationResult *x=(id)v;silence=[x classificationForIdentifier:@"silence"].confidence;printf("result %u top=%s score=%g time=%g duration=%g classes=%lu\n",results,[[x.classifications firstObject]identifier].UTF8String,[[x.classifications firstObject]confidence],(double)x.timeRange.start.value/x.timeRange.start.timescale,(double)x.timeRange.duration.value/x.timeRange.duration.timescale,(unsigned long)x.classifications.count);}
- (void)request:(id<SNRequest>)r didFailWithError:(NSError *)e{(void)r;failed++;fprintf(stderr,"backend failure: %s\n",e.description.UTF8String);}
- (void)requestDidComplete:(id<SNRequest>)r{(void)r;done++;}
@end
int main(void){@autoreleasepool{
 NSError *error=nil;SNClassifySoundRequest *r=[[SNClassifySoundRequest alloc]initWithClassifierIdentifier:SNClassifierIdentifierVersion1 error:&error];if(!r){fprintf(stderr,"request: %s\n",error.description.UTF8String);return 1;}
 AVAudioFormat *format=[[AVAudioFormat alloc]initStandardFormatWithSampleRate:16000 channels:1];SNAudioStreamAnalyzer *analyzer=[[SNAudioStreamAnalyzer alloc]initWithFormat:format];Observe *o=[Observe new];
 if(![analyzer addRequest:r withObserver:o error:&error]){fprintf(stderr,"add: %s domain=%s code=%ld underlying=%s code=%ld\n",error.description.UTF8String,error.domain.UTF8String,(long)error.code,[error.userInfo[NSUnderlyingErrorKey] description].UTF8String,(long)[error.userInfo[NSUnderlyingErrorKey] code]);return 2;}
 AVAudioPCMBuffer *b=[[AVAudioPCMBuffer alloc]initWithPCMFormat:format frameCapacity:15600];b.frameLength=15600;[analyzer analyzeAudioBuffer:b atAudioFramePosition:32000];[b release];[analyzer completeAnalysis];
 printf("smoke results=%u done=%u failed=%u known=%lu silence=%g\n",o->results,o->done,o->failed,(unsigned long)r.knownClassifications.count,o->silence);BOOL ok=o->results&&o->done==1&&!o->failed&&o->silence>.5;[analyzer release];[o release];[r release];[format release];return ok?0:3;
}}
