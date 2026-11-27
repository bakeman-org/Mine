/* SPDX-License-Identifier: MIT -- true unattached tap lifecycle; no fake audio. */
#import <Foundation/Foundation.h>
#include <MediaToolbox/MediaToolbox.h>
#include <string.h>
enum { MineTapParamError=-50,MineTapUnimplemented=-4,MineTapMemoryFull=-108 };
@interface MineAudioProcessingTap:NSObject {
@public
 MTAudioProcessingTapCallbacks callbacks;
 void *storage;
 BOOL initialized;
}
@end
@implementation MineAudioProcessingTap
- (void)dealloc {
 if(initialized&&callbacks.finalize)callbacks.finalize((MTAudioProcessingTapRef)self);
 [super dealloc];
}
@end
OSStatus MTAudioProcessingTapCreate(CFAllocatorRef allocator,const MTAudioProcessingTapCallbacks *callbacks,MTAudioProcessingTapCreationFlags flags,MTAudioProcessingTapRef *out) {
 if(out)*out=NULL;
 if(!out||!callbacks||callbacks->version!=0||!callbacks->process||
    (flags!=kMTAudioProcessingTapCreationFlag_PreEffects&&flags!=kMTAudioProcessingTapCreationFlag_PostEffects))return MineTapParamError;
 /* NSObject-backed CF objects currently use Mine's system object allocator.
  * Reject other allocators explicitly rather than silently ignoring them. */
 if(allocator!=kCFAllocatorDefault&&allocator!=kCFAllocatorSystemDefault)return MineTapUnimplemented;
 MineAudioProcessingTap*tap=[[MineAudioProcessingTap alloc]init];
 if(!tap)return MineTapMemoryFull;
 memcpy(&tap->callbacks,callbacks,sizeof(tap->callbacks));
 tap->storage=NULL;tap->initialized=YES;
 @try {if(tap->callbacks.init)tap->callbacks.init((MTAudioProcessingTapRef)tap,tap->callbacks.clientInfo,&tap->storage);}
 @catch(id error){[tap release];return MineTapParamError;}
 *out=(MTAudioProcessingTapRef)tap;return 0;
}
void *MTAudioProcessingTapGetStorage(MTAudioProcessingTapRef reference) {
 id value=(id)reference;
 if(!value||![value isKindOfClass:[MineAudioProcessingTap class]])return NULL;
 return ((MineAudioProcessingTap*)value)->storage;
}
OSStatus MTAudioProcessingTapGetSourceAudio(MTAudioProcessingTapRef reference,CMItemCount frames,AudioBufferList *buffers,MTAudioProcessingTapFlags *flags,CMTimeRange *range,CMItemCount *provided) {
 if(flags)*flags=0;if(provided)*provided=0;
 if(range)memset(range,0,sizeof(*range));
 id value=(id)reference;
 if(!value||![value isKindOfClass:[MineAudioProcessingTap class]]||frames<0||!buffers)return MineTapParamError;
 /* A created tap is not a source. Until AVAudioMix supplies a real processing
  * context, no prepare/process/unprepare event or PCM may be fabricated. */
 return MineTapUnimplemented;
}
