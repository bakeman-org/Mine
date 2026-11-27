/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
@class NSImage;
typedef NSInteger NSVisualEffectMaterial,NSVisualEffectBlendingMode,NSVisualEffectState;
enum { NSVisualEffectMaterialAppearanceBased=0,NSVisualEffectMaterialLight=1,NSVisualEffectMaterialDark=2 };
enum { NSVisualEffectBlendingModeBehindWindow=0,NSVisualEffectBlendingModeWithinWindow=1 };
enum { NSVisualEffectStateFollowsWindowActiveState=0,NSVisualEffectStateActive=1,NSVisualEffectStateInactive=2 };
@interface NSVisualEffectView : NSView
@property(nonatomic) NSVisualEffectMaterial material;
@property(nonatomic) NSVisualEffectBlendingMode blendingMode;
@property(nonatomic) NSVisualEffectState state;
@property(nonatomic,retain) NSImage *maskImage;
@end
