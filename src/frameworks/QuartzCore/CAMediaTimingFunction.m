/* SPDX-License-Identifier: MIT */
#import <QuartzCore/CAMediaTiming.h>
#import <QuartzCore/CAMediaTimingFunction.h>
#import <Foundation/NSException.h>

CAMediaTimingFunctionName const kCAMediaTimingFunctionLinear = @"linear";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseIn = @"easeIn";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseOut = @"easeOut";
CAMediaTimingFunctionName const kCAMediaTimingFunctionEaseInEaseOut = @"easeInEaseOut";
CAMediaTimingFunctionName const kCAMediaTimingFunctionDefault = @"default";

CAMediaTimingFillMode const kCAFillModeForwards = @"forwards";
CAMediaTimingFillMode const kCAFillModeBackwards = @"backwards";
CAMediaTimingFillMode const kCAFillModeBoth = @"both";
CAMediaTimingFillMode const kCAFillModeRemoved = @"removed";

@implementation CAMediaTimingFunction {
    float _points[4][2];
}
+ (instancetype)functionWithName:(CAMediaTimingFunctionName)name {
    if ([name isEqualToString:kCAMediaTimingFunctionLinear])
        return [self functionWithControlPoints:0 :0 :1 :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseIn])
        return [self functionWithControlPoints:.42f :0 :1 :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseOut])
        return [self functionWithControlPoints:0 :0 :.58f :1];
    if ([name isEqualToString:kCAMediaTimingFunctionEaseInEaseOut])
        return [self functionWithControlPoints:.42f :0 :.58f :1];
    if ([name isEqualToString:kCAMediaTimingFunctionDefault])
        return [[[self alloc] init] autorelease];
    return nil;
}
+ (instancetype)functionWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y {
    return [[[self alloc] initWithControlPoints:c1x :c1y :c2x :c2y] autorelease];
}
- (instancetype)init {
    return [self initWithControlPoints:.25f :.1f :.25f :1];
}
- (instancetype)initWithControlPoints:(float)c1x :(float)c1y :(float)c2x :(float)c2y {
    if ((self = [super init])) {
        _points[1][0] = c1x;
        _points[1][1] = c1y;
        _points[2][0] = c2x;
        _points[2][1] = c2y;
        _points[3][0] = _points[3][1] = 1;
    }
    return self;
}
- (void)getControlPointAtIndex:(size_t)index values:(float *)values {
    if (index > 3 || !values)
        [[NSException exceptionWithName:NSInvalidArgumentException
                                 reason:@"Invalid timing function control point" userInfo:nil] raise];
    values[0] = _points[index][0];
    values[1] = _points[index][1];
}
+ (BOOL)supportsSecureCoding {
    return YES;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeFloat:_points[1][0] forKey:@"MineC1X"];
    [coder encodeFloat:_points[1][1] forKey:@"MineC1Y"];
    [coder encodeFloat:_points[2][0] forKey:@"MineC2X"];
    [coder encodeFloat:_points[2][1] forKey:@"MineC2Y"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithControlPoints:[coder decodeFloatForKey:@"MineC1X"]
                                      :[coder decodeFloatForKey:@"MineC1Y"]
                                      :[coder decodeFloatForKey:@"MineC2X"]
                                      :[coder decodeFloatForKey:@"MineC2Y"]];
}
@end
