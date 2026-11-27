/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>
@implementation MTLDepthStencilDescriptor
@synthesize depthCompareFunction=_depthCompareFunction, depthWriteEnabled=_depthWriteEnabled, frontFaceStencil=_frontFaceStencil, backFaceStencil=_backFaceStencil;
- (instancetype)init { if ((self=[super init])) { _depthCompareFunction=7; _depthWriteEnabled=NO; } return self; }
- (void)dealloc { [_frontFaceStencil release]; [_backFaceStencil release]; [super dealloc]; }
@end
