/* SPDX-License-Identifier: MIT */
#import "CinematicInternal.h"
#import <AVFoundation/AVFoundation.h>
#include <math.h>

@implementation CNRenderingSessionAttributes
+ (void)loadFromAsset:(AVAsset *)asset
    completionHandler:(void (^)(CNRenderingSessionAttributes *, NSError *))handler {
    if (!handler)return;
    [CNAssetInfo loadFromAsset:asset completionHandler:^(CNAssetInfo *info,NSError *error) {
        if (!info) { handler(nil,error);return; }
        CNRenderingSessionAttributes *attributes=[[[self alloc] init] autorelease];
        attributes->_renderingVersion=info.mineRenderingVersion;
        handler(attributes,nil);
    }];
}
@end

@implementation CNRenderingSessionFrameAttributes
- (instancetype)initWithSampleBuffer:(CMSampleBufferRef)sample
                   sessionAttributes:(CNRenderingSessionAttributes *)attributes {
    AVTimedMetadataGroup *group=[[[AVTimedMetadataGroup alloc] initWithSampleBuffer:sample] autorelease];
    return [self initWithTimedMetadataGroup:group sessionAttributes:attributes];
}

- (instancetype)initWithTimedMetadataGroup:(AVTimedMetadataGroup *)group
                          sessionAttributes:(CNRenderingSessionAttributes *)attributes {
    if ((self=[super init])) {
        if (![group isKindOfClass:AVTimedMetadataGroup.class] ||
            ![attributes isKindOfClass:CNRenderingSessionAttributes.class] || attributes.renderingVersion!=1) {
            [self release];return nil;
        }
        _fNumber=NAN;
        _focusDisparity=NAN;
        for (AVMetadataItem *item in group.items) {
            if ([item.identifier isEqual:@"mdta/com.apple.quicktime.aperture-float"] && item.numberValue)
                _fNumber=item.numberValue.floatValue;
            else if ([item.identifier isEqual:@"mdta/com.apple.quicktime.disparity-float"] && item.numberValue)
                _focusDisparity=item.numberValue.floatValue;
        }
        if (!isfinite(_fNumber) || _fNumber<=0 || !isfinite(_focusDisparity)) { [self release];return nil; }
    }
    return self;
}

- (id)copyWithZone:(NSZone *)zone {
    CNRenderingSessionFrameAttributes *copy=[[[self class] allocWithZone:zone] init];
    copy.fNumber=_fNumber;
    copy.focusDisparity=_focusDisparity;
    return copy;
}

- (id)mutableCopyWithZone:(NSZone *)zone { return [self copyWithZone:zone]; }
@end
