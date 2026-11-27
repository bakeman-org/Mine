/* SPDX-License-Identifier: MIT -- public AppKit keyboard arithmetic oracle.
 * Creates one hidden window only; no orderFront, activation, real input or API swizzling. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
static int checks;
#define CHECK(v) do{checks++;if(!(v)){fprintf(stderr,"slider-keys:%d %s\n",__LINE__,#v);exit(1);}}while(0)
struct Case {const char *name;double min,max,start,width,height,alt;int ticks,tickOnly,continuous,enabled,setAlt;};
struct Key {const char *name;unsigned code;unichar character;};
@interface KeyCounter:NSObject { @public int calls; }
- (void)changed:(id)sender;
@end
@implementation KeyCounter
- (void)changed:(id)sender{calls++;}
@end
int main(void){@autoreleasepool{
 [NSApplication sharedApplication];NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,500,300) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:YES];w.releasedWhenClosed=NO;KeyCounter *counter=[KeyCounter new];
 const struct Case cases[]={
 {"unit",0,1,.5,200,20,0,0,0,1,1,0},
 {"hundred",0,100,50,200,20,0,0,0,1,1,0},
 {"narrow",0,100,50,100,20,0,0,0,1,1,0},
 {"wide",0,100,50,400,20,0,0,0,1,1,0},
 {"vertical",0,100,50,20,200,0,0,0,1,1,0},
 {"rate",-34,34,0,200,20,0,17,0,1,1,1},
 {"ticks",0,100,50,200,20,0,11,1,1,1,0},
 {"alt7",0,100,50,200,20,7,0,0,1,1,1},
 {"disabled",0,100,50,200,20,0,0,0,1,0,0},
 {"noncontinuous",0,100,50,200,20,0,0,0,0,1,0}};
 const struct Key keys[]={{"right",124,0xf703},{"left",123,0xf702},{"up",126,0xf700},{"down",125,0xf701},{"home",115,0xf729},{"end",119,0xf72b},{"pageup",116,0xf72c},{"pagedown",121,0xf72d}};
 const double expected[10][8]={
 {.55,.45,.55,.45,.5,.5,1,0},
 {55,45,55,45,50,50,100,0},{55,45,55,45,50,50,100,0},{55,45,55,45,50,50,100,0},{55,45,55,45,50,50,100,0},
 {3.4,-3.4,3.4,-3.4,0,0,34,-34},{60,40,60,40,50,50,100,0},{57,43,57,43,50,50,100,0},
 {50,50,50,50,50,50,50,50},{55,45,55,45,50,50,100,0}};
 const NSUInteger modifiers[]={0,NSEventModifierFlagOption,NSEventModifierFlagShift,NSEventModifierFlagControl};
 for(unsigned c=0;c<sizeof(cases)/sizeof(*cases);c++){@autoreleasepool{const struct Case *v=&cases[c];NSSlider *slider=[[NSSlider alloc] initWithFrame:NSMakeRect(10,10,v->width,v->height)];slider.minValue=v->min;slider.maxValue=v->max;slider.numberOfTickMarks=v->ticks;slider.allowsTickMarkValuesOnly=v->tickOnly;slider.continuous=v->continuous;slider.enabled=v->enabled;if(v->setAlt)slider.altIncrementValue=v->alt;slider.target=counter;slider.action=@selector(changed:);[w.contentView addSubview:slider];BOOL first=[w makeFirstResponder:slider];
  for(unsigned m=0;m<4;m++)for(unsigned k=0;k<8;k++){@autoreleasepool{slider.doubleValue=v->start;counter->calls=0;double before=slider.doubleValue;NSString *chars=[NSString stringWithCharacters:&keys[k].character length:1];NSEvent *event=[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:modifiers[m] timestamp:0 windowNumber:w.windowNumber context:nil characters:chars charactersIgnoringModifiers:chars isARepeat:NO keyCode:keys[k].code];[slider keyDown:event];CHECK(fabs(slider.doubleValue-expected[c][k])<1e-12);CHECK(counter->calls==(c==8||k==4||k==5?0:1));CHECK(slider.altIncrementValue==(c==7?7:0));CHECK(slider.vertical==(c==4));(void)first;(void)before;}}
  [w makeFirstResponder:nil];[slider removeFromSuperview];[slider release];}}
 [w close];[w release];[counter release];printf("slider-keys:%d checks native-backed keyboard values actions modifiers orientation and alt increment\n",checks);
 }return 0;}
