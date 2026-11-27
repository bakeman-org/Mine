/* SPDX-License-Identifier: MIT */
#import "CAAnimationPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#include <math.h>

@interface CALayer (MineReplicatorState)
- (NSArray *)mineLayerKeys;
- (BOOL)mineShouldRunImplicitActions;
- (void)mineWillChange:(NSString *)key old:(id)previous value:(id)value;
@end

CGAffineTransform mineCAReplicatorStep(CAReplicatorLayer *layer, CGPoint center) {
    CGAffineTransform step = CATransform3DGetAffineTransform(layer.instanceTransform);
    step.tx += center.x - step.a * center.x - step.c * center.y;
    step.ty += center.y - step.b * center.x - step.d * center.y;
    return step;
}

@implementation CAReplicatorLayer {
    CGColorRef _instanceColor;
}
- (instancetype)init {
    if ((self = [super init])) {
        _instanceCount = 1;
        _instanceTransform = CATransform3DIdentity;
        _instanceColor = CGColorCreateGenericGray(1, 1);
    }
    return self;
}
- (NSArray *)mineLayerKeys {
    return [[super mineLayerKeys] arrayByAddingObjectsFromArray:@[@"instanceCount", @"preservesDepth", @"instanceDelay",
        @"instanceTransform", @"instanceRedOffset", @"instanceGreenOffset", @"instanceBlueOffset", @"instanceAlphaOffset"]];
}
- (id)valueForKey:(NSString *)key {
    if ([key isEqual:@"instanceTransform"]) return [NSValue valueWithCATransform3D:_instanceTransform];
    return [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    if ([key isEqual:@"instanceTransform"]) { self.instanceTransform = [value CATransform3DValue]; return; }
    [super setValue:value forKey:key];
}
- (instancetype)initWithLayer:(id)layer {
    if ((self = [super initWithLayer:layer])) self.instanceColor = [(CAReplicatorLayer *)layer instanceColor];
    return self;
}
#define REPLICATOR_SCALAR(Type, Property, Setter) \
- (void)set##Setter:(Type)value { \
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@#Property old:@(_##Property) value:@(value)]; \
    _##Property = value; [self mineInvalidateHost]; \
}
REPLICATOR_SCALAR(NSInteger, instanceCount, InstanceCount)
REPLICATOR_SCALAR(BOOL, preservesDepth, PreservesDepth)
REPLICATOR_SCALAR(CFTimeInterval, instanceDelay, InstanceDelay)
REPLICATOR_SCALAR(float, instanceRedOffset, InstanceRedOffset)
REPLICATOR_SCALAR(float, instanceGreenOffset, InstanceGreenOffset)
REPLICATOR_SCALAR(float, instanceBlueOffset, InstanceBlueOffset)
REPLICATOR_SCALAR(float, instanceAlphaOffset, InstanceAlphaOffset)
#undef REPLICATOR_SCALAR
- (void)setInstanceTransform:(CATransform3D)value {
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"instanceTransform" old:[NSValue valueWithCATransform3D:_instanceTransform]
        value:[NSValue valueWithCATransform3D:value]];
    _instanceTransform = value;
    [self mineInvalidateHost];
}
- (CGColorRef)instanceColor { return _instanceColor; }
- (void)setInstanceColor:(CGColorRef)color {
    if ([self mineShouldRunImplicitActions]) [self mineWillChange:@"instanceColor" old:(id)_instanceColor value:(id)color];
    if (color != _instanceColor) {
        CGColorRetain(color);
        CGColorRelease(_instanceColor);
        _instanceColor = color;
        [self mineInvalidateHost];
    }
}
- (void)mineRenderSublayersInContext:(CGContextRef)context {
    if (self.instanceCount <= 0 || !self.sublayers.count) return;
    CGRect bounds = self.bounds;
    CGPoint center = {CGRectGetMidX(bounds), CGRectGetMidY(bounds)};
    CGAffineTransform step = mineCAReplicatorStep(self, center);
    CGContextSaveGState(context);
    @try {
        for (NSInteger i = 0; i < self.instanceCount; ++i) {
            [super mineRenderSublayersInContext:context];
            CGContextConcatCTM(context, step);
        }
    } @finally { CGContextRestoreGState(context); }
}
- (void)dealloc { CGColorRelease(_instanceColor); [super dealloc]; }
@end
