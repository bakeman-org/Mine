/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "MineTextEditing.h"
#import "MineTextLineBreaks.h"
#import <AppKit/AppKit.h>
#include <math.h>
@interface NSObject (MineTextViewCompletionDelegate)
- (NSArray *)textView:(NSTextView *)view completions:(NSArray *)words
  forPartialWordRange:(NSRange)range indexOfSelectedItem:(NSInteger *)index;
@end
NSNotificationName const NSTextDidBeginEditingNotification = @"NSTextDidBeginEditingNotification",
                         NSTextDidChangeNotification = @"NSTextDidChangeNotification",
                         NSTextDidEndEditingNotification = @"NSTextDidEndEditingNotification";
@interface NSText () {
  @protected
    NSTextStorage *_storage;
    NSRange _selection;
    __weak id _textDelegate;
}
- (NSDictionary *)mineTextAttributes;
@end
@implementation NSText
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        _storage = [[NSTextStorage alloc] initWithString:@""];
        _font = [[NSFont systemFontOfSize:0] retain];
        _textColor = [NSColor.blackColor retain];
        _backgroundColor = [NSColor.whiteColor retain];
        _editable = _selectable = _richText = _drawsBackground = YES;
        _verticallyResizable = YES;
        _maxSize = f.size;
    }
    return self;
}
- (BOOL)isFlipped {
    return YES;
}
- (BOOL)acceptsFirstResponder {
    return _editable || _selectable;
}
- (NSDictionary *)mineTextAttributes {
    return @{
        NSFontAttributeName : _font ?: [NSFont systemFontOfSize:0],
        NSForegroundColorAttributeName : _textColor ?: NSColor.blackColor
    };
}
- (NSString *)string {
    return _storage.string;
}
- (void)setString:(NSString *)s {
    [_storage setAttributedString:[[[NSAttributedString alloc]
                                      initWithString:s ?: @""
                                          attributes:[self mineTextAttributes]] autorelease]];
    _selection = NSMakeRange(0, 0);
    [self setNeedsDisplay:YES];
}
- (NSRange)selectedRange {
    return _selection;
}
- (void)setSelectedRange:(NSRange)r {
    mineCheckRange(r, _storage.length);
    _selection = r;
    [self setNeedsDisplay:YES];
}
- (void)selectAll:(id)sender {
    if (_selectable)
        self.selectedRange = NSMakeRange(0, _storage.length);
}
- (void)replaceCharactersInRange:(NSRange)r withString:(NSString *)s {
    [_storage replaceCharactersInRange:r withString:s];
    self.selectedRange = NSMakeRange(r.location + s.length, 0);
}
- (id)delegate {
    return _textDelegate;
}
- (void)setDelegate:(id)v {
    _textDelegate = v;
}
- (void)setFont:(NSFont *)v {
    NSFont *old = _font;
    _font = [v retain];
    [old release];
    if (v)
        [_storage addAttribute:NSFontAttributeName value:v range:NSMakeRange(0, _storage.length)];
    [self setNeedsDisplay:YES];
}
- (void)setTextColor:(NSColor *)v {
    NSColor *old = _textColor;
    _textColor = [v retain];
    [old release];
    if (v)
        [_storage addAttribute:NSForegroundColorAttributeName
                         value:v
                         range:NSMakeRange(0, _storage.length)];
    [self setNeedsDisplay:YES];
}
- (void)dealloc {
    [_storage release];
    [_font release];
    [_textColor release];
    [_backgroundColor release];
    [super dealloc];
}
@end
static NSRange noMark(void) {
    return NSMakeRange(NSNotFound, 0);
}
// A nib's shared text settings are data; drawing still uses the normal text model.
@interface NSTextViewSharedData : NSObject
@property(readonly) NSUInteger flags;
@property(readonly, retain) NSColor *background;
@end
@implementation NSTextViewSharedData
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super init])) {
        _flags=[coder decodeIntegerForKey:@"NSFlags"];
        _background=[[coder decodeObjectForKey:@"NSBackgroundColor"] retain];
    }
    return self;
}
- (void)dealloc { [_background release];[super dealloc]; }
@end
@interface MineTextViewLine : NSObject
@property NSRange characters;
@property NSRect rect;
@end
@implementation MineTextViewLine
@end
static BOOL layoutBreak(unichar c) { return mineTextHardBreak(c)||c=='\r'||c==0x85; }
@implementation NSTextView {
    NSLayoutManager *_layoutManager;
    NSTextContainer *_textContainer;
    BOOL _fittingLayout;
    __weak NSTextField *_owner;
    NSRange _marked;
    NSUInteger _anchor;
    BOOL _dragging;
}
- (instancetype)initWithFrame:(NSRect)f {
    if ((self = [super initWithFrame:f])) {
        _marked = noMark();
        _textContainerInset = NSZeroSize;
        _layoutManager = [NSLayoutManager new];
        _textContainer = [[NSTextContainer alloc] initWithContainerSize:NSMakeSize(f.size.width,1e7)];
        _textContainer.widthTracksTextView = YES;
        [_layoutManager addTextContainer:_textContainer];
        [_storage addLayoutManager:_layoutManager];
        _textContainer.textView = self;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSTextContainer"]) {
            NSTextContainer *container=[coder decodeObjectForKey:@"NSTextContainer"];
            NSLayoutManager *manager=container.layoutManager;
            NSTextStorage *storage=manager.textStorage;
            if (container && manager && storage) {
                [container retain];[manager retain];[storage retain];
                _textContainer.textView=nil;
                [_textContainer release];[_layoutManager release];[_storage release];
                _textContainer=container;_layoutManager=manager;_storage=storage;
                _textContainer.textView=self;
            }
        }
        if ([coder containsValueForKey:@"NSTVFlags"]) {
            NSUInteger flags=[coder decodeIntegerForKey:@"NSTVFlags"];
            self.horizontallyResizable=(flags&1)!=0;
            self.verticallyResizable=(flags&2)!=0;
        }
        if ([coder containsValueForKey:@"NSMaxSize"])self.maxSize=[coder decodeSizeForKey:@"NSMaxSize"];
        if ([coder containsValueForKey:@"NSMinize"])self.minSize=[coder decodeSizeForKey:@"NSMinize"];
        else if ([coder containsValueForKey:@"NSMinSize"])self.minSize=[coder decodeSizeForKey:@"NSMinSize"];
        NSTextViewSharedData *shared=[coder decodeObjectForKey:@"NSSharedData"];
        if (shared) {
            self.editable=(shared.flags&2)!=0;self.selectable=(shared.flags&1)!=0;
            self.richText=(shared.flags&4)!=0;self.drawsBackground=(shared.flags&256)!=0;
            if (shared.background)self.backgroundColor=shared.background;
        }
        NSColor *color=[coder decodeObjectForKey:@"NSTextViewTextColor"];
        if (color)self.textColor=color;
        [self mineSyncTextContainer];
    }
    return self;
}
- (NSLayoutManager *)layoutManager { return _layoutManager; }
- (NSTextContainer *)textContainer { return _textContainer; }
- (void)mineTextLayoutChanged { self.needsLayout=YES;self.needsDisplay=YES; }
- (void)mineSyncTextContainer {
    if (!_textContainer || self.fieldEditor || _owner)return;
    NSSize size=_textContainer.containerSize;
    if (_textContainer.widthTracksTextView)
        size.width=fmax(1,self.bounds.size.width-2*_textContainerInset.width);
    if (_textContainer.heightTracksTextView)
        size.height=fmax(1,self.bounds.size.height-2*_textContainerInset.height);
    if (!NSEqualSizes(size,_textContainer.containerSize))_textContainer.containerSize=size;
}
- (void)setFrame:(NSRect)rect {
    [super setFrame:rect];
    if (!_fittingLayout)[self mineSyncTextContainer];
}
- (void)setBounds:(NSRect)rect {
    NSSize previous=self.bounds.size;
    [super setBounds:rect];
    if (!NSEqualSizes(previous,rect.size)) {
        [self mineSyncTextContainer];[self mineTextLayoutChanged];
    }
}
- (void)setTextContainerInset:(NSSize)value {
    _textContainerInset=value;[self mineSyncTextContainer];[self mineTextLayoutChanged];
}
- (void)setMinSize:(NSSize)value { [super setMinSize:value];[self mineTextLayoutChanged]; }
- (void)setMaxSize:(NSSize)value { [super setMaxSize:value];[self mineTextLayoutChanged]; }
- (void)setHorizontallyResizable:(BOOL)value { [super setHorizontallyResizable:value];[self mineTextLayoutChanged]; }
- (void)setVerticallyResizable:(BOOL)value { [super setVerticallyResizable:value];[self mineTextLayoutChanged]; }
- (NSArray *)mineVisualLines {
    [self mineSyncTextContainer];
    NSMutableArray *lines=[NSMutableArray array];
    NSRange glyphs=[_layoutManager glyphRangeForTextContainer:_textContainer];
    if (glyphs.location==NSNotFound)return lines;
    for (NSUInteger glyph=glyphs.location;glyph<NSMaxRange(glyphs);) {
        NSRange fragment;
        NSRect rect=[_layoutManager lineFragmentRectForGlyphAtIndex:glyph effectiveRange:&fragment];
        NSRange characters=[_layoutManager characterRangeForGlyphRange:fragment actualGlyphRange:NULL];
        while (characters.length && layoutBreak([self.string characterAtIndex:NSMaxRange(characters)-1]))characters.length--;
        MineTextViewLine *line=[[[MineTextViewLine alloc]init]autorelease];line.rect=rect;line.characters=characters;[lines addObject:line];
        glyph=NSMaxRange(fragment);
    }
    if (!self.string.length || layoutBreak([self.string characterAtIndex:self.string.length-1])) {
        MineTextViewLine *line=[[[MineTextViewLine alloc]init]autorelease];
        line.characters=NSMakeRange(self.string.length,0);
        line.rect=NSMakeRect(0,lines.count?NSMaxY(((MineTextViewLine *)lines.lastObject).rect):0,_textContainer.containerSize.width,[self mineLineHeight]);
        [lines addObject:line];
    }
    return lines;
}
- (void)sizeToFit {
    if (_fittingLayout || self.fieldEditor || _owner)return;
    _fittingLayout=YES;
    @try {
        NSArray *lines=[self mineVisualLines];
        NSSize size=self.frame.size;
        if (self.verticallyResizable) {
            CGFloat height=lines.count?NSMaxY(((MineTextViewLine *)lines.lastObject).rect):0;
            height=ceil(height+2*_textContainerInset.height);
            if(height>self.maxSize.height)height=self.maxSize.height;
            if(height<self.minSize.height)height=self.minSize.height;
            size.height=height;
        }
        if (self.horizontallyResizable) {
            CGFloat width=0;
            for (MineTextViewLine *line in lines) {
                CGFloat measured=[[self mineDisplayedRange:line.characters]size].width;
                if(measured>width)width=measured;
            }
            width=ceil(width+2*(_textContainerInset.width+_textContainer.lineFragmentPadding));
            if(width>self.maxSize.width)width=self.maxSize.width;
            if(width<self.minSize.width)width=self.minSize.width;
            size.width=width;
        }
        if (!NSEqualSizes(size,self.frame.size))[super setFrame:(NSRect){self.frame.origin,size}];
    } @finally { _fittingLayout=NO; }
}
- (void)layout { [super layout];[self sizeToFit]; }
- (CGFloat)mineStartXForVisualLine:(MineTextViewLine *)line {
    CGFloat padding=_textContainer.lineFragmentPadding;
    CGFloat x=self.bounds.origin.x+_textContainerInset.width+line.rect.origin.x+padding;
    if (self.alignment==NSTextAlignmentCenter || self.alignment==NSTextAlignmentRight) {
        CGFloat extra=_textContainer.containerSize.width-2*padding-[[self mineDisplayedRange:line.characters]size].width;
        if (extra>0)x+=self.alignment==NSTextAlignmentCenter?extra/2:extra;
    }
    return x;
}
- (NSTextField *)mineFieldOwner { return _owner; }
- (void)mineSetFieldOwner:(NSTextField *)field {
    _owner = field;
    _marked = noMark();
}
- (NSTextStorage *)textStorage {
    return _storage;
}
- (void)setString:(NSString *)s {
    [super setString:s];
    _marked = noMark();
}
- (void)setSelectedRange:(NSRange)r {
    [super setSelectedRange:r];
    _anchor = r.location;
}
- (BOOL)becomeFirstResponder {
    if (!self.acceptsFirstResponder)
        return NO;
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextDidBeginEditingNotification
                                                      object:self];
    return YES;
}
- (BOOL)resignFirstResponder {
    if (_owner && ![_owner mineEndEditing:self])
        return NO;
    [self unmarkText];
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextDidEndEditingNotification
                                                      object:self];
    return YES;
}
- (NSRange)markedRange {
    return _marked;
}
- (BOOL)hasMarkedText {
    return _marked.location != NSNotFound && _marked.length != 0;
}
- (void)unmarkText {
    _marked = noMark();
    [self setNeedsDisplay:YES];
}
- (NSAttributedString *)attributedSubstringForProposedRange:(NSRange)r actualRange:(NSRange *)out {
    if (r.location > _storage.length) {
        if (out)
            *out = noMark();
        return nil;
    }
    if (r.length > _storage.length - r.location)
        r.length = _storage.length - r.location;
    if (out)
        *out = r;
    return [_storage attributedSubstringFromRange:r];
}
- (NSRange)mineReplacement:(NSRange)r {
    if (r.location == NSNotFound)
        r = self.hasMarkedText ? _marked : _selection;
    mineCheckRange(r, _storage.length);
    return r;
}
- (NSAttributedString *)mineInsertion:(id)input {
    if ([input isKindOfClass:NSAttributedString.class] && self.richText)
        return input;
    NSString *s = [input isKindOfClass:NSAttributedString.class] ? [input string] : input;
    if (![s isKindOfClass:NSString.class])
        mineRaise(NSInvalidArgumentException, @"Text insertion requires a string");
    return [[[NSAttributedString alloc]
        initWithString:s
            attributes:_typingAttributes ?: [self mineTextAttributes]] autorelease];
}
- (void)mineCorrectWordBeforeDelimiter:(NSString *)insert replacement:(NSRange *)range {
    if (!self.automaticSpellingCorrectionEnabled || self.hasMarkedText || range->length ||
        insert.length != 1 || range->location < 2 ||
        ![NSCharacterSet.whitespaceAndNewlineCharacterSet characterIsMember:[insert characterAtIndex:0]]) return;
    NSString *text = _storage.string;
    NSUInteger end = range->location, start = end;
    while (start && [NSCharacterSet.letterCharacterSet characterIsMember:[text characterAtIndex:start-1]]) --start;
    if (end-start < 2 || end-start > 64) return;
    NSDictionary *replacements = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"NSAutomaticSpellingCorrections"];
    NSString *word = [text substringWithRange:NSMakeRange(start,end-start)];
    NSString *replacement = replacements[word];
    if (![replacement isKindOfClass:NSString.class] || [replacement isEqual:word]) return;
    [_storage replaceCharactersInRange:NSMakeRange(start,end-start) withString:replacement];
    range->location = start + replacement.length;
}
- (void)mineChanged {
    [self setNeedsDisplay:YES];
    [_owner mineModified:self];
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextDidChangeNotification
                                                      object:self];
}
- (NSRange)rangeForUserCompletion {
    if (_selection.length || self.hasMarkedText || !self.editable || [self isKindOfClass:MineSecureFieldEditor.class])
        return noMark();
    NSString *text=self.string;
    NSUInteger cursor=_selection.location, start=cursor;
    NSCharacterSet *word=NSCharacterSet.alphanumericCharacterSet;
    while (start) {
        NSRange composed=[text rangeOfComposedCharacterSequenceAtIndex:start-1];
        unichar ch=[text characterAtIndex:composed.location];
        if (ch!='_' && ![word characterIsMember:ch]) break;
        start=composed.location;
    }
    return cursor==start ? noMark() : NSMakeRange(start,cursor-start);
}
- (NSArray *)completionsForPartialWordRange:(NSRange)range indexOfSelectedItem:(NSInteger *)index {
    NSString *text=self.string;
    if (range.location==NSNotFound || range.location>text.length || range.length>text.length-range.location) return nil;
    if (index) *index=0;
    NSMutableArray *words=[NSMutableArray array];
    NSString *prefix=[text substringWithRange:range];
    NSCharacterSet *word=NSCharacterSet.alphanumericCharacterSet;
    for (NSUInteger i=0; i<text.length;) {
        NSUInteger start=i;
        while (i<text.length && ([word characterIsMember:[text characterAtIndex:i]] || [text characterAtIndex:i]=='_')) ++i;
        if (i-start>prefix.length) {
            NSString *candidate=[text substringWithRange:NSMakeRange(start,i-start)];
            if ([candidate hasPrefix:prefix] && ![words containsObject:candidate]) [words addObject:candidate];
        }
        if (start==i) ++i;
    }
    id fieldDelegate=_owner.delegate;
    if ([fieldDelegate respondsToSelector:@selector(control:textView:completions:forPartialWordRange:indexOfSelectedItem:)])
        return [fieldDelegate control:_owner textView:self completions:words forPartialWordRange:range indexOfSelectedItem:index];
    if ([self.delegate respondsToSelector:@selector(textView:completions:forPartialWordRange:indexOfSelectedItem:)])
        return [self.delegate textView:self completions:words forPartialWordRange:range indexOfSelectedItem:index];
    return words;
}
- (void)complete:(id)sender {
    NSRange range=self.rangeForUserCompletion;
    if (range.location==NSNotFound) return;
    NSInteger index=0;
    NSArray *words=[self completionsForPartialWordRange:range indexOfSelectedItem:&index];
    if (index<0 || (NSUInteger)index>=words.count) return;
    NSString *candidate=words[index], *text=self.string;
    if (NSMaxRange(range)>text.length || ![candidate isKindOfClass:NSString.class]) return;
    NSString *prefix=[text substringWithRange:range];
    if (candidate.length<=prefix.length || ![candidate hasPrefix:prefix]) return;
    NSString *suffix=[candidate substringFromIndex:prefix.length];
    NSRange insertion=NSMakeRange(NSMaxRange(range),0);
    [_storage replaceCharactersInRange:insertion withAttributedString:[self mineInsertion:suffix]];
    self.selectedRange=NSMakeRange(insertion.location,suffix.length);
    [self mineChanged];
}
- (void)insertText:(id)input {
    return [self insertText:input replacementRange:noMark()];
}
- (void)insertText:(id)input replacementRange:(NSRange)r {
    if (!self.editable)
        return;
    r = [self mineReplacement:r];
    NSAttributedString *insert = [self mineInsertion:input];
    [self mineCorrectWordBeforeDelimiter:insert.string replacement:&r];
    [_storage replaceCharactersInRange:r withAttributedString:insert];
    self.selectedRange = NSMakeRange(r.location + insert.length, 0);
    _marked = noMark();
    [self mineChanged];
    if (_automaticTextCompletionEnabled && insert.length) [self complete:self];
}
- (void)setMarkedText:(id)input selectedRange:(NSRange)sel replacementRange:(NSRange)r {
    if (!self.editable)
        return;
    r = [self mineReplacement:r];
    NSAttributedString *insert = [self mineInsertion:input];
    mineCheckRange(sel, insert.length);
    [_storage replaceCharactersInRange:r withAttributedString:insert];
    _marked = NSMakeRange(r.location, insert.length);
    self.selectedRange = NSMakeRange(r.location + sel.location, sel.length);
    [self mineChanged];
}
- (void)deleteBackward:(id)s {
    if (!self.editable)
        return;
    NSRange r = _selection;
    if (!r.length) {
        if (!r.location)
            return;
        r = [self.string rangeOfComposedCharacterSequenceAtIndex:r.location - 1];
    }
    [self insertText:@"" replacementRange:r];
}
- (void)deleteForward:(id)s {
    if (!self.editable)
        return;
    NSRange r = _selection;
    if (!r.length) {
        if (r.location >= _storage.length)
            return;
        r = [self.string rangeOfComposedCharacterSequenceAtIndex:r.location];
    }
    [self insertText:@"" replacementRange:r];
}
- (void)mineMove:(BOOL)right extend:(BOOL)extend {
    if (!self.selectable)
        return;
    NSUInteger cursor = NSMaxRange(_selection);
    if (_selection.length && _anchor == cursor)
        cursor = _selection.location;
    if (!extend && _selection.length)
        cursor = right ? NSMaxRange(_selection) : _selection.location;
    else if (right && cursor < _storage.length)
        cursor = NSMaxRange([self.string rangeOfComposedCharacterSequenceAtIndex:cursor]);
    else if (!right && cursor > 0)
        cursor = [self.string rangeOfComposedCharacterSequenceAtIndex:cursor - 1].location;
    if (extend) {
        NSUInteger start = cursor < _anchor ? cursor : _anchor;
        [super setSelectedRange:NSMakeRange(start, (cursor > _anchor ? cursor : _anchor) - start)];
    } else
        self.selectedRange = NSMakeRange(cursor, 0);
}
- (void)moveLeft:(id)s {
    [self mineMove:NO extend:NO];
}
- (void)moveRight:(id)s {
    [self mineMove:YES extend:NO];
}
- (void)moveToBeginningOfDocument:(id)s {
    self.selectedRange = NSMakeRange(0, 0);
}
- (void)moveToEndOfDocument:(id)s {
    self.selectedRange = NSMakeRange(_storage.length, 0);
}
- (void)insertNewline:(id)s {
    if (_owner)
        [_owner mineSubmit:self];
    else
        [self insertText:@"\n"];
}
- (void)insertTab:(id)s {
    if (_owner)
        [_owner mineTraverse:self forward:YES];
    else
        [self insertText:@"\t"];
}
- (void)insertBacktab:(id)s {
    if (_owner)
        [_owner mineTraverse:self forward:NO];
    else
        [self insertText:@"\t"];
}
- (void)copy:(id)sender {
    if (!self.selectable || !_selection.length || [self isKindOfClass:MineSecureFieldEditor.class])
        return;
    NSString *text = [self.string substringWithRange:_selection];
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    [board clearContents];
    [board setString:text forType:NSPasteboardTypeString];
}
- (void)cut:(id)sender {
    if (!self.editable || !self.selectable || !_selection.length ||
        [self isKindOfClass:MineSecureFieldEditor.class])
        return;
    NSRange selected = _selection;
    [self copy:sender];
    [self insertText:@"" replacementRange:selected];
}
- (void)paste:(id)sender {
    if (!self.editable)
        return;
    NSString *text = [NSPasteboard.generalPasteboard stringForType:NSPasteboardTypeString];
    if (text)
        [self insertText:text];
}
- (BOOL)mineHandleTextKeyEquivalent:(NSEvent *)event {
    if (event.type != NSEventTypeKeyDown ||
        (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
                               NSEventModifierFlagOption)) != NSEventModifierFlagCommand)
        return NO;
    NSString *key = event.charactersIgnoringModifiers.lowercaseString;
    if ([key isEqual:@"a"]) [self selectAll:self];
    else if ([key isEqual:@"c"]) [self copy:self];
    else if ([key isEqual:@"x"]) [self cut:self];
    else if ([key isEqual:@"v"]) [self paste:self];
    else return NO;
    return YES;
}
- (BOOL)performKeyEquivalent:(NSEvent *)event {
    // Only the active editor owns editing shortcuts. Other visible text views
    // must let the responder's command or the application's menu handle them.
    if (self.window.firstResponder == self && !self.isHiddenOrHasHiddenAncestor &&
        [self mineHandleTextKeyEquivalent:event])
        return YES;
    return [super performKeyEquivalent:event];
}
- (void)keyDown:(NSEvent *)e {
    if (_owner && [_owner mineHandleEditingEvent:e])
        return;
    if ([self mineHandleTextKeyEquivalent:e])
        return;
    NSString *s = e.characters;
    switch (e.keyCode) {
    case 51:
        [self deleteBackward:self];
        return;
    case 117:
        [self deleteForward:self];
        return;
    case 123:
    case 124:
        [self mineMove:e.keyCode == 124 extend:(e.modifierFlags & NSEventModifierFlagShift) != 0];
        return;
    case 115:
        [self moveToBeginningOfDocument:self];
        return;
    case 119:
        [self moveToEndOfDocument:self];
        return;
    case 36:
    case 76:
        [self insertNewline:self];
        return;
    case 48:
        if(e.modifierFlags & NSEventModifierFlagShift)[self insertBacktab:self];
        else [self insertTab:self];
        return;
    }
    if (s.length && !(e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)))
        [self insertText:s];
    else
        [super keyDown:e];
}
- (NSAttributedString *)mineDisplayedRange:(NSRange)range {
    return [_storage attributedSubstringFromRange:range];
}
- (NSRange)mineNewlineInRange:(NSRange)range {
    return mineTextHardBreakInRange(self.string,range);
}
- (CGFloat)mineLineHeight {
    return [@"M" sizeWithAttributes:[self mineTextAttributes]].height;
}
- (CGFloat)mineStartX:(NSRange)r {
    CGFloat x = self.bounds.origin.x + _textContainerInset.width;
    if (self.alignment == NSTextAlignmentCenter || self.alignment == NSTextAlignmentRight) {
        CGFloat width = [[self mineDisplayedRange:r] size].width;
        CGFloat extra = self.bounds.size.width - 2 * _textContainerInset.width - width;
        if (extra > 0)
            x += self.alignment == NSTextAlignmentCenter ? extra / 2 : extra;
    }
    return x;
}
- (NSUInteger)mineLegacyIndexAtPoint:(NSPoint)p {
    NSString *s = self.string;
    CGFloat lineHeight = [self mineLineHeight];
    if (lineHeight <= 0)
        return 0;
    CGFloat row = (p.y - self.bounds.origin.y - _textContainerInset.height) / lineHeight;
    NSInteger line = row > 0 ? (NSInteger)row : 0;
    NSUInteger start = 0, stop = s.length;
    for (NSInteger i = 0; i <= line; i++) {
        NSRange nl = [self mineNewlineInRange:NSMakeRange(start, s.length-start)];
        stop = nl.location == NSNotFound ? s.length : nl.location;
        if (i == line)
            break;
        if (stop == s.length)
            return s.length;
        start = stop + 1;
    }
    NSRange r = NSMakeRange(start, stop - start);
    CGFloat x = [self mineStartX:r];
    for (NSUInteger i = start; i < stop;) {
        NSRange glyph = [s rangeOfComposedCharacterSequenceAtIndex:i];
        CGFloat next =
            [[self mineDisplayedRange:NSMakeRange(start, NSMaxRange(glyph) - start)]
                size]
                .width +
            [self mineStartX:r];
        if (p.x < (x + next) / 2)
            return i;
        x = next;
        i = NSMaxRange(glyph);
    }
    return stop;
}
- (NSUInteger)mineIndexAtPoint:(NSPoint)p {
    if (self.fieldEditor || _owner)return [self mineLegacyIndexAtPoint:p];
    NSArray *lines=[self mineVisualLines];
    MineTextViewLine *line=nil;
    CGFloat y=p.y-self.bounds.origin.y-_textContainerInset.height;
    for (MineTextViewLine *candidate in lines) {
        line=candidate;
        if (y<NSMaxY(candidate.rect))break;
    }
    if (!line || y>=NSMaxY(line.rect))return self.string.length;
    NSRange range=line.characters;CGFloat start=[self mineStartXForVisualLine:line],x=start;
    for (NSUInteger i=range.location;i<NSMaxRange(range);) {
        NSRange composed=[self.string rangeOfComposedCharacterSequenceAtIndex:i];
        NSUInteger end=NSMaxRange(composed);if(end>NSMaxRange(range))end=NSMaxRange(range);
        CGFloat next=start+[[self mineDisplayedRange:NSMakeRange(range.location,end-range.location)]size].width;
        if(p.x<(x+next)/2)return i;
        x=next;i=end;
    }
    return NSMaxRange(range);
}
- (void)mouseDown:(NSEvent *)e {
    if (!self.selectable)
        return;
    [self.window makeFirstResponder:self];
    NSUInteger i = [self mineIndexAtPoint:[self convertPoint:e.locationInWindow fromView:nil]];
    self.selectedRange = NSMakeRange(i, 0);
    _dragging = YES;
}
- (void)mouseDragged:(NSEvent *)e {
    if (!_dragging)
        return;
    NSUInteger i = [self mineIndexAtPoint:[self convertPoint:e.locationInWindow fromView:nil]],
               lo = i < _anchor ? i : _anchor;
    [super setSelectedRange:NSMakeRange(lo, (i > _anchor ? i : _anchor) - lo)];
}
- (void)mouseUp:(NSEvent *)e {
    _dragging = NO;
}
- (void)mineDrawLegacyInRect:(NSRect)r {
    if (self.drawsBackground) {
        [self.backgroundColor setFill];
        NSRectFill(self.bounds);
    }
    NSString *s = self.string;
    NSUInteger start = 0;
    CGFloat y = self.bounds.origin.y + _textContainerInset.height,
            lineHeight = [self mineLineHeight];
    for (;;) {
        NSRange newline = [self mineNewlineInRange:NSMakeRange(start, s.length-start)];
        NSUInteger end = newline.location == NSNotFound ? s.length : newline.location;
        NSRange line = NSMakeRange(start, end - start);
        CGFloat x = [self mineStartX:line];
        NSRange selected = NSIntersectionRange(line, _selection);
        if (selected.length) {
            CGFloat left =
                [[self mineDisplayedRange:NSMakeRange(start, selected.location -
                                                                               start)] size]
                    .width;
            CGFloat width = [[self mineDisplayedRange:selected] size].width;
            [[NSColor colorWithSRGBRed:.62 green:.79 blue:1 alpha:1] setFill];
            NSRectFill(NSMakeRect(x + left, y, width, lineHeight));
        }
        [[self mineDisplayedRange:line] drawAtPoint:NSMakePoint(x, y)];
        if (self.window.firstResponder == self && !_selection.length &&
            _selection.location >= start && _selection.location <= end) {
            CGFloat off =
                [[self mineDisplayedRange:NSMakeRange(start, _selection.location -
                                                                               start)] size]
                    .width;
            [self.textColor setFill];
            NSRectFill(NSMakeRect(x + off, y, 1, lineHeight));
        }
        if (newline.location == NSNotFound)
            break;
        start = end + 1;
        y += lineHeight;
    }
}
- (void)drawRect:(NSRect)r {
    if (self.fieldEditor || _owner) { [self mineDrawLegacyInRect:r];return; }
    if (self.drawsBackground) { [self.backgroundColor setFill];NSRectFill(self.bounds); }
    NSArray *lines=[self mineVisualLines];
    for (NSUInteger i=0;i<lines.count;i++) {
        MineTextViewLine *line=lines[i];NSRange range=line.characters;
        CGFloat y=self.bounds.origin.y+_textContainerInset.height+line.rect.origin.y;
        CGFloat x=[self mineStartXForVisualLine:line];
        NSRect rect=NSMakeRect(self.bounds.origin.x,y,self.bounds.size.width,line.rect.size.height);
        if (NSIsEmptyRect(NSIntersectionRect(rect,r)))continue;
        NSRange selected=NSIntersectionRange(range,_selection);
        if (selected.length) {
            CGFloat left=[[self mineDisplayedRange:NSMakeRange(range.location,selected.location-range.location)]size].width;
            CGFloat width=[[self mineDisplayedRange:selected]size].width;
            [[NSColor colorWithSRGBRed:.62 green:.79 blue:1 alpha:1]setFill];
            NSRectFill(NSMakeRect(x+left,y,width,line.rect.size.height));
        }
        [[self mineDisplayedRange:range]drawAtPoint:NSMakePoint(x,y)];
        BOOL nextStartsHere=i+1<lines.count && ((MineTextViewLine *)lines[i+1]).characters.location==NSMaxRange(range);
        if (self.window.firstResponder==self && !_selection.length && _selection.location>=range.location &&
            (_selection.location<NSMaxRange(range) || (_selection.location==NSMaxRange(range)&&!nextStartsHere))) {
            CGFloat off=[[self mineDisplayedRange:NSMakeRange(range.location,_selection.location-range.location)]size].width;
            [self.textColor setFill];NSRectFill(NSMakeRect(x+off,y,1,line.rect.size.height));
        }
    }
}
- (void)dealloc {
    _textContainer.textView=nil;
    [_textContainer release];[_layoutManager release];
    [_typingAttributes release];
    [super dealloc];
}
@end
