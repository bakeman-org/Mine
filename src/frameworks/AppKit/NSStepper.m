/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#include <math.h>
@implementation NSStepperCell
- (instancetype)init {
    if((self=[super init])){
        _maxValue=59; _increment=1; _valueWraps=YES; _autorepeat=YES;
        self.doubleValue=0;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder{
    if((self=[super initWithCoder:coder])){
        if([coder containsValueForKey:@"NSMinValue"])self.minValue=[coder decodeDoubleForKey:@"NSMinValue"];
        if([coder containsValueForKey:@"NSMaxValue"])self.maxValue=[coder decodeDoubleForKey:@"NSMaxValue"];
        if([coder containsValueForKey:@"NSIncrement"])self.increment=[coder decodeDoubleForKey:@"NSIncrement"];
        if([coder containsValueForKey:@"NSAutorepeat"])self.autorepeat=[coder decodeBoolForKey:@"NSAutorepeat"];
        if([coder containsValueForKey:@"NSValueWraps"])self.valueWraps=[coder decodeBoolForKey:@"NSValueWraps"];
        if([coder containsValueForKey:@"NSValue"])self.doubleValue=[coder decodeDoubleForKey:@"NSValue"];
    }
    return self;
}
- (void)setMinValue:(double)v {
    _minValue=v;if(_maxValue<v)_maxValue=v;self.doubleValue=self.doubleValue;
}
- (void)setMaxValue:(double)v {
    _maxValue=v;if(_minValue>v)_minValue=v;self.doubleValue=self.doubleValue;
}
- (void)setObjectValue:(id)object {
    double v=[object doubleValue]; [super setObjectValue:@(v<_minValue?_minValue:v>_maxValue?_maxValue:v)];
}
- (NSSize)cellSize {return NSMakeSize(19,27);}
- (void)drawWithFrame:(NSRect)f inView:(NSView *)view{
    [NSColor.windowBackgroundColor setFill];NSRectFill(f);
    [NSColor.grayColor setFill];NSFrameRect(f);
    NSRectFill(NSMakeRect(f.origin.x,NSMidY(f),f.size.width,1));
    [(self.enabled?NSColor.blackColor:NSColor.grayColor) setFill];
    for(int dir=-1;dir<=1;dir+=2){
        CGFloat ySign=view.flipped ? -dir : dir;
        CGFloat x=NSMidX(f), y=NSMidY(f)+ySign*f.size.height*.25;
        NSBezierPath *p=[NSBezierPath bezierPath];
        [p moveToPoint:NSMakePoint(x-3,y-ySign*1.5)];
        [p lineToPoint:NSMakePoint(x,y+ySign*2)];[p lineToPoint:NSMakePoint(x+3,y-ySign*1.5)];
        [p closePath];[p fill];
    }
}
- (id)copyWithZone:(NSZone *)zone{
    NSStepperCell *c=[super copyWithZone:zone];
    c.minValue=_minValue;c.maxValue=_maxValue;c.increment=_increment;
    c.valueWraps=_valueWraps;c.autorepeat=_autorepeat;c.doubleValue=self.doubleValue;return c;
}
@end
@implementation NSStepper {
    NSTimer *_repeat;
    NSInteger _direction;
    BOOL _mouseTracking, _trackingChanged;
}
+ (void)initialize{if(self==NSStepper.class)[self setCellClass:NSStepperCell.class];}
- (NSStepperCell *)mineCell{return (NSStepperCell *)self.cell;}
- (double)minValue{return self.mineCell.minValue;}
- (void)setMinValue:(double)v{self.mineCell.minValue=v;}
- (double)maxValue{return self.mineCell.maxValue;}
- (void)setMaxValue:(double)v{self.mineCell.maxValue=v;}
- (double)increment{return self.mineCell.increment;}
- (void)setIncrement:(double)v{self.mineCell.increment=v;}
- (BOOL)valueWraps{return self.mineCell.valueWraps;}
- (void)setValueWraps:(BOOL)v{self.mineCell.valueWraps=v;}
- (BOOL)autorepeat{return self.mineCell.autorepeat;}
- (void)setAutorepeat:(BOOL)v{self.mineCell.autorepeat=v;}
- (BOOL)mineStepValue:(NSInteger)direction{
    if(!self.enabled || !direction)return NO;
    double old=self.doubleValue, v=old+direction*self.increment;
    if(self.valueWraps && v>self.maxValue)v=self.minValue;
    else if(self.valueWraps && v<self.minValue)v=self.maxValue;
    self.doubleValue=v;
    return self.doubleValue!=old;
}
- (void)mineStep:(NSInteger)direction{
    if([self mineStepValue:direction])[self sendAction:self.action to:self.target];
}
- (void)mineStop{
    [_repeat invalidate];[_repeat release];_repeat=nil;_direction=0;
    _mouseTracking=_trackingChanged=NO;
}
- (NSInteger)mineDirection:(NSEvent *)event{
    NSPoint p=[self convertPoint:event.locationInWindow fromView:nil];
    if(!NSPointInRect(p,self.bounds))return 0;
    return ((p.y>=NSMidY(self.bounds))!=self.flipped)?1:-1;
}
- (void)mouseDown:(NSEvent *)event{
    if([self mineHandleIgnoredMultiClick:event])return;
    [self mineStop]; if(!self.enabled)return;
    _direction=[self mineDirection:event];_mouseTracking=_direction!=0;
    _trackingChanged=[self mineStepValue:_direction];
    if(_trackingChanged && (![self.cell mineHasExplicitActionMask] ||
                            [self.cell mineSendsActionOnType:NSEventTypeLeftMouseDown]))
        [self sendAction:self.action to:self.target];
    if(_direction && self.autorepeat && self.window){
        __weak NSStepper *control=self;
        _repeat=[[NSTimer alloc] initWithFireDate:[NSDate dateWithTimeIntervalSinceNow:.45]
                interval:.08 repeats:YES block:^(NSTimer *t){
            NSStepper *stepper=control;
            if(stepper && stepper.autorepeat && [stepper mineStepValue:stepper->_direction]) {
                stepper->_trackingChanged=YES;
                if(![stepper.cell mineHasExplicitActionMask] ||
                   [stepper.cell mineSendsActionOnType:NSEventTypePeriodic])
                    [stepper sendAction:stepper.action to:stepper.target];
            }
        }];
        [NSRunLoop.mainRunLoop addTimer:_repeat forMode:NSRunLoopCommonModes];
    }
}
- (void)mouseDragged:(NSEvent *)e{
    if([self mineHandleIgnoredMultiClick:e])return;
    _direction=[self mineDirection:e];
    if(_mouseTracking && _direction && [self.cell mineHasExplicitActionMask] &&
       [self.cell mineSendsActionOnType:NSEventTypeLeftMouseDragged])
        [self sendAction:self.action to:self.target];
}
- (void)mouseUp:(NSEvent *)e{
    if([self mineHandleIgnoredMultiClick:e])return;
    BOOL send=_mouseTracking && _trackingChanged && [self.cell mineHasExplicitActionMask] &&
        [self.cell mineSendsActionOnType:NSEventTypeLeftMouseUp];
    [self mineStop];
    if(send)[self sendAction:self.action to:self.target];
}
- (void)viewWillMoveToWindow:(NSWindow *)w{if(!w)[self mineStop];[super viewWillMoveToWindow:w];}
- (void)keyDown:(NSEvent *)e{if(e.keyCode==126 || e.keyCode==125)[self mineStep:e.keyCode==126?1:-1];else [super keyDown:e];}
- (void)performClick:(id)sender{[self mineStep:1];}
- (void)dealloc{[self mineStop];[super dealloc];}
@end
