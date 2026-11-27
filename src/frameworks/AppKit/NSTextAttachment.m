/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <AppKit/NSTextAlternatives.h>
#import <AppKit/NSTextAttachment.h>
#include <math.h>

NSString *const NSAttachmentAttributeName = @"NSAttachment";
NSString *const NSTextAlternativesAttributeName = @"NSTextAlternatives";
NSString *const NSTextAlternativesSelectedAlternativeStringNotification = @"NSTextAlternativesSelectedAlternativeStringNotification";

@implementation NSTextAttachment {
    NSData *_contents;
    NSFileWrapper *_fileWrapper;
    NSImage *_image;
    BOOL _triedImage;
}

- (instancetype)init { return [self initWithData:nil ofType:nil]; }

- (instancetype)initWithData:(NSData *)contents ofType:(NSString *)type {
    if ((self = [super init])) {
        _contents = [contents copy];
        _fileType = [type copy];
        self.attachmentCell = [[[NSTextAttachmentCell alloc] initImageCell:nil] autorelease];
    }
    return self;
}

- (instancetype)initWithFileWrapper:(NSFileWrapper *)wrapper {
    if ((self = [self initWithData:nil ofType:nil])) self.fileWrapper = wrapper;
    return self;
}

- (void)setAttachmentCell:(id<NSTextAttachmentCell>)cell {
    if (_attachmentCell == cell) return;
    [cell retain];
    if (_attachmentCell.attachment == self) _attachmentCell.attachment = nil;
    [_attachmentCell release];
    _attachmentCell = cell;
    _attachmentCell.attachment = self;
}

- (NSData *)contents { return _contents ?: _fileWrapper.regularFileContents; }
- (void)setContents:(NSData *)data {
    NSData *copy = [data copy];
    [_contents release];
    _contents = copy;
    self.image = nil;
}

- (NSFileWrapper *)fileWrapper { return _fileWrapper; }
- (void)setFileWrapper:(NSFileWrapper *)wrapper {
    [wrapper retain];
    [_fileWrapper release];
    _fileWrapper = wrapper;
    [_contents release]; _contents = nil;
    self.image = nil;
}

- (NSImage *)image {
    if (!_triedImage && !_image) {
        _triedImage = YES;
        NSData *data = self.contents;
        if (data) _image = [[NSImage alloc] initWithData:data];
    }
    return _image;
}

- (void)setImage:(NSImage *)image {
    [image retain];
    [_image release];
    _image = image;
    _triedImage = image != nil;
}

+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    if ((self = [self initWithData:[coder decodeObjectOfClass:NSData.class forKey:@"NSContents"]
                            ofType:[coder decodeObjectOfClass:NSString.class forKey:@"NSFileType"]])) {
        NSFileWrapper *wrapper = [coder decodeObjectOfClass:NSFileWrapper.class forKey:@"NSFileWrapper"];
        if (wrapper) self.fileWrapper = wrapper;
        NSData *image = [coder decodeObjectOfClass:NSData.class forKey:@"NSImageData"];
        if (image) self.image = [[[NSImage alloc] initWithData:image] autorelease];
        self.bounds = [coder decodeRectForKey:@"NSBounds"];
        self.lineLayoutPadding = [coder decodeDoubleForKey:@"NSLineLayoutPadding"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) mineRaise(NSInvalidArchiveOperationException,@"Text attachments require a keyed coder");
    [coder encodeObject:_contents forKey:@"NSContents"];
    [coder encodeObject:_fileWrapper forKey:@"NSFileWrapper"];
    [coder encodeObject:_fileType forKey:@"NSFileType"];
    if (_image && !_contents && !_fileWrapper) [coder encodeObject:_image.TIFFRepresentation forKey:@"NSImageData"];
    [coder encodeRect:_bounds forKey:@"NSBounds"];
    [coder encodeDouble:_lineLayoutPadding forKey:@"NSLineLayoutPadding"];
}

- (void)dealloc {
    self.attachmentCell = nil;
    [_contents release]; [_fileType release]; [_fileWrapper release]; [_image release];
    [super dealloc];
}
@end

@implementation NSTextAttachmentCell {
    __weak NSTextAttachment *_attachment;
}
- (NSTextAttachment *)attachment { return _attachment; }
- (void)setAttachment:(NSTextAttachment *)attachment { _attachment = attachment; }
- (NSImage *)image { return [super image] ?: self.attachment.image; }
- (NSSize)cellSize {
    NSSize size = self.attachment.bounds.size;
    if (size.width <= 0 || size.height <= 0) size = [(NSImage *)[self image] size];
    if (!isfinite(size.width) || !isfinite(size.height) || size.width < 0 || size.height < 0) return NSZeroSize;
    return size;
}
- (NSSize)cellSizeForBounds:(NSRect)bounds { return self.cellSize; }
- (NSPoint)cellBaselineOffset { return self.attachment.bounds.origin; }
- (NSRect)cellFrameForTextContainer:(NSTextContainer *)container proposedLineFragment:(NSRect)fragment
                       glyphPosition:(NSPoint)position characterIndex:(NSUInteger)index {
    NSPoint offset = self.cellBaselineOffset;
    NSSize size = self.cellSize;
    return NSMakeRect(position.x + offset.x,position.y - offset.y - size.height,size.width,size.height);
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view {
    [self.image drawInRect:frame fromRect:NSZeroRect operation:NSCompositeSourceOver fraction:1
           respectFlipped:YES hints:nil];
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view characterIndex:(NSUInteger)index {
    [self drawWithFrame:frame inView:view];
}
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view characterIndex:(NSUInteger)index
        layoutManager:(NSLayoutManager *)layoutManager {
    [self drawWithFrame:frame inView:view characterIndex:index];
}
- (BOOL)wantsToTrackMouse { return NO; }
- (BOOL)wantsToTrackMouseForEvent:(NSEvent *)event inRect:(NSRect)rect ofView:(NSView *)view
                 atCharacterIndex:(NSUInteger)index {
    return self.wantsToTrackMouse && NSPointInRect([view convertPoint:event.locationInWindow fromView:nil],rect);
}
- (BOOL)trackMouse:(NSEvent *)event inRect:(NSRect)rect ofView:(NSView *)view
  atCharacterIndex:(NSUInteger)index untilMouseUp:(BOOL)untilMouseUp {
    return NO; // The standard image cell has no mouse action. Subclasses can supply tracking.
}
@end

@implementation NSAttributedString (NSTextAttachment)
+ (instancetype)attributedStringWithAttachment:(NSTextAttachment *)attachment {
    if (!attachment) mineRaise(NSInvalidArgumentException,@"An attributed attachment needs an NSTextAttachment");
    return [[[self alloc] initWithString:@"\ufffc" attributes:@{NSAttachmentAttributeName:attachment}] autorelease];
}
- (BOOL)containsAttachments {
    if (!self.length) return NO;
    __block BOOL result = NO;
    [self enumerateAttribute:NSAttachmentAttributeName inRange:NSMakeRange(0,self.length) options:0
                   usingBlock:^(id value, NSRange range, BOOL *stop) {
        if (value && [self.string rangeOfString:@"\ufffc" options:0 range:range].location != NSNotFound)
            *stop = result = YES;
    }];
    return result;
}
@end

@implementation NSTextAlternatives
- (instancetype)initWithPrimaryString:(NSString *)primary alternativeStrings:(NSArray *)alternatives {
    if (![primary isKindOfClass:NSString.class] || ![alternatives isKindOfClass:NSArray.class]) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _primaryString = [primary copy];
        NSMutableArray *copy = [NSMutableArray arrayWithCapacity:alternatives.count];
        for (id value in alternatives) {
            if (![value isKindOfClass:NSString.class]) { [self release]; return nil; }
            [copy addObject:[[value copy] autorelease]];
        }
        _alternativeStrings = [copy copy];
    }
    return self;
}
- (void)noteSelectedAlternativeString:(NSString *)alternative {
    if (![_alternativeStrings containsObject:alternative]) return;
    [NSNotificationCenter.defaultCenter postNotificationName:NSTextAlternativesSelectedAlternativeStringNotification
                                                       object:self userInfo:@{@"NSAlternativeString":alternative}];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) { [self release]; return nil; }
    NSSet *classes = [NSSet setWithArray:@[NSArray.class,NSString.class]];
    return [self initWithPrimaryString:[coder decodeObjectOfClass:NSString.class forKey:@"NSPrimaryString"]
                    alternativeStrings:[coder decodeObjectOfClasses:classes forKey:@"NSAlternativeStrings"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if (!coder.allowsKeyedCoding) mineRaise(NSInvalidArchiveOperationException,@"Text alternatives require a keyed coder");
    [coder encodeObject:_primaryString forKey:@"NSPrimaryString"];
    [coder encodeObject:_alternativeStrings forKey:@"NSAlternativeStrings"];
}
- (void)dealloc { [_primaryString release]; [_alternativeStrings release]; [super dealloc]; }
@end
