/* SPDX-License-Identifier: MIT */
#import <QuickLookUI/QLPreviewPanel.h>
#import <QuickLookUI/QLPreviewView.h>

@implementation QLPreviewPanel {
    id<QLPreviewPanelDataSource> _dataSource;
    id<QLPreviewPanelDelegate> _delegate;
    id _currentController;
}
@synthesize dataSource = _dataSource;
@synthesize delegate = _delegate;
@synthesize currentController = _currentController;

+ (QLPreviewPanel *)sharedPreviewPanel
{
    static QLPreviewPanel *panel;
    if (!panel) panel = [[self alloc] initWithContentRect:NSMakeRect(0, 0, 640, 480)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    return panel;
}

+ (QLPreviewPanel *)sharedPreviewPanelIfExists
{
    return [self sharedPreviewPanel];
}

- (BOOL)isVisible
{
    return NO;
}

- (void)reloadData
{
}

- (void)updateController
{
}

- (void)setPositionNearPreviewItem:(id<QLPreviewItem>)item
{
    (void)item;
}
@end

@implementation QLPreviewView
- (void)refreshPreviewItem
{
}
@end
