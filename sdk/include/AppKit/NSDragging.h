/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <AppKit/NSWindow.h>
@class NSImage, NSView, NSWindow, NSPasteboard, NSDraggingSession;

typedef NSUInteger NSDragOperation;
enum { NSDragOperationNone=0, NSDragOperationCopy=1, NSDragOperationLink=2,
       NSDragOperationGeneric=4, NSDragOperationPrivate=8, NSDragOperationMove=16,
       NSDragOperationDelete=32, NSDragOperationEvery=~(NSUInteger)0 };
typedef NSInteger NSDraggingContext;
enum { NSDraggingContextOutsideApplication=0, NSDraggingContextWithinApplication=1 };

@protocol NSDraggingInfo <NSObject>
@property(readonly) NSWindow *draggingDestinationWindow;
@property(readonly) NSDragOperation draggingSourceOperationMask;
@property(readonly) NSPoint draggingLocation;
@property(readonly) NSPasteboard *draggingPasteboard;
@property(readonly) id draggingSource;
@property(readonly) NSInteger draggingSequenceNumber;
@property(readonly) NSImage *draggedImage;
@end

@protocol NSDraggingSource <NSObject>
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context;
@optional
- (void)draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)point;
- (void)draggingSession:(NSDraggingSession *)session movedToPoint:(NSPoint)point;
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation;
@end

@protocol NSDraggingDestination <NSObject>
@optional
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender;
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender;
- (void)draggingExited:(id<NSDraggingInfo>)sender;
- (BOOL)prepareForDragOperation:(id<NSDraggingInfo>)sender;
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender;
- (void)concludeDragOperation:(id<NSDraggingInfo>)sender;
@end

@interface NSDraggingSession : NSObject <NSDraggingInfo>
@property BOOL animatesToStartingPositionsOnCancelOrFail;
@property(readonly) NSPoint draggingLocation;
@property(readonly) NSPasteboard *draggingPasteboard;
@property(readonly) NSInteger draggingSequenceNumber;
@end

typedef NSString *NSDraggingImageComponentKey;
FOUNDATION_EXPORT NSDraggingImageComponentKey const NSDraggingImageComponentIconKey;
FOUNDATION_EXPORT NSDraggingImageComponentKey const NSDraggingImageComponentLabelKey;

@interface NSDraggingImageComponent : NSObject
+ (NSDraggingImageComponent *)draggingImageComponentWithKey:(NSString *)key
                                                contentsRect:(CGRect)contentsRect
                                                    contents:(NSImage *)contents;
@property (nonatomic, copy) NSString *key;
@property (nonatomic, assign) CGRect contentsRect;
@property (nonatomic, strong) NSImage *contents;
@end

@interface NSDraggingItem : NSObject
- (instancetype)initWithPasteboardWriter:(id)pasteboardWriter;
@property (nonatomic, readonly) id pasteboardWriter;
@property (nonatomic, assign) CGRect draggingFrame;
- (void)setDraggingFrame:(CGRect)frame contents:(NSImage *)image;
@property (nonatomic, copy) NSArray *imageComponents;
- (void)setImageComponents:(NSArray *)components;
@end

@interface NSView (NSDragging)
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event
                                             source:(id<NSDraggingSource>)source;
- (void)dragImage:(NSImage *)image at:(NSPoint)point offset:(NSSize)offset event:(NSEvent *)event
      pasteboard:(NSPasteboard *)pasteboard source:(id)source slideBack:(BOOL)slideBack;
@end

@interface NSWindow (NSDragging)
- (void)dragImage:(NSImage *)image at:(NSPoint)point offset:(NSSize)offset event:(NSEvent *)event
      pasteboard:(NSPasteboard *)pasteboard source:(id)source slideBack:(BOOL)slideBack;
@end
