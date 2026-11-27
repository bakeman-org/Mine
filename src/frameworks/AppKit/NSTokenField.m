/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineTextEditing.h"
#include <math.h>

static BOOL separator(NSCharacterSet *characters, unichar value) { return [characters characterIsMember:value]; }
static NSArray *segments(NSString *text,NSCharacterSet *separators) {
    NSMutableArray *result = [NSMutableArray array];
    NSUInteger begin = 0;
    for (NSUInteger end=0; end<text.length; ++end) {
        if (!separator(separators,[text characterAtIndex:end])) continue;
        [result addObject:[text substringWithRange:NSMakeRange(begin,end-begin)]];
        begin = end+1;
    }
    [result addObject:[text substringFromIndex:begin]];
    return result;
}

@interface NSTokenField (MineTokenDisplay)
- (NSString *)mineTokenString:(id)object editing:(BOOL)editing;
- (NSTokenStyle)mineTokenStyle:(id)object;
@end

@implementation NSTokenFieldCell
+ (NSTimeInterval)defaultCompletionDelay { return .25; }
+ (NSCharacterSet *)defaultTokenizingCharacterSet { return [NSCharacterSet characterSetWithCharactersInString:@",\n\r"]; }
- (instancetype)init {
    if ((self = [super init])) {
        _completionDelay = NSTokenFieldCell.defaultCompletionDelay;
        _tokenizingCharacterSet = [NSTokenFieldCell.defaultTokenizingCharacterSet copy];
        self.usesSingleLineMode = YES;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        self.tokenStyle = [coder decodeIntegerForKey:@"NSTokenStyle"];
        if ([coder containsValueForKey:@"NSCompletionDelay"]) self.completionDelay = [coder decodeDoubleForKey:@"NSCompletionDelay"];
        id characters = [coder decodeObjectForKey:@"NSTokenizingCharacterSet"];
        if ([characters isKindOfClass:NSCharacterSet.class]) self.tokenizingCharacterSet = characters;
    }
    return self;
}
- (void)setTokenizingCharacterSet:(NSCharacterSet *)characters {
    NSCharacterSet *set = [(characters ?: NSTokenFieldCell.defaultTokenizingCharacterSet) copy];
    [_tokenizingCharacterSet release]; _tokenizingCharacterSet = set;
}
- (void)setCompletionDelay:(NSTimeInterval)delay { if (isfinite(delay) && delay >= 0) _completionDelay = delay; }
- (NSString *)stringValue {
    if ([self.objectValue isKindOfClass:NSArray.class] && [self.controlView isKindOfClass:NSTokenField.class])
        return [(NSTokenField *)self.controlView stringValue];
    return [super stringValue];
}
- (void)mineDrawTextInBounds:(NSRect)rect inView:(NSView *)view {
    NSArray *values = [self.objectValue isKindOfClass:NSArray.class] ? self.objectValue : nil;
    if (!values.count || ![view isKindOfClass:NSTokenField.class] || [(NSTokenField *)view currentEditor]) {
        [super mineDrawTextInBounds:rect inView:view]; return;
    }
    NSTokenField *field = (NSTokenField *)view;
    NSDictionary *attributes = @{NSFontAttributeName:self.font,NSForegroundColorAttributeName:field.textColor ?: NSColor.controlTextColor};
    CGFloat x = rect.origin.x;
    [NSGraphicsContext saveGraphicsState];
    @try {
        NSRectClip(rect);
        for (id value in values) {
            NSString *label = [field mineTokenString:value editing:NO];
            NSSize size = [label sizeWithAttributes:attributes];
            NSTokenStyle style = [field mineTokenStyle:value];
            CGFloat width = size.width+(style == NSPlainTextTokenStyle ? 3 : 12);
            NSRect token = NSMakeRect(x,NSMidY(rect)-(size.height+4)/2,width,size.height+4);
            if (style != NSPlainTextTokenStyle) {
                CGFloat radius = style == NSSquaredTokenStyle ? 2 : token.size.height/2;
                NSBezierPath *path = [NSBezierPath bezierPathWithRoundedRect:token xRadius:radius yRadius:radius];
                [[NSColor colorWithSRGBRed:.24 green:.52 blue:.88 alpha:.27] setFill]; [path fill];
                [[NSColor colorWithSRGBRed:.25 green:.47 blue:.73 alpha:.55] setStroke]; path.lineWidth = .75; [path stroke];
            }
            [label drawAtPoint:NSMakePoint(x+(width-size.width)/2,NSMidY(rect)-size.height/2) withAttributes:attributes];
            x += width+4;
            if (x>=NSMaxX(rect)) break;
        }
    } @finally { [NSGraphicsContext restoreGraphicsState]; }
}
- (void)dealloc { [_tokenizingCharacterSet release]; [super dealloc]; }
@end

@implementation NSTokenField
+ (void)initialize { if (self == NSTokenField.class) [self setCellClass:NSTokenFieldCell.class]; }
+ (NSTimeInterval)defaultCompletionDelay { return NSTokenFieldCell.defaultCompletionDelay; }
+ (NSCharacterSet *)defaultTokenizingCharacterSet { return NSTokenFieldCell.defaultTokenizingCharacterSet; }
@dynamic delegate;
- (NSTokenFieldCell *)mineTokenCell { return (NSTokenFieldCell *)self.cell; }
- (NSTokenStyle)tokenStyle { return self.mineTokenCell.tokenStyle; }
- (void)setTokenStyle:(NSTokenStyle)style { self.mineTokenCell.tokenStyle = style; self.needsDisplay = YES; }
- (NSCharacterSet *)tokenizingCharacterSet { return self.mineTokenCell.tokenizingCharacterSet; }
- (void)setTokenizingCharacterSet:(NSCharacterSet *)characters { self.mineTokenCell.tokenizingCharacterSet = characters; }
- (NSTimeInterval)completionDelay { return self.mineTokenCell.completionDelay; }
- (void)setCompletionDelay:(NSTimeInterval)delay { self.mineTokenCell.completionDelay = delay; }
- (NSString *)mineTokenString:(id)object editing:(BOOL)editing {
    id<NSTokenFieldDelegate> delegate = self.delegate;
    NSString *value = nil;
    if (editing && [delegate respondsToSelector:@selector(tokenField:editingStringForRepresentedObject:)])
        value = [delegate tokenField:self editingStringForRepresentedObject:object];
    else if (!editing && [delegate respondsToSelector:@selector(tokenField:displayStringForRepresentedObject:)])
        value = [delegate tokenField:self displayStringForRepresentedObject:object];
    return [value isKindOfClass:NSString.class] ? value : [object description] ?: @"";
}
- (NSTokenStyle)mineTokenStyle:(id)object {
    id<NSTokenFieldDelegate> delegate = self.delegate;
    return [delegate respondsToSelector:@selector(tokenField:styleForRepresentedObject:)] ? [delegate tokenField:self styleForRepresentedObject:object] : self.tokenStyle;
}
- (NSString *)mineStringForObjects:(NSArray *)objects editing:(BOOL)editing {
    NSMutableArray *strings = [NSMutableArray arrayWithCapacity:objects.count];
    for (id object in objects) [strings addObject:[self mineTokenString:object editing:editing]];
    return [strings componentsJoinedByString:[self mineSeparator]];
}
- (NSString *)mineSeparator {
    NSCharacterSet *characters = self.tokenizingCharacterSet;
    if (separator(characters,',')) return @", ";
    for (unichar value=32;value<127;++value)
        if (separator(characters,value)) return [NSString stringWithFormat:@"%C ",value];
    return @", ";
}
- (NSString *)stringValue {
    id value = self.objectValue;
    return [value isKindOfClass:NSArray.class] ? [self mineStringForObjects:value editing:YES] : [super stringValue];
}
- (NSArray *)mineObjectsForString:(NSString *)string {
    NSArray *original = [self.objectValue isKindOfClass:NSArray.class] ? self.objectValue : @[];
    NSMutableArray *objects = [NSMutableArray array];
    id<NSTokenFieldDelegate> delegate = self.delegate;
    for (NSString *raw in segments(string,self.tokenizingCharacterSet)) {
        NSString *text = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!text.length) continue;
        NSUInteger index = objects.count;
        id known = index<original.count ? original[index] : nil;
        if (known && [[self mineTokenString:known editing:YES] isEqual:text]) {
            [objects addObject:known]; continue;
        }
        id value = [delegate respondsToSelector:@selector(tokenField:representedObjectForEditingString:)] ?
                   [delegate tokenField:self representedObjectForEditingString:text] : text;
        if (!value) continue;
        NSArray *new = @[value];
        if ([delegate respondsToSelector:@selector(tokenField:shouldAddObjects:atIndex:)])
            new = [delegate tokenField:self shouldAddObjects:new atIndex:index];
        if ([new isKindOfClass:NSArray.class]) [objects addObjectsFromArray:new];
    }
    return [[objects copy] autorelease];
}
- (void)setStringValue:(NSString *)string { self.objectValue = [self mineObjectsForString:string ?: @""]; }
- (void)setObjectValue:(id)value {
    if ([value isKindOfClass:NSString.class]) value = [self mineObjectsForString:value];
    else if (value && ![value isKindOfClass:NSArray.class]) value = @[value];
    [super setObjectValue:value ?: @[]];
}
- (id)mineEditedValue:(NSTextView *)editor { return [self mineObjectsForString:editor.string]; }
- (BOOL)mineUpdatesValueWhileEditing { return NO; }
- (void)mineModified:(NSTextView *)editor {
    [super mineModified:editor];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(mineOfferCompletion:) object:nil];
    if ([self.delegate respondsToSelector:@selector(tokenField:completionsForSubstring:indexOfToken:indexOfSelectedItem:)])
        [self performSelector:@selector(mineOfferCompletion:) withObject:nil afterDelay:self.completionDelay];
}
- (void)mineOfferCompletion:(id)unused {
    NSTextView *editor = (NSTextView *)self.currentEditor;
    if (!editor || editor.selectedRange.length || editor.selectedRange.location != editor.string.length) return;
    NSArray *parts = segments(editor.string,self.tokenizingCharacterSet);
    NSString *last = [[parts lastObject] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!last.length) return;
    NSInteger selected = 0;
    NSArray *choices = [self.delegate tokenField:self completionsForSubstring:last indexOfToken:parts.count-1 indexOfSelectedItem:&selected];
    if (selected<0 || (NSUInteger)selected>=choices.count) return;
    NSString *choice = choices[selected];
    if (![choice isKindOfClass:NSString.class] || choice.length<=last.length ||
        [[choice substringToIndex:last.length] localizedCaseInsensitiveCompare:last] != NSOrderedSame) return;
    NSString *suffix = [choice substringFromIndex:last.length];
    NSRange insertion = editor.selectedRange;
    [editor insertText:suffix replacementRange:insertion];
    editor.selectedRange = NSMakeRange(insertion.location,suffix.length);
}
- (BOOL)mineHandleEditingEvent:(NSEvent *)event {
    NSString *characters = event.characters;
    if (characters.length != 1 || !separator(self.tokenizingCharacterSet,[characters characterAtIndex:0])) return NO;
    if (event.keyCode == 36 || event.keyCode == 76) return NO;
    NSTextView *editor = (NSTextView *)self.currentEditor;
    NSArray *objects = [self mineObjectsForString:editor.string];
    [super setObjectValue:objects];
    NSString *text = [self mineStringForObjects:objects editing:YES];
    editor.string = text.length ? [text stringByAppendingString:[self mineSeparator]] : @"";
    editor.selectedRange = NSMakeRange(editor.string.length,0);
    return YES;
}
- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [super dealloc];
}
@end
@implementation NSTokenAttachmentCell
enum { MineTokenAttachmentHasMenu=1u };
@synthesize menu=_menu;
- (void)setMenu:(NSMenu *)menu {
    [menu retain];[_menu release];_menu=menu;
    if (menu) _tacFlags|=MineTokenAttachmentHasMenu;else _tacFlags&=~MineTokenAttachmentHasMenu;
    self.controlView.needsDisplay=YES;
}
- (CGFloat)minePullDownWidth { return (_tacFlags & MineTokenAttachmentHasMenu) ? 12 : 0; }
- (NSColor *)tokenBackgroundColor {
    NSColor *color=self.highlighted ? NSColor.alternateSelectedControlColor : NSColor.selectedControlColor;
    return self.enabled ? color : [color colorWithAlphaComponent:.45];
}
- (NSColor *)tokenForegroundColor {
    return !self.enabled ? NSColor.disabledControlTextColor : self.highlighted ? NSColor.alternateSelectedControlTextColor : NSColor.controlTextColor;
}
- (NSDictionary *)mineTokenAttributes {
    return @{NSFontAttributeName:self.font ?: [NSFont systemFontOfSize:12],NSForegroundColorAttributeName:self.tokenForegroundColor};
}
- (NSSize)cellSize {
    NSSize text=[self.stringValue sizeWithAttributes:self.mineTokenAttributes];
    CGFloat inset=self.tokenStyle==NSPlainTextTokenStyle ? 2 : 12;
    return NSMakeSize(_fixedWidth>0 ? _fixedWidth : ceil(text.width)+inset+self.minePullDownWidth,ceil(text.height)+4);
}
- (NSSize)cellSizeForBounds:(NSRect)bounds {
    NSSize size=self.cellSize;
    if (bounds.size.width>0) size.width=fmin(bounds.size.width,size.width);
    return size;
}
- (NSRect)titleRectForBounds:(NSRect)bounds {
    CGFloat inset=self.tokenStyle==NSPlainTextTokenStyle ? 1 : 6;
    NSRect rect=NSInsetRect(bounds,inset,0);
    rect.size.width=fmax(0,rect.size.width-self.minePullDownWidth);
    return rect;
}
- (NSRect)pullDownRectForBounds:(NSRect)bounds {
    CGFloat width=self.minePullDownWidth;
    return width ? NSMakeRect(NSMaxX(bounds)-width,NSMinY(bounds),width,NSHeight(bounds)) : NSZeroRect;
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    if (NSIsEmptyRect(frame)) return;
    if (self.tokenStyle!=NSPlainTextTokenStyle) {
        CGFloat radius=self.tokenStyle==NSSquaredTokenStyle ? 2 : frame.size.height/2;
        NSBezierPath *shape=[NSBezierPath bezierPathWithRoundedRect:NSInsetRect(frame,.5,.5) xRadius:radius yRadius:radius];
        [self.tokenBackgroundColor setFill];[shape fill];
    }
    NSRect title=[self titleRectForBounds:frame];
    NSDictionary *attributes=self.mineTokenAttributes;
    NSSize size=[self.stringValue sizeWithAttributes:attributes];
    title.origin.y=NSMidY(frame)-size.height/2;title.size.height=size.height;
    [self.stringValue drawInRect:title withAttributes:attributes];
    NSRect dropdown=[self pullDownRectForBounds:frame];
    if (!NSIsEmptyRect(dropdown)) {
        CGFloat x=NSMidX(dropdown)-1,y=NSMidY(dropdown),dy=view.flipped ? -1 : 1;
        NSBezierPath *arrow=[NSBezierPath bezierPath];
        [arrow moveToPoint:NSMakePoint(x-3,y+dy)];[arrow lineToPoint:NSMakePoint(x,y-2*dy)];
        [arrow lineToPoint:NSMakePoint(x+3,y+dy)];
        [self.tokenForegroundColor setStroke];[arrow stroke];
    }
}
- (BOOL)wantsToTrackMouse { return self.enabled && _menu!=nil; }
- (BOOL)trackMouse:(NSEvent *)event inRect:(NSRect)rect ofView:(NSView *)view
  atCharacterIndex:(NSUInteger)index untilMouseUp:(BOOL)untilMouseUp {
    NSPoint point=[view convertPoint:event.locationInWindow fromView:nil];
    if (!self.wantsToTrackMouse || !NSPointInRect(point,[self pullDownRectForBounds:rect])) return NO;
    return [_menu popUpMenuPositioningItem:nil atLocation:point inView:view];
}
- (NSImage *)dragImage {
    NSImage *image=[[[NSImage alloc]initWithSize:self.cellSize]autorelease];
    [image lockFocus];
    @try { [self drawWithFrame:(NSRect){NSZeroPoint,image.size} inView:nil]; }
    @finally { [image unlockFocus]; }
    return image;
}
- (id)copyWithZone:(NSZone *)zone {
    NSTokenAttachmentCell *copy=[super copyWithZone:zone];
    copy.menu=self.menu;copy.fixedWidth=self.fixedWidth;copy.tokenStyle=self.tokenStyle;
    return copy;
}
- (void)dealloc { [_menu release];[super dealloc]; }
@end

@implementation NSTokenAttachment {
    NSString *_displayString;
}
- (instancetype)initWithRepresentedObject:(id)object {
    if ((self=[self init])) self.representedObject=object;
    return self;
}
- (instancetype)initWithData:(NSData *)data ofType:(NSString *)type {
    if ((self=[super initWithData:data ofType:type])) {
        self.attachmentCell=[[[NSTokenAttachmentCell alloc]initTextCell:@""]autorelease];
    }
    return self;
}
- (NSString *)displayString {
    return _displayString ?: ([_representedObject isKindOfClass:NSString.class] ? _representedObject : [_representedObject description]) ?: @"";
}
- (void)setDisplayString:(NSString *)value {
    NSString *copy=[value copy];[_displayString release];_displayString=copy;
    [(NSTokenAttachmentCell *)self.attachmentCell setStringValue:self.displayString];
}
- (void)setRepresentedObject:(id)value {
    [value retain];[_representedObject release];_representedObject=value;
    [(NSTokenAttachmentCell *)self.attachmentCell setStringValue:self.displayString];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        NSSet *classes=[NSSet setWithArray:@[NSString.class,NSNumber.class,NSURL.class,NSDate.class,NSData.class,
            NSArray.class,NSDictionary.class,NSNull.class]];
        self.representedObject=[coder decodeObjectOfClasses:classes forKey:@"NSTokenObject"];
        self.displayString=[coder decodeObjectOfClass:NSString.class forKey:@"NSTokenDisplayString"];
        NSTokenAttachmentCell *cell=(NSTokenAttachmentCell *)self.attachmentCell;
        cell.fixedWidth=[coder decodeDoubleForKey:@"NSTokenFixedWidth"];
        cell.tokenStyle=[coder decodeIntegerForKey:@"NSTokenStyle"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeObject:_representedObject forKey:@"NSTokenObject"];
    [coder encodeObject:_displayString forKey:@"NSTokenDisplayString"];
    NSTokenAttachmentCell *cell=(NSTokenAttachmentCell *)self.attachmentCell;
    if ([cell isKindOfClass:NSTokenAttachmentCell.class]) {
        [coder encodeDouble:cell.fixedWidth forKey:@"NSTokenFixedWidth"];
        [coder encodeInteger:cell.tokenStyle forKey:@"NSTokenStyle"];
    }
}
- (void)dealloc { [_representedObject release];[_displayString release];[super dealloc]; }
@end
