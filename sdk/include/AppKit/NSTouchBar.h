/* SPDX-License-Identifier: MIT -- Touch Bar item model; physical presentation is optional. */
#pragma once
#import <AppKit/NSViewController.h>
@class NSImage,NSTouchBar,NSTouchBarItem,NSSlider,NSSliderAccessory;
typedef NSString *NSTouchBarItemIdentifier;
typedef NSString *NSTouchBarCustomizationIdentifier;
typedef float NSTouchBarItemPriority;
FOUNDATION_EXPORT NSTouchBarItemIdentifier const NSTouchBarItemIdentifierFlexibleSpace;
FOUNDATION_EXPORT NSTouchBarItemIdentifier const NSTouchBarItemIdentifierFixedSpaceSmall, NSTouchBarItemIdentifierFixedSpaceLarge;
@protocol NSTouchBarDelegate <NSObject>
@optional
- (NSTouchBarItem *)touchBar:(NSTouchBar *)bar makeItemForIdentifier:(NSTouchBarItemIdentifier)identifier;
@end
@interface NSTouchBarItem : NSObject <NSCoding>
- (instancetype)initWithIdentifier:(NSTouchBarItemIdentifier)identifier;
@property(readonly,copy) NSTouchBarItemIdentifier identifier;
@property(nonatomic,copy) NSString *customizationLabel;
@property(nonatomic) NSTouchBarItemPriority visibilityPriority;
@property(readonly,retain) NSView *view;
@property(readonly,retain) NSViewController *viewController;
@property(readonly,getter=isVisible) BOOL visible;
@end
@interface NSCustomTouchBarItem : NSTouchBarItem
@property(nonatomic,retain) NSView *view;
@property(nonatomic,retain) NSViewController *viewController;
@end
typedef NSUInteger NSUserInterfaceCompressionOptions;
@interface NSGroupTouchBarItem : NSTouchBarItem
+ (instancetype)groupItemWithIdentifier:(NSTouchBarItemIdentifier)identifier items:(NSArray<NSTouchBarItem *> *)items;
+ (instancetype)groupItemWithIdentifier:(NSTouchBarItemIdentifier)identifier items:(NSArray<NSTouchBarItem *> *)items
             allowedCompressionOptions:(NSUserInterfaceCompressionOptions)options;
+ (instancetype)alertStyleGroupItemWithIdentifier:(NSTouchBarItemIdentifier)identifier;
@property(nonatomic, retain) NSTouchBar *groupTouchBar;
@property(nonatomic) NSUserInterfaceLayoutDirection groupUserInterfaceLayoutDirection;
@property(nonatomic) BOOL prefersEqualWidths;
@property(nonatomic) CGFloat preferredItemWidth;
@property(nonatomic, copy) NSArray<NSNumber *> *prioritizedCompressionOptions;
@property(readonly) NSUserInterfaceCompressionOptions effectiveCompressionOptions;
@end

typedef CGFloat NSSliderAccessoryWidth;
FOUNDATION_EXPORT const NSSliderAccessoryWidth NSSliderAccessoryWidthDefault, NSSliderAccessoryWidthWide;
@interface NSSliderAccessoryBehavior : NSObject <NSCoding, NSCopying>
+ (NSSliderAccessoryBehavior *)automaticBehavior;
+ (NSSliderAccessoryBehavior *)valueResetBehavior;
+ (NSSliderAccessoryBehavior *)valueStepBehavior;
+ (NSSliderAccessoryBehavior *)behaviorWithHandler:(void (^)(NSSliderAccessory *accessory))handler;
+ (NSSliderAccessoryBehavior *)behaviorWithTarget:(id)target action:(SEL)action;
- (void)handleAction:(NSSliderAccessory *)sender;
@end
@interface NSSliderAccessory : NSObject <NSCoding>
+ (instancetype)accessoryWithImage:(NSImage *)image;
@property(nonatomic, retain) NSSliderAccessoryBehavior *behavior;
@property(nonatomic, getter=isEnabled) BOOL enabled;
@end
@interface NSSliderTouchBarItem : NSTouchBarItem
@property(nonatomic, retain) NSSlider *slider;
@property(nonatomic, copy) NSString *label;
@property(nonatomic, retain) NSSliderAccessory *minimumValueAccessory, *maximumValueAccessory;
@property(nonatomic) NSSliderAccessoryWidth valueAccessoryWidth;
@property(nonatomic) CGFloat minimumSliderWidth, maximumSliderWidth;
@property(nonatomic) double doubleValue;
@property(nonatomic, assign) id target;
@property(nonatomic) SEL action;
@end
@interface NSPopoverTouchBarItem : NSTouchBarItem
@property(nonatomic,retain) NSTouchBar *popoverTouchBar,*pressAndHoldTouchBar;
@property(nonatomic,copy) NSString *collapsedRepresentationLabel;
@property(nonatomic,retain) NSImage *collapsedRepresentationImage;
@property(nonatomic,retain) NSView *collapsedRepresentationView;
@property(nonatomic) BOOL showsCloseButton;
- (void)showPopover:(id)sender;
- (void)dismissPopover:(id)sender;
@end
@interface NSTouchBar : NSObject <NSCoding>
@property(nonatomic,weak) id<NSTouchBarDelegate> delegate;
@property(nonatomic,copy) NSSet<NSTouchBarItem *> *templateItems;
@property(nonatomic,copy) NSArray<NSTouchBarItemIdentifier> *defaultItemIdentifiers;
@property(nonatomic,copy) NSArray<NSTouchBarItemIdentifier> *customizationAllowedItemIdentifiers,*customizationRequiredItemIdentifiers;
@property(nonatomic,copy) NSTouchBarItemIdentifier principalItemIdentifier,escapeKeyReplacementItemIdentifier;
@property(nonatomic,copy) NSTouchBarCustomizationIdentifier customizationIdentifier;
@property(readonly,copy) NSArray<NSTouchBarItemIdentifier> *itemIdentifiers;
@property(readonly,getter=isVisible) BOOL visible;
- (NSTouchBarItem *)itemForIdentifier:(NSTouchBarItemIdentifier)identifier;
@end
@interface NSResponder (NSTouchBarProvider)
@property(nonatomic,retain) NSTouchBar *touchBar;
- (NSTouchBar *)makeTouchBar;
@end

@class NSCandidateListTouchBarItem;
@protocol NSCandidateListTouchBarItemDelegate <NSObject>
@optional
- (BOOL)candidateListTouchBarItem:(NSCandidateListTouchBarItem *)item shouldSelectCandidateAtIndex:(NSInteger)index;
- (void)candidateListTouchBarItem:(NSCandidateListTouchBarItem *)item beginSelectingCandidateAtIndex:(NSInteger)index;
- (void)candidateListTouchBarItem:(NSCandidateListTouchBarItem *)item endSelectingCandidateAtIndex:(NSInteger)index;
@end
@interface NSCandidateListTouchBarItem<CandidateType> : NSTouchBarItem
@property(copy) NSAttributedString *(^attributedStringForCandidate)(CandidateType,NSInteger);
@property(weak) id<NSCandidateListTouchBarItemDelegate> delegate;
@property(weak) NSView *client;
@property BOOL allowsCollapsing, allowsTextInputContextCandidates;
@property(getter=isCollapsed) BOOL collapsed;
@property(readonly,copy) NSArray<CandidateType> *candidates;
- (void)setCandidates:(NSArray<CandidateType> *)candidates forSelectedRange:(NSRange)range inString:(NSString *)originalString;
@end
