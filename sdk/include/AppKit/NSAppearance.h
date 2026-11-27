/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
typedef NSString *NSAppearanceName;
FOUNDATION_EXPORT NSAppearanceName const NSAppearanceNameAqua,NSAppearanceNameDarkAqua,
    NSAppearanceNameVibrantLight,NSAppearanceNameVibrantDark,
    NSAppearanceNameAccessibilityHighContrastAqua,NSAppearanceNameAccessibilityHighContrastDarkAqua,
    NSAppearanceNameAccessibilityHighContrastVibrantLight,NSAppearanceNameAccessibilityHighContrastVibrantDark;
@interface NSAppearance : NSObject
+ (instancetype)appearanceNamed:(NSAppearanceName)name;
- (instancetype)initWithAppearanceNamed:(NSAppearanceName)name bundle:(NSBundle *)bundle;
@property(class, retain) NSAppearance *currentAppearance;
@property(class, readonly, retain) NSAppearance *currentDrawingAppearance;
- (void)performAsCurrentDrawingAppearance:(void (^)(void))actions;
@property(readonly,copy) NSAppearanceName name;
@property(readonly) BOOL allowsVibrancy;
- (NSAppearanceName)bestMatchFromAppearancesWithNames:(NSArray<NSAppearanceName> *)names;
@end
@protocol NSAppearanceCustomization <NSObject>
@property(nonatomic,retain) NSAppearance *appearance;
@property(readonly,retain) NSAppearance *effectiveAppearance;
@end
