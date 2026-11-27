/* SPDX-License-Identifier: MIT */
#import "AppKitPrivate.h"
#import "MineTextEditing.h"
#import <AppKit/AppKit.h>

// Mine-authored symbols; the text editor, drawing and delayed actions are shared
// with NSTextField and NSRunLoop. Search history and the recent-search menu are
// outside this implementation's current scope.
static NSImage *buttonImage(BOOL cancel) {
    return [NSImage imageWithSize:NSMakeSize(14,14) flipped:NO drawingHandler:^BOOL(NSRect r) {
        NSBezierPath *p=[NSBezierPath bezierPath];
        [NSColor.grayColor set];
        if(cancel) {
            [p appendBezierPathWithOvalInRect:NSInsetRect(r,1,1)];[p fill];
            [NSColor.whiteColor setStroke];p=[NSBezierPath bezierPath];p.lineWidth=1.5;
            [p moveToPoint:NSMakePoint(5,5)];[p lineToPoint:NSMakePoint(9,9)];
            [p moveToPoint:NSMakePoint(5,9)];[p lineToPoint:NSMakePoint(9,5)];[p stroke];
        } else {
            p.lineWidth=1.5;[p appendBezierPathWithOvalInRect:NSMakeRect(2,5,7,7)];[p stroke];
            [p removeAllPoints];[p moveToPoint:NSMakePoint(8,6)];[p lineToPoint:NSMakePoint(12,2)];[p stroke];
        }
        return YES;
    }];
}
@implementation NSSearchFieldCell
- (instancetype)init {
    if((self=[super init])) {
        self.bezelStyle=NSTextFieldRoundedBezel;
        [self resetSearchButtonCell];[self resetCancelButtonCell];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super initWithCoder:coder])) {
        // The nib's private button actions are implemented by the cell itself.
        if([coder containsValueForKey:@"NSSearchButtonCell"]) {
            self.searchButtonCell=[coder decodeObjectForKey:@"NSSearchButtonCell"];
            [self resetSearchButtonCell];
        }
        if([coder containsValueForKey:@"NSCancelButtonCell"]) {
            self.cancelButtonCell=[coder decodeObjectForKey:@"NSCancelButtonCell"];
            [self resetCancelButtonCell];
        }
        if([coder containsValueForKey:@"NSSearchMenuTemplate"])
            self.searchMenuTemplate=[coder decodeObjectForKey:@"NSSearchMenuTemplate"];
    }
    return self;
}
- (void)resetSearchButtonCell {
    if(!_searchButtonCell)self.searchButtonCell=[[[NSButtonCell alloc] init] autorelease];
    _searchButtonCell.title=@"";_searchButtonCell.bezeled=NO;
    _searchButtonCell.image=buttonImage(NO);_searchButtonCell.target=self;
    _searchButtonCell.action=@selector(mineSearch:);
}
- (void)resetCancelButtonCell {
    if(!_cancelButtonCell)self.cancelButtonCell=[[[NSButtonCell alloc] init] autorelease];
    _cancelButtonCell.title=@"";_cancelButtonCell.bezeled=NO;
    _cancelButtonCell.image=buttonImage(YES);_cancelButtonCell.target=self;
    _cancelButtonCell.action=@selector(mineCancel:);
}
- (NSRect)searchButtonRectForBounds:(NSRect)b {
    CGFloat side=b.size.height>6 ? b.size.height-6 : 0;if(side>16)side=16;
    return _searchButtonCell ? NSMakeRect(NSMinX(b)+3,NSMidY(b)-side/2,side,side) : NSZeroRect;
}
- (void)setSearchMenuTemplate:(NSMenu *)menu {
    NSMenu *copy=[menu copy];[_searchMenuTemplate release];_searchMenuTemplate=copy;
    [self.controlView setNeedsDisplay:YES];
}
- (NSRect)cancelButtonRectForBounds:(NSRect)b {
    CGFloat side=b.size.height>6 ? b.size.height-6 : 0;if(side>16)side=16;
    return _cancelButtonCell && self.stringValue.length ? NSMakeRect(NSMaxX(b)-side-3,NSMidY(b)-side/2,side,side) : NSZeroRect;
}
- (NSRect)searchTextRectForBounds:(NSRect)b {
    NSRect text=[super drawingRectForBounds:b];
    NSRect search=[self searchButtonRectForBounds:b],cancel=[self cancelButtonRectForBounds:b];
    if(!NSIsEmptyRect(search)) {
        CGFloat start=NSMaxX(search)+3;text.size.width-=start-text.origin.x;text.origin.x=start;
    }
    if(!NSIsEmptyRect(cancel))text.size.width=NSMinX(cancel)-3-text.origin.x;
    if(text.size.width<0)text.size.width=0;
    return text;
}
- (NSRect)drawingRectForBounds:(NSRect)b { return [self searchTextRectForBounds:b]; }
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    [super drawWithFrame:frame inView:view];
    _searchButtonCell.enabled=self.enabled;_cancelButtonCell.enabled=self.enabled;
    [_searchButtonCell drawWithFrame:[self searchButtonRectForBounds:frame] inView:view];
    if (_searchMenuTemplate) {
        NSRect r=[self searchButtonRectForBounds:frame];
        NSBezierPath *arrow=[NSBezierPath bezierPath];
        [arrow moveToPoint:NSMakePoint(NSMaxX(r)-4,NSMinY(r)+4)];
        [arrow lineToPoint:NSMakePoint(NSMaxX(r),NSMinY(r)+4)];
        [arrow lineToPoint:NSMakePoint(NSMaxX(r)-2,NSMinY(r)+1)];
        [arrow closePath];[NSColor.grayColor setFill];[arrow fill];
    }
    NSRect cancel=[self cancelButtonRectForBounds:frame];
    if(!NSIsEmptyRect(cancel))[_cancelButtonCell drawWithFrame:cancel inView:view];
}
- (void)mineSearch:(id)sender {
    NSSearchField *field=(NSSearchField *)self.controlView;
    if (_searchMenuTemplate) {
        NSMenu *menu=[[_searchMenuTemplate copy] autorelease];
        NSRect rect=[self searchButtonRectForBounds:field.bounds];
        [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSMinX(rect),NSMinY(rect)) inView:field];
    } else [field performClick:sender];
}
- (void)mineCancel:(id)sender { [(NSSearchField *)self.controlView cancelOperation:sender]; }
- (id)copyWithZone:(NSZone *)zone {
    NSSearchFieldCell *copy=[super copyWithZone:zone];
    copy.sendsWholeSearchString=_sendsWholeSearchString;
    copy.sendsSearchStringImmediately=_sendsSearchStringImmediately;
    copy.searchButtonCell=[[_searchButtonCell copy] autorelease];
    copy.cancelButtonCell=[[_cancelButtonCell copy] autorelease];
    copy.searchMenuTemplate=_searchMenuTemplate;
    if(copy.searchButtonCell.target==self)copy.searchButtonCell.target=copy;
    if(copy.cancelButtonCell.target==self)copy.cancelButtonCell.target=copy;
    return copy;
}
- (void)dealloc { [_searchMenuTemplate release];[_searchButtonCell release];[_cancelButtonCell release];[super dealloc]; }
@end
@implementation NSSearchField
+ (void)initialize { if(self==NSSearchField.class)[self setCellClass:NSSearchFieldCell.class]; }
- (NSSearchFieldCell *)mineSearchCell { return (NSSearchFieldCell *)self.cell; }
- (BOOL)sendsWholeSearchString { return self.mineSearchCell.sendsWholeSearchString; }
- (void)setSendsWholeSearchString:(BOOL)value { self.mineSearchCell.sendsWholeSearchString=value; }
- (BOOL)sendsSearchStringImmediately { return self.mineSearchCell.sendsSearchStringImmediately; }
- (void)setSendsSearchStringImmediately:(BOOL)value { self.mineSearchCell.sendsSearchStringImmediately=value; }
- (NSMenu *)searchMenuTemplate { return self.mineSearchCell.searchMenuTemplate; }
- (void)setSearchMenuTemplate:(NSMenu *)menu {
    self.mineSearchCell.searchMenuTemplate=menu;self.needsDisplay=YES;
}
- (BOOL)mineUpdatesValueWhileEditing { return YES; }
- (void)mineCancelPendingSearch {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(mineSendSearch:) object:nil];
}
- (void)mineSendSearch:(id)sender {
    [self mineCancelPendingSearch];
    [self sendAction:self.action to:self.target];
}
- (void)mineModified:(NSTextView *)editor {
    [super mineModified:editor];[self mineCancelPendingSearch];
    editor.frame=[self.cell drawingRectForBounds:self.bounds];
    if(self.sendsWholeSearchString)return;
    if(self.sendsSearchStringImmediately)[self mineSendSearch:nil];
    else [self performSelector:@selector(mineSendSearch:) withObject:nil afterDelay:.3];
}
- (BOOL)mineKeepsEditingAfterSubmit { return NO; }
- (void)mineSubmit:(NSTextView *)editor {
    [self mineCancelPendingSearch];[super mineSubmit:editor];
}
- (void)performClick:(id)sender {
    [self validateEditing];[self mineSendSearch:sender];
}
- (void)cancelOperation:(id)sender {
    if(!self.enabled)return;
    [self mineCancelPendingSearch];
    NSTextView *editor=(NSTextView *)self.currentEditor;
    self.stringValue=@"";
    if(editor) {
        editor.string=@"";
        editor.frame=[self.cell drawingRectForBounds:self.bounds];
        [super mineModified:editor];
    }
    [self mineSendSearch:sender];
}
- (void)mouseDown:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return;
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
    NSSearchFieldCell *cell=self.mineSearchCell;
    NSButtonCell *button=NSPointInRect(point,[cell searchButtonRectForBounds:self.bounds]) ? cell.searchButtonCell :
        NSPointInRect(point,[cell cancelButtonRectForBounds:self.bounds]) ? cell.cancelButtonCell : nil;
    if(button) {
        if(self.enabled && button.enabled)[NSApp sendAction:button.action to:button.target from:self];
    } else [super mouseDown:event];
}
- (void)viewWillMoveToWindow:(NSWindow *)window {
    if(!window)[self mineCancelPendingSearch];[super viewWillMoveToWindow:window];
}
@end
