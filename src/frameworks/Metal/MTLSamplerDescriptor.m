/* SPDX-License-Identifier: MIT */
#import <Metal/Metal.h>

@implementation MTLSamplerDescriptor
@synthesize minFilter=_minFilter, magFilter=_magFilter, mipFilter=_mipFilter,
            sAddressMode=_sAddressMode, tAddressMode=_tAddressMode, rAddressMode=_rAddressMode,
            compareFunction=_compareFunction, maxAnisotropy=_maxAnisotropy,
            normalizedCoordinates=_normalizedCoordinates;
- (instancetype)init {
    if ((self=[super init])) {
        _normalizedCoordinates=YES;
        _maxAnisotropy=1;
    }
    return self;
}
@end
