/* SPDX-License-Identifier: MIT -- real CPU-mapped same-size NV12 transfer. */
#import <VideoToolbox/VideoToolbox.h>
#import <mine/media_private.h>
#import <Foundation/NSObjCRuntime.h>
#include <pthread.h>
@interface MineVTPixelTransfer : NSObject {
@public pthread_mutex_t mutex;BOOL invalid;
}
@end
@implementation MineVTPixelTransfer
- (instancetype)init {
    if ((self=[super init]) && pthread_mutex_init(&mutex,NULL)) {
        [super dealloc];return nil;
    }
    return self;
}
- (void)dealloc { pthread_mutex_destroy(&mutex);[super dealloc]; }
@end
OSStatus VTPixelTransferSessionCreate(CFAllocatorRef allocator,VTPixelTransferSessionRef *out) {
    if(!out)return kVTParameterErr;*out=NULL;
    if(allocator && allocator!=kCFAllocatorSystemDefault)return kVTParameterErr;
    MineVTPixelTransfer *session=[MineVTPixelTransfer new];
    if(!session)return kVTAllocationFailedErr;
    *out=(VTPixelTransferSessionRef)session;return 0;
}
void VTPixelTransferSessionInvalidate(VTPixelTransferSessionRef value) {
    if(!value)return;MineVTPixelTransfer *session=(MineVTPixelTransfer *)value;
    pthread_mutex_lock(&session->mutex);session->invalid=YES;pthread_mutex_unlock(&session->mutex);
}
OSStatus VTPixelTransferSessionTransferImage(VTPixelTransferSessionRef value,CVPixelBufferRef source,CVPixelBufferRef destination) {
    if(!value || !source || !destination)return kVTParameterErr;
    MineVTPixelTransfer *session=(MineVTPixelTransfer *)value;
    CFRetain(session);CVPixelBufferRetain(source);CVPixelBufferRetain(destination);
    pthread_mutex_lock(&session->mutex);OSStatus result;
    if(session->invalid)result=kVTInvalidSessionErr;
    else {
        int e=mine_cv_pixel_transfer_nv12(source,destination);
        result=e==0?0:e==kCVReturnAllocationFailed?kVTAllocationFailedErr:
            e==kCVReturnInvalidArgument?kVTParameterErr:kVTPixelTransferNotSupportedErr;
    }
    pthread_mutex_unlock(&session->mutex);
    CVPixelBufferRelease(destination);CVPixelBufferRelease(source);CFRelease(session);return result;
}
