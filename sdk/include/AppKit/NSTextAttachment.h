/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSControl.h>
#import <Foundation/NSFileWrapper.h>
@class NSImage, NSLayoutManager, NSTextContainer;

enum { NSAttachmentCharacter = 0xfffc };
FOUNDATION_EXPORT NSString *const NSAttachmentAttributeName;

@class NSTextAttachment;
@protocol NSTextAttachmentCell <NSObject>
@property(assign) NSTextAttachment *attachment;
@property(readonly) NSSize cellSize;
- (NSPoint)cellBaselineOffset;
- (NSRect)cellFrameForTextContainer:(NSTextContainer *)container proposedLineFragment:(NSRect)fragment
                       glyphPosition:(NSPoint)position characterIndex:(NSUInteger)index;
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view;
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view characterIndex:(NSUInteger)index;
- (void)drawWithFrame:(NSRect)frame inView:(NSView *)view characterIndex:(NSUInteger)index
        layoutManager:(NSLayoutManager *)layoutManager;
- (BOOL)wantsToTrackMouse;
- (BOOL)wantsToTrackMouseForEvent:(NSEvent *)event inRect:(NSRect)rect ofView:(NSView *)view
                 atCharacterIndex:(NSUInteger)index;
- (BOOL)trackMouse:(NSEvent *)event inRect:(NSRect)rect ofView:(NSView *)view
  atCharacterIndex:(NSUInteger)index untilMouseUp:(BOOL)untilMouseUp;
@end

@interface NSTextAttachment : NSObject <NSSecureCoding>
- (instancetype)initWithFileWrapper:(NSFileWrapper *)wrapper;
- (instancetype)initWithData:(NSData *)contents ofType:(NSString *)type;
@property(nonatomic, retain) NSFileWrapper *fileWrapper;
@property(nonatomic, retain) id<NSTextAttachmentCell> attachmentCell;
@property(nonatomic, copy) NSData *contents;
@property(nonatomic, copy) NSString *fileType;
@property(nonatomic, retain) NSImage *image;
@property(nonatomic) NSRect bounds;
@property(nonatomic) CGFloat lineLayoutPadding;
@end

@interface NSTextAttachmentCell : NSCell <NSTextAttachmentCell>
@end

@interface NSAttributedString (NSTextAttachment)
+ (instancetype)attributedStringWithAttachment:(NSTextAttachment *)attachment;
@property(readonly) BOOL containsAttachments;
@end
