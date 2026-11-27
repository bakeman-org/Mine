/* SPDX-License-Identifier: MIT -- independent archive-field/control regression. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"slider-archive:%d:%s\n",__LINE__,#x);abort();}}while(0)
@interface SliderFields:NSCoder
@property(retain)NSDictionary*values;
@end
@implementation SliderFields
-(BOOL)allowsKeyedCoding{return YES;}
-(BOOL)containsValueForKey:(NSString*)k{return self.values[k]!=nil;}
-(id)decodeObjectForKey:(NSString*)k{return self.values[k];}
-(BOOL)decodeBoolForKey:(NSString*)k{return [self.values[k]boolValue];}
-(int)decodeIntForKey:(NSString*)k{return [self.values[k]intValue];}
-(int32_t)decodeInt32ForKey:(NSString*)k{return [self.values[k]intValue];}
-(int64_t)decodeInt64ForKey:(NSString*)k{return [self.values[k]longLongValue];}
-(NSInteger)decodeIntegerForKey:(NSString*)k{return [self.values[k]integerValue];}
-(float)decodeFloatForKey:(NSString*)k{return [self.values[k]floatValue];}
-(double)decodeDoubleForKey:(NSString*)k{return [self.values[k]doubleValue];}
-(void)dealloc{[_values release];[super dealloc];}
@end
int main(){@autoreleasepool{
 [NSApplication sharedApplication];SliderFields*c=[SliderFields new];
 // Fields observed in independent archived sliders; these values are owned.
 c.values=@{@"NSCellFlags":@0x20040100U,@"NSCellFlags2":@(1U<<17),@"NSTag":@-3,
  @"NSVertical":@YES,@"NSMinValue":@-20.0,@"NSMaxValue":@20.0,@"NSValue":@10.0,
  @"NSNumberOfTickMarks":@9,@"NSTickMarkPosition":@1,@"NSAllowsTickMarkValuesOnly":@YES};
 NSSliderCell*cell=[[NSSliderCell alloc]initWithCoder:c];
 NSSlider*s=[[NSSlider alloc]initWithFrame:NSMakeRect(10,10,46,134)];s.cell=cell;
 CHECK(s.isVertical&&cell.isVertical&&!s.enabled&&cell.controlSize==NSControlSizeSmall&&cell.tag==-3);
 CHECK(s.minValue==-20&&s.maxValue==20&&s.doubleValue==10&&s.numberOfTickMarks==9);
 CHECK(s.tickMarkPosition==1&&s.allowsTickMarkValuesOnly);
 CHECK(s.continuous&&cell.continuous);
 NSSliderCell*copy=[cell copy];CHECK(copy.isVertical&&!copy.enabled&&copy.controlSize==cell.controlSize&&copy.tag==-3);
 CHECK(copy.continuous);
 CHECK(copy.tickMarkPosition==1&&copy.allowsTickMarkValuesOnly&&copy.doubleValue==10);
 s.translatesAutoresizingMaskIntoConstraints=NO;
 CHECK(s.intrinsicContentSize.height==NSViewNoIntrinsicMetric);
 CHECK(NSHeight(s.frame)==134);[s release];[copy release];[cell release];[c release];
 puts("slider-archive:vertical ticks snapping continuous actions and superclass enabled-size-tag survive decode and copy");return 0;
}}
