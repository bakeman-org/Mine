/* SPDX-License-Identifier: MIT */
#pragma once
#import <QuartzCore/CALayer.h>
typedef enum CAConstraintAttribute : int {kCAConstraintMinX=0,kCAConstraintMidX=1,kCAConstraintMaxX=2,kCAConstraintWidth=3,kCAConstraintMinY=4,kCAConstraintMidY=5,kCAConstraintMaxY=6,kCAConstraintHeight=7} CAConstraintAttribute;
@interface CAConstraint : NSObject <NSCoding>
+ (instancetype)constraintWithAttribute:(CAConstraintAttribute)attribute relativeTo:(NSString *)name attribute:(CAConstraintAttribute)source;
+ (instancetype)constraintWithAttribute:(CAConstraintAttribute)attribute relativeTo:(NSString *)name attribute:(CAConstraintAttribute)source offset:(CGFloat)offset;
+ (instancetype)constraintWithAttribute:(CAConstraintAttribute)attribute relativeTo:(NSString *)name attribute:(CAConstraintAttribute)source scale:(CGFloat)scale offset:(CGFloat)offset;
- (instancetype)initWithAttribute:(CAConstraintAttribute)attribute relativeTo:(NSString *)name attribute:(CAConstraintAttribute)source scale:(CGFloat)scale offset:(CGFloat)offset;
@property(nonatomic,readonly) CAConstraintAttribute attribute,sourceAttribute;
@property(nonatomic,readonly,copy) NSString *sourceName;
@property(nonatomic,readonly) CGFloat scale,offset;
@end
@interface CAConstraintLayoutManager : NSObject
+ (instancetype)layoutManager;
- (void)layoutSublayersOfLayer:(CALayer *)layer;
@end
@interface CALayer (CAConstraint)
- (void)addConstraint:(CAConstraint *)constraint;
@end
