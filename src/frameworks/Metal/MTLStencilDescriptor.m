/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>
@implementation MTLStencilDescriptor
@synthesize stencilCompareFunction=_stencilCompareFunction, stencilFailureOperation=_stencilFailureOperation, depthFailureOperation=_depthFailureOperation, depthStencilPassOperation=_depthStencilPassOperation, readMask=_readMask, writeMask=_writeMask;
- (instancetype)init { if ((self=[super init])) { _stencilCompareFunction=7; _stencilFailureOperation=0; _depthFailureOperation=0; _depthStencilPassOperation=0; _readMask=~(NSUInteger)0; _writeMask=~(NSUInteger)0; } return self; }
@end
