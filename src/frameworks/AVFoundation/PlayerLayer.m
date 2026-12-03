/* SPDX-License-Identifier: MIT */
/* AVPlayerLayer is the display surface of an AVPlayer. Guests only link the
 * class to hold a layer reference; Mine's guest video path renders through
 * the AppKit view hierarchy, so the layer has no backing frame content. */
#import <Foundation/Foundation.h>

@class CALayer;
@interface CALayer : NSObject
@end

@implementation CALayer
@end

@interface AVPlayerLayer : NSObject
@property(nonatomic, strong) id layer;
@end

@implementation AVPlayerLayer {
    id _layer;
}
+ (AVPlayerLayer *)playerLayerWithPlayer:(id)player {
    (void)player;
    return [[self alloc] init];
}
- (instancetype)init {
    if ((self = [super init])) _layer = [[CALayer alloc] init];
    return self;
}
- (id)layer { return _layer; }
@end
