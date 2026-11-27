/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
@class NSFont, NSMenu, NSImage;
typedef NSInteger NSSegmentSwitchTracking, NSSegmentStyle;
enum {
    NSSegmentSwitchTrackingSelectOne = 0,
    NSSegmentSwitchTrackingSelectAny = 1,
    NSSegmentSwitchTrackingMomentary = 2,
    NSSegmentSwitchTrackingMomentaryAccelerator = 3
};
enum {
    NSSegmentStyleAutomatic = 0,
    NSSegmentStyleRounded = 1,
    NSSegmentStyleTexturedRounded = 2,
    NSSegmentStyleRoundRect = 3,
    NSSegmentStyleTexturedSquare = 4,
    NSSegmentStyleCapsule = 5,
    NSSegmentStyleSmallSquare = 6,
    NSSegmentStyleSeparated = 8
};
#define MINE_SEGMENT_ACCESSORS                                                                     \
    @property(nonatomic) NSInteger segmentCount, selectedSegment;                                  \
    @property(nonatomic) NSSegmentSwitchTracking trackingMode;                                     \
    @property NSSegmentStyle segmentStyle;                                                         \
    @property(nonatomic,retain) NSFont *font;                                                       \
    -(void)setLabel : (NSString *)label forSegment : (NSInteger)segment;                           \
    -(NSString *)labelForSegment : (NSInteger)segment;                                             \
    -(void)setImage:(NSImage *)image forSegment:(NSInteger)segment;                                 \
    -(NSImage *)imageForSegment:(NSInteger)segment;                                                 \
    -(void)setImageScaling:(NSImageScaling)scaling forSegment:(NSInteger)segment;                    \
    -(NSImageScaling)imageScalingForSegment:(NSInteger)segment;                                     \
    -(void)setMenu:(NSMenu *)menu forSegment:(NSInteger)segment;                                    \
    -(NSMenu *)menuForSegment:(NSInteger)segment;                                                   \
    -(void)setShowsMenuIndicator:(BOOL)shows forSegment:(NSInteger)segment;                          \
    -(BOOL)showsMenuIndicatorForSegment:(NSInteger)segment;                                         \
    -(void)setToolTip:(NSString *)toolTip forSegment:(NSInteger)segment;                            \
    -(NSString *)toolTipForSegment:(NSInteger)segment;                                              \
    -(void)setTag : (NSInteger)tag forSegment : (NSInteger)segment;                                \
    -(NSInteger)tagForSegment : (NSInteger)segment;                                                \
    -(void)setWidth : (CGFloat)width forSegment : (NSInteger)segment;                              \
    -(CGFloat)widthForSegment : (NSInteger)segment;                                                \
    -(void)setEnabled : (BOOL)enabled forSegment : (NSInteger)segment;                             \
    -(BOOL)isEnabledForSegment : (NSInteger)segment;                                               \
    -(void)setSelected : (BOOL)selected forSegment : (NSInteger)segment;                           \
    -(BOOL)isSelectedForSegment : (NSInteger)segment;                                              \
    -(BOOL)selectSegmentWithTag : (NSInteger)tag;
@interface NSSegmentedCell : NSActionCell
MINE_SEGMENT_ACCESSORS
@end
@interface NSSegmentedControl : NSControl
@property(readonly) NSInteger indexOfSelectedItem;
MINE_SEGMENT_ACCESSORS
@end
#undef MINE_SEGMENT_ACCESSORS
