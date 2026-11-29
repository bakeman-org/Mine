/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>
@implementation MTLCaptureManager
+ (instancetype)sharedCaptureManager { static MTLCaptureManager *manager; @synchronized(self) { if (!manager) manager = [self new]; } return manager; }
- (id)newCaptureScopeWithCommandQueue:(id)queue { (void)queue; return nil; }
@end
@implementation MTLCaptureDescriptor
@end
