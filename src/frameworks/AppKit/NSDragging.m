/* SPDX-License-Identifier: MIT -- AppKit drag items and local drag sessions. */
#include <stdio.h>
#include <stdlib.h>
#import "AppKitPrivate.h"
#import <AppKit/NSDragging.h>
#import <Foundation/Foundation.h>
#import <CoreServices/UTType.h>

NSDraggingImageComponentKey const NSDraggingImageComponentIconKey=@"icon";
NSDraggingImageComponentKey const NSDraggingImageComponentLabelKey=@"label";

@interface NSObject (MineLegacyDraggingSource)
- (NSDragOperation)draggingSourceOperationMaskForLocal:(BOOL)local;
- (void)draggedImage:(NSImage *)image beganAt:(NSPoint)point;
- (void)draggedImage:(NSImage *)image movedTo:(NSPoint)point;
- (void)draggedImage:(NSImage *)image endedAt:(NSPoint)point operation:(NSDragOperation)operation;
- (void)draggedImage:(NSImage *)image endedAt:(NSPoint)point deposited:(BOOL)deposited;
@end
@interface NSWindow (MineDraggingCapture)
- (void)mineClearLeftMouseCapture;
@end

@interface MineDragPreviewWindow : NSWindow
@end
@implementation MineDragPreviewWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

/* ----- NSDraggingItem ----- */
@implementation NSDraggingImageComponent
+ (NSDraggingImageComponent *)draggingImageComponentWithKey:(NSString *)key
                                                contentsRect:(CGRect)contentsRect
                                                    contents:(NSImage *)contents {
    NSDraggingImageComponent *component = [self new];
    component.key = key;
    component.contentsRect = contentsRect;
    component.contents = contents;
    return [component autorelease];
}
@end

@implementation NSDraggingItem {
    id _pasteboardWriter;
    NSMutableArray *_imageComponents;
    CGRect _draggingFrame;
}
- (instancetype)initWithPasteboardWriter:(id)pasteboardWriter {
    if ((self = [super init])) {
        _pasteboardWriter = [pasteboardWriter retain];
        _imageComponents = [NSMutableArray new];
    }
    return self;
}
- (void)dealloc {
    [_pasteboardWriter release];
    [_imageComponents release];
    [super dealloc];
}
- (id)pasteboardWriter { return _pasteboardWriter; }
- (void)setDraggingFrame:(CGRect)frame contents:(NSImage *)image {
    _draggingFrame = frame;
    [self setImageComponents:image?@[[NSDraggingImageComponent draggingImageComponentWithKey:NSDraggingImageComponentIconKey
                                                                           contentsRect:(CGRect){0, 0, frame.size.width, frame.size.height}
                                                                                contents:image]]:@[]];
}
- (NSArray *)imageComponents { return [[_imageComponents copy]autorelease]; }
- (void)setImageComponents:(NSArray *)components {
    [_imageComponents release];
    _imageComponents = [components mutableCopy];
}
@end

@interface NSDraggingSession () {
    NSWindow *_sourceWindow,*_draggingDestinationWindow;
    NSWindow *_previewWindow,*_previewHost;
    NSPasteboard *_draggingPasteboard;
    id _draggingSource;
    NSImage *_draggedImage;
    NSView<NSDraggingDestination> *_destination;
    NSPoint _draggingLocation,_screenLocation;
    NSSize _previewOffset;
    NSDragOperation _draggingSourceOperationMask,_operation;
    NSInteger _draggingSequenceNumber;
    uint32_t _behaviors;
    BOOL _ownsPasteboard;
}
- (instancetype)initWithWindow:(NSWindow *)window event:(NSEvent *)event pasteboard:(NSPasteboard *)pasteboard
                        source:(id)source image:(NSImage *)image imageOrigin:(NSPoint)origin ownsPasteboard:(BOOL)owns;
- (void)mineStart;
- (void)mineUpdateWithEvent:(NSEvent *)event;
- (void)mineFinishWithDrop:(BOOL)drop;
- (BOOL)mineUsesWindow:(NSWindow *)window;
- (CGWindowID)minePreviewWindowNumber;
- (void)mineChangeBehaviors:(uint32_t)set clear:(uint32_t)clear;
- (void)mineDrawPreviewForWindow:(NSWindow *)window context:(NSGraphicsContext *)context;
@end

static NSDraggingSession *activeDrag;

@implementation NSDraggingSession
@synthesize draggingDestinationWindow=_draggingDestinationWindow,draggingPasteboard=_draggingPasteboard,
    draggingSource=_draggingSource,draggedImage=_draggedImage,draggingLocation=_draggingLocation,
    draggingSourceOperationMask=_draggingSourceOperationMask,draggingSequenceNumber=_draggingSequenceNumber;
- (instancetype)initWithWindow:(NSWindow *)window event:(NSEvent *)event pasteboard:(NSPasteboard *)pasteboard
                        source:(id)source image:(NSImage *)image imageOrigin:(NSPoint)origin ownsPasteboard:(BOOL)owns {
    if((self=[super init])) {
        static NSInteger sequence;
        _draggingSequenceNumber=sequence=sequence==NSIntegerMax?1:sequence+1;
        _sourceWindow=[window retain];
        _draggingPasteboard=[pasteboard retain];
        _draggingSource=[source retain];
        _draggedImage=[image retain];
        _draggingLocation=event.locationInWindow;
        _screenLocation=[window convertRectToScreen:(NSRect){_draggingLocation,NSZeroSize}].origin;
        _previewOffset=NSMakeSize(origin.x-_draggingLocation.x,origin.y-_draggingLocation.y);
        NSSize size=image.size;
        if (size.width>0 && size.height>0 && isfinite(size.width) && isfinite(size.height)) {
            // AppKit composites this virtual window into the participating surface.
            _previewWindow=[[MineDragPreviewWindow alloc] initWithContentRect:(NSRect){NSZeroPoint,size}
                   styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES];
            _previewWindow.releasedWhenClosed=NO;
            _previewWindow.sharingType=NSWindowSharingNone;
            _previewHost=[window retain];
            window.viewsNeedDisplay=YES;
        }
        _ownsPasteboard=owns;
        self.animatesToStartingPositionsOnCancelOrFail=YES;
    }
    return self;
}
- (void)mineStart {
    if([_draggingSource respondsToSelector:@selector(draggingSession:sourceOperationMaskForDraggingContext:)])
        _draggingSourceOperationMask=[_draggingSource draggingSession:self sourceOperationMaskForDraggingContext:NSDraggingContextWithinApplication];
    else if([_draggingSource respondsToSelector:@selector(draggingSourceOperationMaskForLocal:)])
        _draggingSourceOperationMask=[_draggingSource draggingSourceOperationMaskForLocal:YES];
    else _draggingSourceOperationMask=NSDragOperationEvery;
    if([_draggingSource respondsToSelector:@selector(draggingSession:willBeginAtPoint:)])
        [_draggingSource draggingSession:self willBeginAtPoint:_screenLocation];
    else if([_draggingSource respondsToSelector:@selector(draggedImage:beganAt:)])
        [_draggingSource draggedImage:_draggedImage beganAt:_screenLocation];
}
- (void)mineUpdateWithEvent:(NSEvent *)event {
    NSWindow *eventWindow=[NSApp windowWithWindowNumber:event.windowNumber] ?: _sourceWindow;
    _screenLocation=[eventWindow convertRectToScreen:(NSRect){event.locationInWindow,NSZeroSize}].origin;
    NSView<NSDraggingDestination> *target=nil;
    NSWindow *window=nil;
    NSPoint location=event.locationInWindow;
    NSArray *types=_draggingPasteboard.types;
    for(NSWindow *candidate in NSApp.orderedWindows) {
        if(!candidate.isVisible||!NSPointInRect(_screenLocation,candidate.frame))continue;
        location=[candidate convertRectFromScreen:(NSRect){_screenLocation,NSZeroSize}].origin;
        for(NSView *view=[candidate.contentView hitTest:location];view;view=view.superview) {
            if(![view respondsToSelector:@selector(draggingEntered:)])continue;
            for(NSString *type in view.registeredDraggedTypes) {
                for (NSString *offered in types) {
                    if ([type isEqualToString:offered] || UTTypeConformsTo((CFStringRef)offered, (CFStringRef)type)) {
                        target = (id)view;
                        break;
                    }
                }
                if (target) break;
            }
            if(target)break;
        }
        window=candidate;
        break;
    }
    if (_previewWindow) {
        _previewHost.viewsNeedDisplay=YES;
        if (_previewHost!=window) {
            [window retain];[_previewHost release];_previewHost=window;
        }
        _previewHost.viewsNeedDisplay=YES;
    }
    if(target!=_destination) {
        if([_destination respondsToSelector:@selector(draggingExited:)])[_destination draggingExited:self];
        [_destination release];_destination=[target retain];
        [_draggingDestinationWindow release];_draggingDestinationWindow=[window retain];
        _draggingLocation=location;
        _operation=[target draggingEntered:self];
    } else {
        _draggingLocation=location;
        if([target respondsToSelector:@selector(draggingUpdated:)])_operation=[target draggingUpdated:self];
    }
    _operation&=_draggingSourceOperationMask;
    if(event.type==NSEventTypeLeftMouseUp)return;
    if([_draggingSource respondsToSelector:@selector(draggingSession:movedToPoint:)])
        [_draggingSource draggingSession:self movedToPoint:_screenLocation];
    else if([_draggingSource respondsToSelector:@selector(draggedImage:movedTo:)])
        [_draggingSource draggedImage:_draggedImage movedTo:_screenLocation];
}
- (BOOL)mineUsesWindow:(NSWindow *)window {return window==_sourceWindow||window==_draggingDestinationWindow||window==_previewHost;}
- (CGWindowID)minePreviewWindowNumber { return (CGWindowID)_previewWindow.windowNumber; }
- (void)mineChangeBehaviors:(uint32_t)set clear:(uint32_t)clear {
    _behaviors=(_behaviors|set)&~clear;
    _previewHost.viewsNeedDisplay=YES;
}
- (void)mineDrawPreviewForWindow:(NSWindow *)window context:(NSGraphicsContext *)context {
    if (!_previewWindow || window!=_previewHost || (_behaviors & 4) || _previewWindow.alphaValue<=0) return;
    NSRect screenFrame={NSMakePoint(_screenLocation.x+_previewOffset.width,_screenLocation.y+_previewOffset.height),
                        _draggedImage.size};
    NSRect local=[window convertRectFromScreen:screenFrame];
    [context saveGraphicsState];
    @try {
        [context mineSetView:nil];
        [_draggedImage drawInRect:local fromRect:NSZeroRect operation:NSCompositeSourceOver
                        fraction:_previewWindow.alphaValue respectFlipped:YES hints:nil];
    } @finally { [context restoreGraphicsState]; }
}
- (void)mineFinishWithDrop:(BOOL)drop {
    _previewHost.viewsNeedDisplay=YES;
    [_sourceWindow mineClearLeftMouseCapture];
    NSDragOperation operation=NSDragOperationNone;
    if(drop&&_operation&&[_destination respondsToSelector:@selector(performDragOperation:)]&&
       (![_destination respondsToSelector:@selector(prepareForDragOperation:)]||[_destination prepareForDragOperation:self])&&
       [_destination performDragOperation:self]) {
        operation=_operation;
        if([_destination respondsToSelector:@selector(concludeDragOperation:)])[_destination concludeDragOperation:self];
    } else if([_destination respondsToSelector:@selector(draggingExited:)])[_destination draggingExited:self];
    if([_draggingSource respondsToSelector:@selector(draggingSession:endedAtPoint:operation:)])
        [_draggingSource draggingSession:self endedAtPoint:_screenLocation operation:operation];
    else if([_draggingSource respondsToSelector:@selector(draggedImage:endedAt:operation:)])
        [_draggingSource draggedImage:_draggedImage endedAt:_screenLocation operation:operation];
    else if([_draggingSource respondsToSelector:@selector(draggedImage:endedAt:deposited:)])
        [_draggingSource draggedImage:_draggedImage endedAt:_screenLocation deposited:operation!=NSDragOperationNone];
}
- (void)dealloc {
    if(_ownsPasteboard)[_draggingPasteboard releaseGlobally];
    [_sourceWindow release];[_draggingDestinationWindow release];[_destination release];
    [_previewWindow release];[_previewHost release];
    [_draggingPasteboard release];[_draggingSource release];[_draggedImage release];
    [super dealloc];
}
@end

@interface NSApplication (MineLegacyDragBridge)
+ (CGWindowID)mineDragWindowForSequence:(NSUInteger)sequence;
+ (int32_t)mineChangeDragBehaviorsForSequence:(NSUInteger)sequence set:(uint32_t)set clear:(uint32_t)clear;
+ (CGError)mineSetQuartzWindow:(CGWindowID)number alpha:(float)alpha;
@end
@implementation NSApplication (MineLegacyDragBridge)
- (uint32_t)contextID { return 0; }
+ (CGWindowID)mineDragWindowForSequence:(NSUInteger)sequence {
    if (!NSThread.isMainThread || !activeDrag || sequence!=(NSUInteger)activeDrag.draggingSequenceNumber) return 0;
    return [activeDrag minePreviewWindowNumber];
}
+ (int32_t)mineChangeDragBehaviorsForSequence:(NSUInteger)sequence set:(uint32_t)set clear:(uint32_t)clear {
    if (!NSThread.isMainThread || !activeDrag || sequence!=(NSUInteger)activeDrag.draggingSequenceNumber) return -50;
    if ((set|clear) & ~4U) return -4;
    [activeDrag mineChangeBehaviors:set clear:clear];
    return 0;
}
+ (CGError)mineSetQuartzWindow:(CGWindowID)number alpha:(float)alpha {
    if (!NSThread.isMainThread) return kCGErrorCannotComplete;
    NSWindow *window=[NSApp windowWithWindowNumber:number];
    if (!window) return kCGErrorIllegalArgument;
    window.alphaValue=alpha;
    if (number==[activeDrag minePreviewWindowNumber]) [activeDrag mineChangeBehaviors:0 clear:0];
    return kCGErrorSuccess;
}
@end

void mineDrawActiveDragPreview(NSWindow *window,NSGraphicsContext *context) {
    [activeDrag mineDrawPreviewForWindow:window context:context];
}

static void finishDrag(BOOL drop) {
    NSDraggingSession *session=activeDrag;
    if (getenv("MINE_TRACE_DRAG"))
        fprintf(stderr, "mine: drag finish drop=%d\n", drop);
    activeDrag=nil;
    @try{[session mineFinishWithDrop:drop];}
    @finally{[session release];}
}

BOOL mineDraggingHandleEvent(NSEvent *event) {
    if(!activeDrag)return NO;
    NSDraggingSession *session=[[activeDrag retain]autorelease];
    switch(event.type) {
    case NSEventTypeLeftMouseDragged:
    case NSEventTypeMouseMoved:
        [session mineUpdateWithEvent:event];
        return YES;
    case NSEventTypeLeftMouseUp:
        [session mineUpdateWithEvent:event];
        if(activeDrag==session) {
            if (getenv("MINE_TRACE_DRAG"))
                fprintf(stderr, "mine: drag up at %.1f,%.1f\n", event.locationInWindow.x,
                        event.locationInWindow.y);
            finishDrag(YES);
        }
        return YES;
    case NSEventTypeKeyDown:
        if(event.keyCode==53){finishDrag(NO);return YES;}
        return NO;
    default:
        return NO;
    }
}

void mineDraggingWindowClosed(NSWindow *window) {
    if([activeDrag mineUsesWindow:window])finishDrag(NO);
}

static NSDraggingSession *beginDrag(NSWindow *window,NSEvent *event,NSPasteboard *board,id source,
                                    NSImage *image,NSPoint imageOrigin,BOOL owns,BOOL animate) {
    if(activeDrag||!window||!event||!board||!source||!NSThread.isMainThread)return nil;
    NSDraggingSession *session=[[NSDraggingSession alloc]initWithWindow:window event:event pasteboard:board
                                               source:source image:image imageOrigin:imageOrigin ownsPasteboard:owns];
    session.animatesToStartingPositionsOnCancelOrFail=animate;
    if (getenv("MINE_TRACE_DRAG"))
        fprintf(stderr, "mine: drag start types=%s\n",
                [[board.types componentsJoinedByString:@","] UTF8String]);
    activeDrag=[session retain];
    @try{[session mineStart];}
    @catch(id exception){if(activeDrag==session){[activeDrag release];activeDrag=nil;}[session release];@throw;}
    return [session autorelease];
}

@implementation NSWindow (NSDragging)
- (void)dragImage:(NSImage *)image at:(NSPoint)point offset:(NSSize)offset event:(NSEvent *)event
      pasteboard:(NSPasteboard *)pasteboard source:(id)source slideBack:(BOOL)slideBack {
    NSPoint imageOrigin=NSMakePoint(point.x+offset.width,point.y+offset.height);
    NSDraggingSession *session=beginDrag(self,event,pasteboard,source,image,imageOrigin,NO,slideBack);
    while(session&&activeDrag==session&&self.isVisible) {
        NSEvent *next=[NSApp nextEventMatchingMask:NSEventMaskAny untilDate:NSDate.distantFuture
                                           inMode:NSEventTrackingRunLoopMode dequeue:YES];
        if(!next)break;
        [NSApp sendEvent:next];
    }
    if(session&&activeDrag==session)finishDrag(NO);
}
@end

@implementation NSView (NSDragging)
- (void)dragImage:(NSImage *)image at:(NSPoint)point offset:(NSSize)offset event:(NSEvent *)event
      pasteboard:(NSPasteboard *)pasteboard source:(id)source slideBack:(BOOL)slideBack {
    [self.window dragImage:image at:[self convertPoint:point toView:nil] offset:offset event:event
                pasteboard:pasteboard source:source slideBack:slideBack];
}
- (NSDraggingSession *)beginDraggingSessionWithItems:(NSArray<NSDraggingItem *> *)items event:(NSEvent *)event source:(id<NSDraggingSource>)source {
    if(!items.count)return nil;
    NSPasteboard *board=[NSPasteboard pasteboardWithUniqueName];
    NSMutableArray *writers=[NSMutableArray arrayWithCapacity:items.count];
    for(NSDraggingItem *item in items)if(item.pasteboardWriter)[writers addObject:item.pasteboardWriter];
    NSDraggingSession *session=nil;
    if(writers.count&&[board writeObjects:writers]) {
        NSDraggingItem *item=items.firstObject;
        NSDraggingImageComponent *component=item.imageComponents.firstObject;
        NSPoint origin=NSMakePoint(item.draggingFrame.origin.x+component.contentsRect.origin.x,
                                   item.draggingFrame.origin.y+component.contentsRect.origin.y);
        session=beginDrag(self.window,event,board,source,component.contents,[self convertPoint:origin toView:nil],YES,YES);
    }
    if(!session)[board releaseGlobally];
    return session;
}
@end
