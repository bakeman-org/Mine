/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSView.h>
#import <AudioUnit/AudioUnit.h>

typedef UInt32 AUGenericViewDisplayFlags;
enum {
    AUViewTitleDisplayFlag = 1u << 0,
    AUViewPropertiesDisplayFlag = 1u << 1,
    AUViewParametersDisplayFlag = 1u << 2
};

@interface AUGenericView : NSView
- (instancetype)initWithAudioUnit:(AudioUnit)unit;
- (instancetype)initWithAudioUnit:(AudioUnit)unit displayFlags:(AUGenericViewDisplayFlags)flags;
@property(readonly) AudioUnit audioUnit;
@property BOOL showsExpertParameters;
@end
