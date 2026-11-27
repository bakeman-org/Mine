/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreImage/CoreImage.h>

@interface CIQRCodeFeature (MineQRCode)
@property(readonly) NSData *minePayloadData;
@end

@interface CIDetector (MineQRCode)
- (NSArray<CIQRCodeFeature *> *)mineQRFeaturesInExtent:(CGRect)extent
    fillGrayscale:(BOOL (^)(uint8_t *pixels, size_t width, size_t height))fill;
@end
