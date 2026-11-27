/* SPDX-License-Identifier: MIT -- real controller/view ownership and clipping using existing Mine AppKit. */
#import "TitlebarAccessoryPrivate.h"
#import "AppKitPrivate.h"
#import "../Foundation/FoundationPrivate.h"
#include <math.h>
@implementation NSTitlebarAccessoryViewController {
    NSLayoutAttribute _layoutAttribute;
    CGFloat _fullScreenMinHeight;
    BOOL _hidden, _positioning;
    NSSize _requestedSize;
    __weak NSWindow *_accessoryWindow;
    NSView *_accessoryContainer;
}
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
    if((self=[super initWithNibName:name bundle:bundle]))_layoutAttribute=NSLayoutAttributeBottom;
    return self;
}
- (NSLayoutAttribute)layoutAttribute { return _layoutAttribute; }
- (void)setLayoutAttribute:(NSLayoutAttribute)value {
    // The observed native setter stores detached values without throwing.
    // Only Bottom/Left/Right have an implemented attached layout; Apple's public
    // contract marks other attached values invalid, pending isolated calibration.
    if(_accessoryWindow&&value!=NSLayoutAttributeBottom&&value!=NSLayoutAttributeRight&&value!=NSLayoutAttributeLeft)
        mineRaise(NSInternalInconsistencyException,@"Unsupported attached titlebar accessory layout attribute");
    if(_layoutAttribute==value)return;_layoutAttribute=value;[_accessoryWindow mineTitlebarAccessoriesChanged];
}
- (CGFloat)fullScreenMinHeight { return _fullScreenMinHeight; }
- (void)setFullScreenMinHeight:(CGFloat)value {
    if(!isfinite(value) || value<0)mineRaise(NSInvalidArgumentException,@"Invalid titlebar accessory minimum height");
    if(_fullScreenMinHeight==value)return;_fullScreenMinHeight=value;[_accessoryWindow mineTitlebarAccessoriesChanged];
}
- (BOOL)isHidden { return _hidden; }
- (void)setHidden:(BOOL)value {
    if(_hidden==value)return;_hidden=value;[_accessoryWindow mineTitlebarAccessoriesChanged];
}
- (void)setView:(NSView *)view {
    NSViewController *owner=[view mineOwnerController];
    if(owner && owner!=self)
        mineRaise(NSInvalidArgumentException,@"View already belongs to another view controller");
    if(self.viewLoaded && self.view==view)return;
    // Detach before releasing the old controller-owned view, preserving NSView move lifecycle.
    for(NSView *old in _accessoryContainer.subviews)[old removeFromSuperview];
    [super setView:view];
    _requestedSize=view.frame.size;
    if(view && _accessoryContainer)[_accessoryContainer addSubview:view];
    [_accessoryWindow mineTitlebarAccessoriesChanged];
}
- (NSWindow *)mineAccessoryWindow { return _accessoryWindow; }
- (void)mineSetAccessoryWindow:(NSWindow *)window { _accessoryWindow=window; }
- (NSView *)mineAccessoryContainer {
    if(!_accessoryContainer){_accessoryContainer=[[NSView alloc] initWithFrame:NSZeroRect];_accessoryContainer.autoresizesSubviews=NO;}
    NSView *view=self.view;
    if(view && view.superview!=_accessoryContainer)[_accessoryContainer addSubview:view];
    return _accessoryContainer;
}
- (NSSize)mineAccessoryNaturalSize {
    NSView *view=self.view;NSSize frame=_requestedSize;
    NSSize fitting=(frame.width<=0 || frame.height<=0) ? view.fittingSize : NSZeroSize;
    NSSize size=NSMakeSize(frame.width>0?frame.width:fmax(0,fitting.width),frame.height>0?frame.height:fmax(0,fitting.height));
    if(!isfinite(size.width) || !isfinite(size.height) || size.width<0 || size.height<0)
        mineRaise(NSInvalidArgumentException,@"Invalid titlebar accessory view size");
    return size;
}
- (void)mineSetAccessoryFrame:(NSRect)frame contentSize:(NSSize)size {
    NSView *container=[self mineAccessoryContainer];
    _positioning=YES;
    @try {
        container.frame=frame;container.hidden=_hidden||NSIsEmptyRect(frame);
        // The side direction's height is owned by titlebar layout; Native
        // resizes the actual view to28pt for a standard Titled-only window.
        self.view.frame=(NSRect){NSZeroPoint,size};
        [self.view layoutSubtreeIfNeeded];
    } @finally { _positioning=NO; }
}
- (void)mineViewMetricsDidChange:(NSView *)view {
    if(!_positioning && self.viewLoaded && view==self.view){_requestedSize=view.frame.size;[_accessoryWindow mineTitlebarAccessoriesChanged];}
}
- (void)removeFromParentViewController { [_accessoryWindow mineRemoveTitlebarAccessory:self]; }
- (void)dealloc {
    [_accessoryContainer removeFromSuperview];[_accessoryContainer release];[super dealloc];
}
@end
