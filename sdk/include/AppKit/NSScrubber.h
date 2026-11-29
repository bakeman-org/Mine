/* SPDX-License-Identifier: MIT -- public Touch Bar scrubber ABI subset. */
#pragma once
#import <AppKit/NSView.h>

@class NSScrubber, NSScrubberItemView, NSScrubberLayout;

@protocol NSScrubberDelegate <NSObject>
@end

@protocol NSScrubberDataSource <NSObject>
@end

typedef NSInteger NSScrubberMode;
enum { NSScrubberModeFixed = 0, NSScrubberModeFree = 1 };

@interface NSScrubberLayout : NSObject
@end

@interface NSScrubberFlowLayout : NSScrubberLayout
@end

@interface NSScrubberSelectionStyle : NSObject
+ (instancetype)outlineOverlayStyle;
@end

@interface NSScrubberItemView : NSView
@end

@interface NSScrubberTextItemView : NSScrubberItemView
@end

@interface NSScrubber : NSView
@property(nonatomic, assign) id<NSScrubberDelegate> delegate;
@property(nonatomic, assign) id<NSScrubberDataSource> dataSource;
@property(nonatomic) NSScrubberMode mode;
@property(nonatomic, retain) NSScrubberLayout *scrubberLayout;
@property(nonatomic, retain) NSScrubberSelectionStyle *selectionBackgroundStyle;
@property(nonatomic) BOOL showsAdditionalContentIndicators;
- (void)registerClass:(Class)viewClass forItemIdentifier:(NSString *)identifier;
- (void)reloadData;
- (void)setSelectedIndex:(NSInteger)index;
@end
