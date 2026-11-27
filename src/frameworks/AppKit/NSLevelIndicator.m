/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#include <math.h>

@implementation NSLevelIndicatorCell
@synthesize levelIndicatorStyle=_levelIndicatorStyle,minValue=_minValue,maxValue=_maxValue,
            warningValue=_warningValue,criticalValue=_criticalValue,numberOfTickMarks=_numberOfTickMarks,
            numberOfMajorTickMarks=_numberOfMajorTickMarks,tickMarkPosition=_tickMarkPosition;
- (instancetype)init { return [self initWithLevelIndicatorStyle:NSLevelIndicatorStyleContinuousCapacity]; }
- (instancetype)initWithLevelIndicatorStyle:(NSLevelIndicatorStyle)style {
    if ((self=[super init])) { _levelIndicatorStyle=style;_maxValue=1;_warningValue=_criticalValue=INFINITY;self.doubleValue=0; }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        _levelIndicatorStyle=[coder containsValueForKey:@"NSIndicatorStyle"] ? [coder decodeIntegerForKey:@"NSIndicatorStyle"] : NSLevelIndicatorStyleContinuousCapacity;
        _minValue=[coder decodeDoubleForKey:@"NSMinValue"];
        _maxValue=[coder containsValueForKey:@"NSMaxValue"] ? [coder decodeDoubleForKey:@"NSMaxValue"] : 1;
        _warningValue=[coder containsValueForKey:@"NSWarningValue"] ? [coder decodeDoubleForKey:@"NSWarningValue"] : INFINITY;
        _criticalValue=[coder containsValueForKey:@"NSCriticalValue"] ? [coder decodeDoubleForKey:@"NSCriticalValue"] : INFINITY;
        _numberOfTickMarks=[coder decodeIntegerForKey:@"NSNumberOfTickMarks"];
        _numberOfMajorTickMarks=[coder decodeIntegerForKey:@"NSNumberOfMajorTickMarks"];
        _tickMarkPosition=[coder decodeIntegerForKey:@"NSTickMarkPosition"];
    }
    return self;
}
- (void)setDoubleValue:(double)value {
    if (isfinite(value)) [super setDoubleValue:fmax(_minValue,fmin(_maxValue,value))];
}
- (void)setMinValue:(double)value {
    if (!isfinite(value)) return;
    _minValue=value;_maxValue=fmax(_maxValue,value);self.doubleValue=self.doubleValue;
    self.controlView.needsDisplay=YES;
}
- (void)setMaxValue:(double)value {
    if (!isfinite(value)) return;
    _maxValue=value;_minValue=fmin(_minValue,value);self.doubleValue=self.doubleValue;
    self.controlView.needsDisplay=YES;
}
- (double)tickMarkValueAtIndex:(NSInteger)index {
    if (index<0 || index>=_numberOfTickMarks) mineRaise(NSRangeException,@"Level indicator tick index is out of range");
    double fraction=_numberOfTickMarks>1 ? (double)index/(_numberOfTickMarks-1) : 0;
    return _minValue+fraction*(_maxValue-_minValue);
}
- (NSRect)mineTickAtIndex:(NSInteger)index frame:(NSRect)frame flipped:(BOOL)flipped {
    double value=[self tickMarkValueAtIndex:index];
    CGFloat fraction=_maxValue>_minValue ? (value-_minValue)/(_maxValue-_minValue) : 0;
    CGFloat length=3;
    NSInteger major=_numberOfMajorTickMarks<_numberOfTickMarks ? _numberOfMajorTickMarks : _numberOfTickMarks;
    if (major>0 && (!index || (major>1 && fabs(round(fraction*(major-1))-fraction*(major-1))<.0001))) length=5;
    BOOL top=(_tickMarkPosition==NSTickMarkPositionAbove)!=flipped;
    return NSMakeRect(NSMinX(frame)+.5+fraction*fmax(0,NSWidth(frame)-2),
        top ? NSMaxY(frame)-length : NSMinY(frame),1,length);
}
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index {
    return [self mineTickAtIndex:index frame:self.controlView.bounds flipped:self.controlView.flipped];
}
static NSColor *levelColor(NSLevelIndicatorCell *cell,NSLevelIndicator *control,double value) {
    if (value>=cell.criticalValue) return control.criticalFillColor ?: NSColor.redColor;
    if (value>=cell.warningValue) return control.warningFillColor ?: NSColor.orangeColor;
    return control.fillColor ?: NSColor.alternateSelectedControlColor;
}
static void drawRatingStar(NSRect box,NSColor *color) {
    const double pi=3.14159265358979323846;
    NSBezierPath *shape=[NSBezierPath bezierPath];
    CGFloat radius=.5*fmin(box.size.width,box.size.height);
    for (unsigned i=0;i<10;++i) {
        double a=pi*.5+i*pi*.2,scale=i%2 ? .44 : 1;
        NSPoint point=NSMakePoint(NSMidX(box)+radius*scale*cos(a),NSMidY(box)+radius*scale*sin(a));
        if (i) [shape lineToPoint:point];else [shape moveToPoint:point];
    }
    [shape closePath];[color setFill];[shape fill];
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    NSLevelIndicator *control=[view isKindOfClass:NSLevelIndicator.class] ? (NSLevelIndicator *)view : nil;
    if (NSIsEmptyRect(frame)) return;
    if (_numberOfTickMarks>0) {
        NSInteger stride=_numberOfTickMarks>=2048 ? _numberOfTickMarks/2048 : 1;
        [NSColor.secondaryLabelColor setFill];
        for (NSInteger index=0;index<_numberOfTickMarks;index+=stride)
            NSRectFillUsingOperation([self mineTickAtIndex:index frame:frame flipped:view.flipped],NSCompositeSourceOver);
        BOOL top=(_tickMarkPosition==NSTickMarkPositionAbove)!=view.flipped;
        if (!top) frame.origin.y+=6;
        frame.size.height-=6;
    }
    if (NSIsEmptyRect(frame)) return;
    double value=self.doubleValue,range=_maxValue-_minValue;
    double fraction=range>0 ? fmax(0,fmin(1,(value-_minValue)/range)) : 0;
    CGFloat width=NSWidth(frame),height=NSHeight(frame);
    NSColor *color=levelColor(self,control,value);
    if (!self.enabled) color=[color colorWithAlphaComponent:.35];
    NSInteger count=(NSInteger)fmax(1,fmin(1024,ceil(range)));
    if (_levelIndicatorStyle==NSLevelIndicatorStyleRating) {
        count=(NSInteger)fmin(count,fmax(1,width));
        CGFloat side=fmin(height,width/count);
        for (NSInteger index=0;index<count;++index) {
            BOOL on=index<ceil(fraction*count);
            NSImage *image=on ? control.ratingImage : control.ratingPlaceholderImage;
            BOOL placeholder=control.placeholderVisibility!=NSLevelIndicatorPlaceholderVisibilityWhileEditing || self.highlighted;
            if (!on && !placeholder) continue;
            NSRect tile=NSMakeRect(NSMinX(frame)+index*side,NSMidY(frame)-side/2,side,side);
            if (image) [image drawInRect:tile];
            else drawRatingStar(tile,on ? color : NSColor.gridColor);
        }
        return;
    }
    BOOL discrete=_levelIndicatorStyle==NSLevelIndicatorStyleDiscreteCapacity;
    if (_levelIndicatorStyle==NSLevelIndicatorStyleRelevancy) {
        discrete=YES;count=(NSInteger)fmax(1,fmin(100,floor(width/4)));
    }
    if (!discrete) count=1;
    CGFloat pitch=width/count;
    for (NSInteger index=0;index<count;++index) {
        NSRect box=NSMakeRect(NSMinX(frame)+index*pitch,NSMinY(frame)+height*.15,fmax(0,pitch-(discrete ? 1 : 0)),height*.7);
        [NSColor.gridColor setFill];NSRectFillUsingOperation(box,NSCompositeSourceOver);
        double filled=fmax(0,fmin(1,fraction*count-index));
        if (discrete) filled=filled>0;
        box.size.width*=filled;
        NSColor *segment=control.drawsTieredCapacityLevels && discrete ? levelColor(self,control,_minValue+range*(index+1)/count) : color;
        [segment setFill];NSRectFillUsingOperation(box,NSCompositeSourceOver);
    }
}
- (id)copyWithZone:(NSZone *)zone {
    NSLevelIndicatorCell *copy=[super copyWithZone:zone];
    copy->_levelIndicatorStyle=_levelIndicatorStyle;copy->_minValue=_minValue;copy->_maxValue=_maxValue;
    copy->_warningValue=_warningValue;copy->_criticalValue=_criticalValue;copy->_tickMarkPosition=_tickMarkPosition;
    copy->_numberOfTickMarks=_numberOfTickMarks;copy->_numberOfMajorTickMarks=_numberOfMajorTickMarks;
    return copy;
}
@end

@implementation NSLevelIndicator
+ (Class)cellClass { return NSLevelIndicatorCell.class; }
- (NSLevelIndicatorCell *)mineLevelCell { return (NSLevelIndicatorCell *)self.cell; }
#define MINE_LEVEL_COVER(type,getter,setter) \
    - (type)getter { return [self.mineLevelCell getter]; } \
    - (void)setter:(type)value { [self.mineLevelCell setter:value];self.needsDisplay=YES; }
MINE_LEVEL_COVER(NSLevelIndicatorStyle,levelIndicatorStyle,setLevelIndicatorStyle)
MINE_LEVEL_COVER(double,minValue,setMinValue)
MINE_LEVEL_COVER(double,maxValue,setMaxValue)
MINE_LEVEL_COVER(double,warningValue,setWarningValue)
MINE_LEVEL_COVER(double,criticalValue,setCriticalValue)
MINE_LEVEL_COVER(NSTickMarkPosition,tickMarkPosition,setTickMarkPosition)
MINE_LEVEL_COVER(NSInteger,numberOfTickMarks,setNumberOfTickMarks)
MINE_LEVEL_COVER(NSInteger,numberOfMajorTickMarks,setNumberOfMajorTickMarks)
MINE_LEVEL_COVER(BOOL,isEditable,setEditable)
#undef MINE_LEVEL_COVER
- (NSRect)rectOfTickMarkAtIndex:(NSInteger)index { return [self.mineLevelCell rectOfTickMarkAtIndex:index]; }
- (double)tickMarkValueAtIndex:(NSInteger)index { return [self.mineLevelCell tickMarkValueAtIndex:index]; }
- (NSSize)intrinsicContentSize { return NSMakeSize(96,16); }
- (void)mineChangeLevelForEvent:(NSEvent *)event final:(BOOL)final {
    NSRect bounds=self.bounds;
    if (!self.isEditable || !self.enabled || bounds.size.width<=0) return;
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
    double fraction=fmax(0,fmin(1,(point.x-NSMinX(bounds))/bounds.size.width));
    double value=self.minValue+fraction*(self.maxValue-self.minValue);
    if (self.levelIndicatorStyle==NSLevelIndicatorStyleRating) value=ceil(value);
    self.doubleValue=value;
    if (final || self.continuous) [self sendAction:self.action to:self.target];
}
- (void)mouseDown:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return; [self mineChangeLevelForEvent:event final:NO]; }
- (void)mouseDragged:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return; [self mineChangeLevelForEvent:event final:NO]; }
- (void)mouseUp:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return; [self mineChangeLevelForEvent:event final:YES]; }
- (void)dealloc {
    [_fillColor release];[_warningFillColor release];[_criticalFillColor release];
    [_ratingImage release];[_ratingPlaceholderImage release];[super dealloc];
}
@end
