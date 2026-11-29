/* SPDX-License-Identifier: MIT */
#import <AppKit/NSScrubber.h>

@implementation NSScrubberLayout
@end

@implementation NSScrubberFlowLayout
@end

@implementation NSScrubberSelectionStyle
+ (instancetype)outlineOverlayStyle
{
    static NSScrubberSelectionStyle *style;
    if (!style) style = [self new];
    return style;
}
@end

@implementation NSScrubberItemView
@end

@implementation NSScrubberTextItemView
@end

@implementation NSScrubber {
    id<NSScrubberDelegate> _delegate;
    id<NSScrubberDataSource> _dataSource;
    NSScrubberMode _mode;
    NSScrubberLayout *_scrubberLayout;
    NSScrubberSelectionStyle *_selectionBackgroundStyle;
    BOOL _showsAdditionalContentIndicators;
}
@synthesize delegate = _delegate;
@synthesize dataSource = _dataSource;
@synthesize mode = _mode;
@synthesize scrubberLayout = _scrubberLayout;
@synthesize selectionBackgroundStyle = _selectionBackgroundStyle;
@synthesize showsAdditionalContentIndicators = _showsAdditionalContentIndicators;

- (void)dealloc
{
    [_scrubberLayout release];
    [_selectionBackgroundStyle release];
    [super dealloc];
}

- (void)registerClass:(Class)viewClass forItemIdentifier:(NSString *)identifier
{
    (void)viewClass;
    (void)identifier;
}

- (void)reloadData
{
}

- (void)setSelectedIndex:(NSInteger)index
{
    (void)index;
}
@end
