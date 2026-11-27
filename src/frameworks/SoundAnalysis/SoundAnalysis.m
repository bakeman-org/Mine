/* SPDX-License-Identifier: MIT -- original Mine sliding PCM windows and genuine model IPC.
 * The configured backend is open YAMNet, not Apple's built-in trained classifier. */
#import <SoundAnalysis/SoundAnalysis.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdint.h>
#include <poll.h>
#include <errno.h>
#include <string.h>

SNClassifierIdentifier const SNClassifierIdentifierVersion1=@"version1";
NSString *const SNErrorDomain=@"SNErrorDomain";
static NSError *saError(NSInteger code,NSString *text){return [NSError errorWithDomain:SNErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:text}];}
static NSString *resources(void){NSString *root=[NSProcessInfo processInfo].environment[@"MINE_SOUND_CLASSIFIER_ROOT"];return root.length?root:[NSBundle bundleForClass:[SNAudioStreamAnalyzer class]].resourcePath;}
static CMTime timeValue(double seconds){return CMTimeMake((int64_t)llround(seconds*60000000.0),60000000);}
static double seconds(CMTime t){return CMTIME_IS_VALID(t)&&t.timescale>0?(double)t.value/t.timescale:NAN;}

@interface SNClassification ()
- (instancetype)mineInit:(NSString *)identifier score:(double)score;
@end
@implementation SNClassification {NSString *_identifier;double _confidence;}
- (instancetype)mineInit:(NSString *)identifier score:(double)score{if((self=[super init])){_identifier=[identifier copy];_confidence=score;}return self;}
- (NSString *)identifier{return _identifier;}
- (double)confidence{return _confidence;}
- (void)dealloc{[_identifier release];[super dealloc];}
@end
@interface SNClassificationResult ()
- (instancetype)mineInit:(const float *)scores labels:(NSArray *)labels range:(CMTimeRange)range;
@end
@implementation SNClassificationResult {NSArray *_classifications;NSDictionary *_byIdentifier;CMTimeRange _timeRange;}
- (instancetype)mineInit:(const float *)scores labels:(NSArray *)labels range:(CMTimeRange)range{
 if(!(self=[super init]))return nil;NSMutableArray *values=[NSMutableArray array];NSMutableDictionary *index=[NSMutableDictionary dictionary];
 for(NSUInteger i=0;i<labels.count;i++){SNClassification *c=[[[SNClassification alloc]mineInit:labels[i][@"identifier"]score:scores[i]]autorelease];[values addObject:c];index[c.identifier]=c;}
 _classifications=[[values sortedArrayUsingComparator:^NSComparisonResult(SNClassification *a,SNClassification *b){return a.confidence>b.confidence?NSOrderedAscending:a.confidence<b.confidence?NSOrderedDescending:NSOrderedSame;}]copy];
 _byIdentifier=[index copy];_timeRange=range;return self;
}
- (NSArray *)classifications{return _classifications;}
- (CMTimeRange)timeRange{return _timeRange;}
- (SNClassification *)classificationForIdentifier:(NSString *)identifier{return [identifier isKindOfClass:[NSString class]]?_byIdentifier[identifier]:nil;}
- (void)dealloc{[_classifications release];[_byIdentifier release];[super dealloc];}
@end

@interface SNClassifySoundRequest ()
- (NSArray *)mineLabels;
@end
@implementation SNClassifySoundRequest {CMTime _windowDuration;double _overlapFactor;NSArray *_labels,*_known;}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithClassifierIdentifier:(SNClassifierIdentifier)identifier error:(NSError **)error{
 if(!(self=[super init]))return nil;if(error)*error=nil;
 if(![identifier isEqual:SNClassifierIdentifierVersion1]){if(error)*error=saError(SNErrorCodeInvalidModel,@"Unsupported classifier identifier");[self release];return nil;}
 NSString *root=resources();NSData *data=[NSData dataWithContentsOfFile:[root stringByAppendingPathComponent:@"classes.json"]];id labels=data?[NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]:nil;
 if(![labels isKindOfClass:[NSArray class]]||[labels count]!=521||![[NSFileManager defaultManager]fileExistsAtPath:[root stringByAppendingPathComponent:@"yamnet.tflite"]]){if(error)*error=saError(SNErrorCodeInvalidModel,@"The open sound classification model is not available");[self release];return nil;}
 NSMutableArray *known=[NSMutableArray array];NSMutableSet *unique=[NSMutableSet set];
 for(id row in labels){id key=[row isKindOfClass:[NSDictionary class]]?row[@"identifier"]:nil;if(![key isKindOfClass:[NSString class]]||![key length]||[unique containsObject:key]){if(error)*error=saError(SNErrorCodeInvalidModel,@"Invalid classifier label map");[self release];return nil;}[unique addObject:key];[known addObject:key];}
 _labels=[labels copy];_known=[known copy];_windowDuration=CMTimeMake(15600,16000);_overlapFactor=.5;return self;
}
- (CMTime)windowDuration{@synchronized(self){return _windowDuration;}}
- (void)setWindowDuration:(CMTime)t{double s=seconds(t);if(!isfinite(s)||s<.5||s>15||t.epoch)[[NSException exceptionWithName:NSInvalidArgumentException reason:@"Window duration must be between 0.5 and 15 seconds" userInfo:nil]raise];@synchronized(self){_windowDuration=t;}}
- (double)overlapFactor{@synchronized(self){return _overlapFactor;}}
- (void)setOverlapFactor:(double)v{if(!isfinite(v)||v<0||v>=1)[[NSException exceptionWithName:NSInvalidArgumentException reason:@"Overlap must be at least zero and less than one" userInfo:nil]raise];@synchronized(self){_overlapFactor=v;}}
- (NSArray *)knownClassifications{return _known;}
- (NSArray *)mineLabels{return _labels;}
- (void)dealloc{[_labels release];[_known release];[super dealloc];}
@end

@interface MineSNEntry:NSObject{@public SNClassifySoundRequest *request;id<SNResultsObserving> observer;uint64_t next,window,hop;BOOL active;}
@end
@implementation MineSNEntry
- (void)dealloc{[request release];[observer release];[super dealloc];}
@end
static char queueKey;
@interface SNAudioStreamAnalyzer ()
- (void)mineSync:(void(^)(void))block;
- (BOOL)mineStartWorker:(NSError **)error;
- (void)mineStopWorker;
- (NSData *)mineRead:(NSUInteger)size;
- (NSData *)mineInfer:(NSData *)data error:(NSError **)error;
- (void)mineFail:(NSError *)error;
- (void)mineEmit:(BOOL)final;
- (void)mineConsume:(NSData *)mono position:(int64_t)position error:(NSError *)error;
@end
@implementation SNAudioStreamAnalyzer {
 AVAudioFormat *_format;dispatch_queue_t _queue;NSMutableArray *_entries;NSMutableData *_samples;
 uint64_t _base,_total;int64_t _origin;BOOL _began,_terminal,_finishing;
 NSTask *_worker;NSFileHandle *_input,*_output;
}
- (instancetype)init{[self release];return nil;}
- (instancetype)initWithFormat:(AVAudioFormat *)format{
 if(!(self=[super init]))return nil;
 if(![format isKindOfClass:[AVAudioFormat class]]||!isfinite(format.sampleRate)||format.sampleRate<1||format.sampleRate>384000||!format.channelCount||format.channelCount>32||
    (format.commonFormat!=AVAudioPCMFormatFloat32&&format.commonFormat!=AVAudioPCMFormatInt16&&format.commonFormat!=AVAudioPCMFormatInt32)){[self release];return nil;}
 _format=[format retain];_entries=[NSMutableArray new];_samples=[NSMutableData new];_queue=dispatch_queue_create("org.mine.SoundAnalysis",NULL);
 if(!_queue){[self release];return nil;}dispatch_queue_set_specific(_queue,&queueKey,self,NULL);return self;
}
- (void)mineSync:(void(^)(void))block{if(dispatch_get_specific(&queueKey)==self)block();else dispatch_sync(_queue,block);}
- (NSData *)mineRead:(NSUInteger)n{
 NSMutableData *result=[NSMutableData dataWithCapacity:n];
 while(result.length<n){struct pollfd p={_output.fileDescriptor,POLLIN,0};int ok;do{ok=poll(&p,1,10000);}while(ok<0&&errno==EINTR);if(ok<=0)return nil;
  NSData *part=[_output readDataOfLength:n-result.length];if(!part.length)return nil;[result appendData:part];}
 return result;
}
- (BOOL)mineStartWorker:(NSError **)error{
 if(_worker)return YES;NSString *root=resources();NSDictionary *config=[NSDictionary dictionaryWithContentsOfFile:[root stringByAppendingPathComponent:@"backend.plist"]];NSString *python=config[@"python"];
 if(![python isKindOfClass:[NSString class]]){if(error)*error=saError(SNErrorCodeInvalidModel,@"The classification backend is not configured");return NO;}
 NSTask *task=[NSTask new];NSPipe *in=[NSPipe pipe],*out=[NSPipe pipe];task.launchPath=python;task.arguments=@[@"-B",[root stringByAppendingPathComponent:@"worker.py"],root];task.standardInput=in;task.standardOutput=out;task.standardError=[NSFileHandle fileHandleWithStandardError];
 NSMutableDictionary *env=[NSMutableDictionary dictionaryWithDictionary:[NSProcessInfo processInfo].environment];env[@"OPENBLAS_NUM_THREADS"]=@"1";env[@"OMP_NUM_THREADS"]=@"1";env[@"CUDA_VISIBLE_DEVICES"]=@"-1";task.environment=env;
 NSError *launch=nil;if(![task launchAndReturnError:&launch]){if(error)*error=[NSError errorWithDomain:SNErrorDomain code:SNErrorCodeOperationFailed userInfo:@{NSLocalizedDescriptionKey:@"The classification backend could not be started",NSUnderlyingErrorKey:launch?:saError(SNErrorCodeUnknownError,@"Unknown task launch failure")}];[task release];return NO;}
 _worker=task;_input=[[in fileHandleForWriting]retain];_output=[[out fileHandleForReading]retain];
 @try{NSData *header=[self mineRead:16];if(header.length==16){uint32_t h[4];memcpy(h,header.bytes,16);if(h[0]==0x534e4152&&h[1]==0&&h[2]==521&&h[3]==0)return YES;}}@catch(id exception){(void)exception;}
 [self mineStopWorker];if(error)*error=saError(SNErrorCodeInvalidModel,@"The classification model could not be loaded");return NO;
}
- (void)mineStopWorker{
 @try{[_input closeFile];}@catch(id e){(void)e;}
 @try{if(_worker.running)[_worker terminate];[_worker waitUntilExit];}@catch(id e){(void)e;}
 @try{[_output closeFile];}@catch(id e){(void)e;}
 [_input release];_input=nil;[_output release];_output=nil;[_worker release];_worker=nil;
}
- (NSData *)mineInfer:(NSData *)data error:(NSError **)error{
 struct {uint32_t magic,frames;double rate;}head={0x534e4149,(uint32_t)(data.length/4),_format.sampleRate};
 @try{
  NSMutableData *packet=[NSMutableData dataWithBytes:&head length:sizeof(head)];[packet appendData:data];[_input writeData:packet];NSData *header=[self mineRead:16];
  if(header.length==16){uint32_t h[4];memcpy(h,header.bytes,16);if(h[0]==0x534e4152&&h[1]==0&&h[2]==521&&!h[3]){NSData *scores=[self mineRead:521*4];if(scores.length==521*4){const float *v=scores.bytes;BOOL valid=YES;for(unsigned i=0;i<521;i++)if(!isfinite(v[i])||v[i]<0||v[i]>1){valid=NO;break;}if(valid)return scores;}}}
 }@catch(id exception){(void)exception;}
 if(error)*error=saError(SNErrorCodeOperationFailed,@"Sound classification failed");return nil;
}
- (BOOL)addRequest:(id<SNRequest>)request withObserver:(id<SNResultsObserving>)observer error:(NSError **)error{
 if(error)*error=nil;__block BOOL accepted=NO;__block NSError *failure=nil;
 [self mineSync:^{@autoreleasepool{
  if(_terminal||![request isKindOfClass:[SNClassifySoundRequest class]]||![observer respondsToSelector:@selector(request:didProduceResult:)])failure=[saError(SNErrorCodeOperationFailed,@"The analysis request cannot be added")retain];
  else{BOOL duplicate=NO;for(MineSNEntry *entry in _entries)if(entry->request==request)duplicate=YES;
   if(duplicate)failure=[saError(SNErrorCodeOperationFailed,@"The request is already active")retain];
   else{NSError *issue=nil;if(![self mineStartWorker:&issue])failure=[issue retain];else{
    MineSNEntry *entry=[MineSNEntry new];entry->request=[(SNClassifySoundRequest *)request retain];entry->observer=[observer retain];entry->next=_total;double duration=seconds(entry->request.windowDuration);
    entry->window=(uint64_t)llround(duration*_format.sampleRate);entry->hop=(uint64_t)llround(entry->window*(1-entry->request.overlapFactor));if(!entry->hop)entry->hop=1;entry->active=YES;[_entries addObject:entry];[entry release];accepted=YES;
   }}
  }
 }}];if(error)*error=[failure autorelease];else[failure release];return accepted;
}
- (void)removeRequest:(id<SNRequest>)request{[self mineSync:^{NSArray *copy=[[_entries copy]autorelease];for(MineSNEntry *entry in copy)if(entry->request==request){entry->active=NO;[_entries removeObjectIdenticalTo:entry];}if(!_entries.count){[_samples setLength:0];_base=_total;[self mineStopWorker];}}];}
- (void)removeAllRequests{[self mineSync:^{for(MineSNEntry *entry in _entries)entry->active=NO;[_entries removeAllObjects];[_samples setLength:0];_base=_total;[self mineStopWorker];}];}
- (void)mineFail:(NSError *)error{
 _terminal=YES;NSArray *copy=[[_entries copy]autorelease];
 for(MineSNEntry *entry in copy)if(entry->active){entry->active=NO;if([entry->observer respondsToSelector:@selector(request:didFailWithError:)])[entry->observer request:entry->request didFailWithError:error];}
 [_entries removeAllObjects];[_samples setLength:0];_base=_total;[self mineStopWorker];
}
- (void)mineEmit:(BOOL)final{
 NSArray *copy=[[_entries copy]autorelease];
 for(MineSNEntry *entry in copy){
  while(entry->active&&entry->next<_total){uint64_t available=_total-entry->next;if(!final&&available<entry->window)break;uint64_t length=available<entry->window?available:entry->window;
   NSData *block=[NSData dataWithBytes:(const char *)_samples.bytes+(entry->next-_base)*4 length:length*4];NSError *error=nil;NSData *scores=[self mineInfer:block error:&error];if(!scores){[self mineFail:error];return;}
   CMTimeRange range={timeValue(((double)_origin+entry->next)/_format.sampleRate),timeValue((double)length/_format.sampleRate)};
   SNClassificationResult *result=[[[SNClassificationResult alloc]mineInit:scores.bytes labels:[entry->request mineLabels]range:range]autorelease];
   entry->next+=entry->hop;[entry->observer request:entry->request didProduceResult:result];if(length<entry->window)break;
  }
 }
 uint64_t keep=_total;for(MineSNEntry *entry in _entries)if(entry->active&&entry->next<keep)keep=entry->next;
 if(keep>_base){[_samples replaceBytesInRange:NSMakeRange(0,(keep-_base)*4)withBytes:NULL length:0];_base=keep;}
}
- (void)mineConsume:(NSData *)mono position:(int64_t)position error:(NSError *)error{
 if(_terminal)return;if(error){[self mineFail:error];return;}if(!_entries.count)return;
 uint64_t frames=mono.length/4;if(!_began){_origin=position;_began=YES;}
 if(position<0||_total>(uint64_t)INT64_MAX||_origin>INT64_MAX-(int64_t)_total||position!=_origin+(int64_t)_total||frames>(uint64_t)INT64_MAX-_total){[self mineFail:saError(SNErrorCodeInvalidFormat,@"Audio buffers must have contiguous frame positions")];return;}
 [_samples appendData:mono];_total+=frames;[self mineEmit:NO];
}
- (void)analyzeAudioBuffer:(AVAudioPCMBuffer *)buffer atAudioFramePosition:(AVAudioFramePosition)position{
 NSError *failure=nil;NSMutableData *mono=nil;
 if(![buffer isKindOfClass:[AVAudioPCMBuffer class]]||![buffer.format isEqual:_format])failure=saError(SNErrorCodeInvalidFormat,@"The audio buffer format does not match the analyzer");
 else{@try{UInt32 frames=buffer.frameLength,channels=buffer.format.channelCount;mono=[[NSMutableData alloc]initWithLength:(NSUInteger)frames*4];float *out=mono.mutableBytes;NSUInteger stride=buffer.stride;float *const *floating=buffer.floatChannelData;int16_t *const *integer16=buffer.int16ChannelData;int32_t *const *integer32=buffer.int32ChannelData;
   for(UInt32 frame=0;frame<frames;frame++){double value=0;for(UInt32 channel=0;channel<channels;channel++){
    double sample=floating?floating[channel][frame*stride]:integer16?integer16[channel][frame*stride]/32768.0:integer32[channel][frame*stride]/2147483648.0;
    if(!isfinite(sample)){failure=saError(SNErrorCodeInvalidFormat,@"The audio buffer contains nonfinite samples");break;}value+=sample;
   }if(failure)break;value/=channels;out[frame]=(float)fmax(-1,fmin(1,value));}
  }@catch(id exception){(void)exception;failure=saError(SNErrorCodeInvalidFormat,@"The PCM buffer has invalid sample storage");}}
 dispatch_async(_queue,^{@autoreleasepool{[self mineConsume:mono position:position error:failure];}});[mono release];
}
- (void)completeAnalysis{[self mineSync:^{@autoreleasepool{if(_terminal||_finishing)return;_finishing=YES;[self mineEmit:YES];if(_terminal)return;_terminal=YES;NSArray *copy=[[_entries copy]autorelease];for(MineSNEntry *entry in copy)if(entry->active){entry->active=NO;if([entry->observer respondsToSelector:@selector(requestDidComplete:)])[entry->observer requestDidComplete:entry->request];}[_entries removeAllObjects];[_samples setLength:0];[self mineStopWorker];}}];}
- (void)dealloc{[self mineStopWorker];if(_queue)dispatch_release(_queue);[_format release];[_entries release];[_samples release];[super dealloc];}
@end
