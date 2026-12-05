/* SPDX-License-Identifier: MIT */
#import <GameController/GameController.h>
#import <Foundation/Foundation.h>
#include <mine/gamepad.h>
#include <stdlib.h>
#include <math.h>
NSString *const GCControllerDidConnectNotification=@"GCControllerDidConnectNotification";
NSString *const GCControllerDidDisconnectNotification=@"GCControllerDidDisconnectNotification";
const double GCHapticDurationInfinite=INFINITY;
NSString *const GCHapticsLocalityHandles=@"Handles";
NSString *const GCHapticsLocalityDefault=@"Default";
NSString *const GCHapticsLocalityAll=@"All";
NSString *const GCHapticsLocalityLeftHandle=@"LeftHandle";
NSString *const GCHapticsLocalityRightHandle=@"RightHandle";
NSString *const GCHapticsLocalityLeftTrigger=@"LeftTrigger";
NSString *const GCHapticsLocalityRightTrigger=@"RightTrigger";
NSString *const GCHapticsLocalityTriggers=@"Triggers";
/* Standardized input names for GCControllerButtonInput/GCControllerDirectionPad. */
NSString *const GCInputButtonA=@"Button A";
NSString *const GCInputButtonB=@"Button B";
NSString *const GCInputButtonX=@"Button X";
NSString *const GCInputButtonY=@"Button Y";
NSString *const GCInputButtonMenu=@"Button Menu";
NSString *const GCInputButtonOptions=@"Button Options";
NSString *const GCInputDirectionPad=@"Direction Pad";
NSString *const GCInputLeftShoulder=@"Left Shoulder";
NSString *const GCInputRightShoulder=@"Right Shoulder";
NSString *const GCInputLeftTrigger=@"Left Trigger";
NSString *const GCInputRightTrigger=@"Right Trigger";
NSString *const GCInputLeftThumbstick=@"Left Thumbstick";
NSString *const GCInputRightThumbstick=@"Right Thumbstick";
NSString *const GCInputLeftThumbstickButton=@"Left Thumbstick Button";
NSString *const GCInputRightThumbstickButton=@"Right Thumbstick Button";
NSString *const GCInputDualShockTouchpadButton=@"DualShock Touchpad Button";
NSString *const GCInputDualShockTouchpadOne=@"DualShock Touchpad One";
NSString *const GCInputDualShockTouchpadTwo=@"DualShock Touchpad Two";
NSString *const GCInputXboxPaddleOne=@"Xbox Paddle One";
NSString *const GCInputXboxPaddleTwo=@"Xbox Paddle Two";
NSString *const GCInputXboxPaddleThree=@"Xbox Paddle Three";
NSString *const GCInputXboxPaddleFour=@"Xbox Paddle Four";
@interface GCColor:NSObject
@property(nonatomic) float red,green,blue,alpha;
+ (instancetype)colorWithRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha;
@end
@implementation GCColor
+ (instancetype)colorWithRed:(float)red green:(float)green blue:(float)blue alpha:(float)alpha {
    GCColor *color=[GCColor new];
    color.red=red;color.green=green;color.blue=blue;color.alpha=alpha;
    return color;
}
@end
/* macOS GameController re-exports these CoreHaptics identifiers. */
NSString *const CHHapticEventTypeHapticContinuous=@"HapticContinuous";
NSString *const CHHapticEventParameterIDHapticIntensity=@"HapticIntensity";
NSString *const CHHapticDynamicParameterIDHapticIntensityControl=@"HapticIntensityControl";
@interface MinePadSource:NSObject {@public mine_gamepad_info device;}
- (float)value:(int)element;
@end
@implementation MinePadSource
- (float)value:(int)e {
    mine_gamepad_state s={0};if(mine_gamepad_state_read(&device,&s))return 0;
    if(e<17)return !!(s.buttons&(1u<<e));
    if(e<23)return s.axis[e-17];
    if(e==23)return !!(s.buttons&(1u<<14))-!!(s.buttons&(1u<<13));
    if(e==24)return !!(s.buttons&(1u<<11))-!!(s.buttons&(1u<<12));
    if(e>=25 && e<33){int direction=(e-25)%4;float value=s.axis[(e>=29?2:0)+(direction<2?1:0)];return fmaxf(0,(direction==1||direction==2)?-value:value);}
    return 0;
}
@end
@interface MinePadButton:GCControllerButtonInput
- (instancetype)initWithSource:(MinePadSource *)source element:(int)element;
@end
@implementation MinePadButton { MinePadSource *_source;int _element; }
- (instancetype)initWithSource:(MinePadSource *)source element:(int)element{if((self=[super init])){_source=[source retain];_element=element;}return self;}
- (float)value {return [_source value:_element];}
- (BOOL)isPressed {return self.value>0.5f;}
- (void)dealloc {[_source release];[super dealloc];}
@end
@interface GCControllerAxisInput ()
- (instancetype)initWithSource:(MinePadSource *)source element:(int)element;
@end
@implementation GCControllerAxisInput { MinePadSource *_source;int _element; }
- (instancetype)initWithSource:(MinePadSource *)source element:(int)element{if((self=[super init])){_source=[source retain];_element=element;}return self;}
- (float)value {return [_source value:_element];}
- (void)dealloc {[_source release];[super dealloc];}
@end
@interface GCControllerDirectionPad ()
- (instancetype)initWithSource:(MinePadSource *)s x:(int)x directions:(int)first;
@end
@implementation GCControllerDirectionPad
- (instancetype)initWithSource:(MinePadSource *)s x:(int)x directions:(int)first {
    if((self=[super init])){
        _xAxis=[[GCControllerAxisInput alloc]initWithSource:s element:x];_yAxis=[[GCControllerAxisInput alloc]initWithSource:s element:x+1];
        _up=[[MinePadButton alloc]initWithSource:s element:first];_down=[[MinePadButton alloc]initWithSource:s element:first+1];
        _left=[[MinePadButton alloc]initWithSource:s element:first+2];_right=[[MinePadButton alloc]initWithSource:s element:first+3];
    }return self;
}
- (void)dealloc {[_xAxis release];[_yAxis release];[_up release];[_down release];[_left release];[_right release];[super dealloc];}
@end
@interface GCExtendedGamepad ()
- (instancetype)initWithSource:(MinePadSource *)source;
@end
@implementation GCExtendedGamepad
- (instancetype)initWithSource:(MinePadSource *)s {
    if((self=[super init])){
#define BUTTON(property,slot) _##property=[[MinePadButton alloc] initWithSource:s element:slot];
        BUTTON(buttonA,0) BUTTON(buttonB,1) BUTTON(buttonX,2) BUTTON(buttonY,3)
        BUTTON(leftShoulder,4) BUTTON(rightShoulder,5) BUTTON(buttonOptions,6) BUTTON(buttonMenu,7) BUTTON(buttonHome,8)
        BUTTON(leftThumbstickButton,9) BUTTON(rightThumbstickButton,10) BUTTON(leftTrigger,21) BUTTON(rightTrigger,22)
#undef BUTTON
        _dpad=[[GCControllerDirectionPad alloc] initWithSource:s x:23 directions:11];
        _leftThumbstick=[[GCControllerDirectionPad alloc] initWithSource:s x:17 directions:25];
        _rightThumbstick=[[GCControllerDirectionPad alloc] initWithSource:s x:19 directions:29];
    }return self;
}
- (void)dealloc {
    [_buttonA release];[_buttonB release];[_buttonX release];[_buttonY release];[_leftShoulder release];[_rightShoulder release];
    [_buttonOptions release];[_buttonHome release];[_buttonMenu release];[_leftTrigger release];[_rightTrigger release];
    [_leftThumbstickButton release];[_rightThumbstickButton release];[_dpad release];[_leftThumbstick release];[_rightThumbstick release];[super dealloc];
}
@end
@implementation GCController
+ (NSArray *)controllers {
    static NSMutableDictionary *connected;
    NSMutableArray *inserted=[NSMutableArray array],*removed=[NSMutableArray array],*current=[NSMutableArray array];
    @synchronized(GCController.class) {
        if(!connected)connected=[NSMutableDictionary new];
        int count=mine_gamepads(NULL,0);if(count<0 || count>4096)return @[];
        mine_gamepad_info *devices=count?calloc(count,sizeof(*devices)):NULL;
        if(count && !devices)return @[];
        @try{
            int actual=count?mine_gamepads(devices,count):0;
            if(actual<0)return @[];
            NSMutableSet *present=[NSMutableSet set];
            for(int i=0;i<count&&i<actual;i++){
                mine_gamepad_info *info=&devices[i];
                NSString *key=[NSString stringWithFormat:@"%llu:%llu",info->device,info->inode];
                GCController *controller=connected[key];
                if(!controller){
                    controller=[[GCController new] autorelease];controller->_playerIndex=-1;
                    controller->_vendorName=[[NSString stringWithUTF8String:info->name] copy];
                    MinePadSource *source=[MinePadSource new];source->device=*info;
                    controller->_extendedGamepad=[[GCExtendedGamepad alloc]initWithSource:source];[source release];
                    connected[key]=controller;[inserted addObject:controller];
                }
                [present addObject:key];[current addObject:controller];
            }
            for(NSString *key in connected.allKeys)if(![present containsObject:key]){
                [removed addObject:connected[key]];[connected removeObjectForKey:key];
            }
        } @finally {free(devices);}
    }
    for(id value in removed)[NSNotificationCenter.defaultCenter postNotificationName:GCControllerDidDisconnectNotification object:value];
    for(id value in inserted)[NSNotificationCenter.defaultCenter postNotificationName:GCControllerDidConnectNotification object:value];
    return [[current copy] autorelease];
}
+ (GCController *)current {return self.controllers.firstObject;}
- (BOOL)isAttachedToDevice { return NO; }
- (NSString *)productCategory {return @"Extended Gamepad";}
- (GCExtendedGamepad *)gamepad {return _extendedGamepad;}
- (GCExtendedGamepad *)physicalInputProfile {return _extendedGamepad;}
- (void)dealloc {[_extendedGamepad release];[_vendorName release];[super dealloc];}
@end
