/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#include <math.h>
#include <dispatch/dispatch.h>

NSNotificationName const NSAnimationProgressMarkNotification=@"NSAnimationProgressMarkNotification";
NSString *const NSAnimationProgressMark=@"NSAnimationProgressMark";
static NSString *const blockingMode=@"NSAnimationBlockingRunLoopMode";
static float progressValue(float value) {
    if (!isfinite(value)) mineRaise(NSInvalidArgumentException,@"Invalid animation progress");
    return value<0 ? 0 : value>1 ? 1 : value;
}
@interface NSAnimation (MineAnimation)
- (void)minePrepare;
- (void)mineApplyProgress;
- (void)mineFinishEffects:(BOOL)completed;
@end

@interface MineDisappearingView : NSView
@property(nonatomic) CGFloat progress;
@end
@implementation MineDisappearingView
- (void)setProgress:(CGFloat)progress { _progress = progress; self.needsDisplay = YES; }
- (void)drawRect:(NSRect)dirty {
    NSRect bounds = self.bounds;
    CGFloat side = fmin(bounds.size.width,bounds.size.height);
    const CGFloat pi = 3.14159265358979323846;
    CGFloat alpha = (1-_progress)*(1-_progress);
    for (NSUInteger i=0; i<7; ++i) {
        CGFloat angle = 2*pi*i/7;
        CGFloat orbit = side*(.09 + .27*_progress);
        CGFloat radius = side*(.09 + .09*_progress)*(i%2 ? 1.0 : .8);
        NSPoint center = NSMakePoint(NSMidX(bounds)+cos(angle)*orbit,NSMidY(bounds)+sin(angle)*orbit);
        [[NSColor colorWithCalibratedWhite:.58+.07*(i%3) alpha:.8*alpha] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x-radius,center.y-radius,2*radius,2*radius)] fill];
    }
}
@end

@interface MineDisappearingWindow : NSPanel
@property(nonatomic, retain) NSWindow *parent;
@property(nonatomic) struct mine_window_popup_options popup;
@end
@implementation MineDisappearingWindow
- (int)mineOpenHostWindow { return mine_window_popup_open(self.windowNumber,_parent.windowNumber,&_popup); }
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
- (void)dealloc { [_parent release]; [super dealloc]; }
@end

@interface MineDisappearingAnimation : NSAnimation
@property(nonatomic, retain) MineDisappearingWindow *window;
@property(nonatomic, retain) id completionDelegate;
@property(nonatomic) SEL completionSelector;
@property(nonatomic) void *context;
@end
@implementation MineDisappearingAnimation
- (void)mineApplyProgress {
    [(MineDisappearingView *)_window.contentView setProgress:self.currentProgress];
    [_window displayIfNeeded];
}
- (void)mineFinishEffects:(BOOL)completed {
    [_window orderOut:nil];
    if (_completionSelector && [_completionDelegate respondsToSelector:_completionSelector]) {
        void (*callback)(id,SEL,void *) = (void (*)(id,SEL,void *))[_completionDelegate methodForSelector:_completionSelector];
        callback(_completionDelegate,_completionSelector,_context);
    }
}
- (void)dealloc { [_completionDelegate release]; [_window release]; [super dealloc]; }
@end

void NSShowAnimationEffect(NSAnimationEffect effect, NSPoint center, NSSize size, id delegate, SEL selector, void *context) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(),^{NSShowAnimationEffect(effect,center,size,delegate,selector,context);});
        return;
    }
    if ((effect != NSAnimationEffectDisappearingItemDefault && effect != NSAnimationEffectPoof) ||
        !isfinite(center.x) || !isfinite(center.y) || !isfinite(size.width) || !isfinite(size.height))
        mineRaise(NSInvalidArgumentException,@"Invalid animation effect or geometry");
    if (size.width <= 0) size.width = 48;
    if (size.height <= 0) size.height = 48;
    NSWindow *parent = nil;
    for (NSWindow *candidate in NSApp.orderedWindows)
        if (candidate.visible && NSPointInRect(center,candidate.frame)) { parent = candidate; break; }
    NSRect frame = NSMakeRect(center.x-size.width/2,center.y-size.height/2,size.width,size.height);
    MineDisappearingAnimation *animation = [[[MineDisappearingAnimation alloc] initWithDuration:parent ? .32 : 0
                                                                        animationCurve:NSAnimationEaseOut] autorelease];
    animation.animationBlockingMode = NSAnimationNonblocking;
    animation.completionDelegate = delegate;
    animation.completionSelector = selector;
    animation.context = context;
    if (parent) {
        NSRect anchor = [parent convertRectFromScreen:NSMakeRect(center.x,center.y,1,1)];
        struct mine_window_popup_options placement = {0};
        placement.anchor_x = floor(anchor.origin.x);
        placement.anchor_y = floor(NSHeight(parent.frame)-NSMaxY(anchor));
        placement.anchor_width = placement.anchor_height = 1;
        placement.width = ceil(size.width); placement.height = ceil(size.height);
        placement.constraint_adjustment = MINE_POPUP_SLIDE_X|MINE_POPUP_SLIDE_Y;
        MineDisappearingWindow *window = [[[MineDisappearingWindow alloc] initWithContentRect:frame
            styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:YES] autorelease];
        window.parent = parent; window.popup = placement;
        window.opaque = NO; window.backgroundColor = NSColor.clearColor;
        window.ignoresMouseEvents = YES; window.releasedWhenClosed = NO;
        window.contentView = [[[MineDisappearingView alloc] initWithFrame:NSMakeRect(0,0,size.width,size.height)] autorelease];
        animation.window = window;
        [window orderFront:nil];
    }
    [animation startAnimation];
}

@implementation NSAnimation {
    NSTimeInterval _duration, _started;
    NSAnimationProgress _progress, _startMark, _stopMark;
    float _frameRate;
    NSAnimationCurve _curve;
    NSAnimationBlockingMode _mode;
    __weak id<NSAnimationDelegate> _delegate;
    __weak NSAnimation *_startAnimation, *_stopAnimation;
    NSMutableArray *_marks;
    NSTimer *_timer;
    NSRunLoop *_loop;
    NSArray *_modes;
    BOOL _animating, _starting, _ticking;
    NSUInteger _generation;
}
- (instancetype)init { return [self initWithDuration:.5 animationCurve:NSAnimationEaseInOut]; }
- (instancetype)initWithDuration:(NSTimeInterval)duration animationCurve:(NSAnimationCurve)curve {
    if ((self=[super init])) {
        self.duration=duration; self.animationCurve=curve;
        _marks=[NSMutableArray new];
    }
    return self;
}
- (NSTimeInterval)duration { return _duration; }
- (void)setDuration:(NSTimeInterval)value {
    if (!isfinite(value) || value<0) mineRaise(NSInvalidArgumentException,@"Invalid animation duration");
    _duration=value;
    if (_animating) _started=NSProcessInfo.processInfo.systemUptime-_progress*value;
}
- (NSAnimationCurve)animationCurve { return _curve; }
- (void)setAnimationCurve:(NSAnimationCurve)curve {
    if (curve>NSAnimationLinear) mineRaise(NSInvalidArgumentException,@"Invalid animation curve");
    _curve=curve;
}
- (NSAnimationBlockingMode)animationBlockingMode { return _mode; }
- (void)setAnimationBlockingMode:(NSAnimationBlockingMode)mode {
    if (mode>NSAnimationNonblockingThreaded) mineRaise(NSInvalidArgumentException,@"Invalid animation mode");
    _mode=mode;
}
- (float)frameRate { return _frameRate; }
- (void)setFrameRate:(float)value {
    if (!isfinite(value) || value<0) mineRaise(NSInvalidArgumentException,@"Invalid animation frame rate");
    _frameRate=value;
}
- (id<NSAnimationDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSAnimationDelegate>)delegate { _delegate=delegate; }
- (BOOL)isAnimating { return _animating; }
- (NSAnimationProgress)currentProgress { return _progress; }
- (float)currentValue {
    if ([_delegate respondsToSelector:@selector(animation:valueForProgress:)])
        return [_delegate animation:self valueForProgress:_progress];
    float p=_progress;
    switch (_curve) {
    case NSAnimationEaseInOut: return p*p*(3-2*p);
    case NSAnimationEaseIn: return 1-(1-p)*(1-p);
    case NSAnimationEaseOut: return p*p;
    default: return p;
    }
}
- (void)mineNotifyFrom:(float)from to:(float)to {
    NSArray *marks=[_marks copy];
    NSUInteger generation=_generation;
    @try {
        for (NSNumber *value in marks) {
            float p=value.floatValue;
            if (p<=from || p>to) continue;
            if ([_delegate respondsToSelector:@selector(animation:didReachProgressMark:)])
                [_delegate animation:self didReachProgressMark:p];
            [NSNotificationCenter.defaultCenter postNotificationName:NSAnimationProgressMarkNotification
                object:self userInfo:@{NSAnimationProgressMark:value}];
            if (_generation!=generation) break;
        }
    } @finally { [marks release]; }
}
- (void)setCurrentProgress:(NSAnimationProgress)value {
    value=progressValue(value);
    float old=_progress; _progress=value;
    if (_animating && !_ticking) _started=NSProcessInfo.processInfo.systemUptime-value*_duration;
    [self mineApplyProgress];
    [self mineNotifyFrom:old to:value];
}
- (NSArray *)progressMarks { return [[_marks copy] autorelease]; }
- (void)setProgressMarks:(NSArray *)marks {
    NSMutableArray *copy=[NSMutableArray new];
    for (NSNumber *value in marks) {
        NSNumber *p=@(progressValue(value.floatValue));
        if (![copy containsObject:p]) [copy addObject:p];
    }
    [copy sortUsingComparator:^NSComparisonResult(NSNumber *a,NSNumber *b){ return [a compare:b]; }];
    [_marks release]; _marks=copy;
}
- (void)addProgressMark:(NSAnimationProgress)mark {
    NSNumber *value=@(progressValue(mark));
    if ([_marks containsObject:value]) return;
    NSMutableArray *copy=[[_marks mutableCopy] autorelease]; [copy addObject:value];
    self.progressMarks=copy;
}
- (void)removeProgressMark:(NSAnimationProgress)mark { [_marks removeObject:@(progressValue(mark))]; }
- (NSArray *)runLoopModesForAnimating { return nil; }
- (void)minePrepare {}
- (void)mineApplyProgress {}
- (void)mineFinishEffects:(BOOL)completed {}
- (void)mineFinish:(BOOL)completed {
    if (!_animating) return;
    [self retain];
    @try {
        _animating=NO; ++_generation;
        NSTimer *timer=_timer; _timer=nil; [timer invalidate]; [timer release];
        [_loop release]; _loop=nil; [_modes release]; _modes=nil;
        [self mineFinishEffects:completed];
        if (completed && [_delegate respondsToSelector:@selector(animationDidEnd:)])
            [_delegate animationDidEnd:self];
        if (!completed && [_delegate respondsToSelector:@selector(animationDidStop:)])
            [_delegate animationDidStop:self];
    } @finally { [self release]; }
}
- (void)mineTick:(NSTimer *)timer {
    if (!_animating || timer!=_timer) return;
    [self retain];
    @try {
        _ticking=YES;
        @try {
            self.currentProgress=_duration>0
                ? (NSProcessInfo.processInfo.systemUptime-_started)/_duration : 1;
        } @finally { _ticking=NO; }
        if (_timer==timer && _progress>=1) [self mineFinish:YES];
    } @finally { [self release]; }
}
- (void)startAnimation {
    if (_animating || _starting) return;
    [self retain];
    @try {
        if (_mode==NSAnimationNonblockingThreaded)
            mineRaise(NSInternalInconsistencyException,@"Threaded NSAnimation is not implemented");
        _starting=YES;
        @try {
            if ([_delegate respondsToSelector:@selector(animationShouldStart:)] &&
                ![_delegate animationShouldStart:self]) return;
            if (_progress>=1) _progress=0;
            [self minePrepare];
        } @finally { _starting=NO; }
        _animating=YES; NSUInteger generation=++_generation;
        _started=NSProcessInfo.processInfo.systemUptime-_progress*_duration;
        [self mineApplyProgress];
        if (_progress==0) [self mineNotifyFrom:-1 to:0];
        if (!_animating || _generation!=generation) return;
        if (_duration==0) { self.currentProgress=1; if (_generation==generation) [self mineFinish:YES]; return; }
        BOOL blocking=_mode==NSAnimationBlocking;
        _loop=[(blocking ? NSRunLoop.currentRunLoop : NSRunLoop.mainRunLoop) retain];
        _modes=[(blocking ? @[blockingMode] : (self.runLoopModesForAnimating ?: @[NSRunLoopCommonModes])) copy];
        NSTimeInterval interval=1.0/(_frameRate>0 ? _frameRate : 60);
        if (interval>_duration) interval=_duration;
        _timer=[mineAnimationTimer(self,@selector(mineTick:),interval,_loop,_modes) retain];
        if (blocking) {
            NSRunLoop *loop=[_loop retain];
            @try {
                while (_animating && _generation==generation)
                    [loop runMode:blockingMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.05]];
            } @finally { [loop release]; }
        }
    } @finally { [self release]; }
}
- (void)stopAnimation { [self mineFinish:NO]; }
- (void)mineUpdateLinks {
    NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
    [center removeObserver:self name:NSAnimationProgressMarkNotification object:nil];
    if (_startAnimation) [center addObserver:self selector:@selector(mineLinkedMark:)
        name:NSAnimationProgressMarkNotification object:_startAnimation];
    if (_stopAnimation && _stopAnimation!=_startAnimation)
        [center addObserver:self selector:@selector(mineLinkedMark:)
            name:NSAnimationProgressMarkNotification object:_stopAnimation];
}
- (void)mineLinkedMark:(NSNotification *)note {
    float mark=[note.userInfo[NSAnimationProgressMark] floatValue];
    if (note.object==_startAnimation && mark==_startMark) [self startAnimation];
    if (note.object==_stopAnimation && mark==_stopMark) [self stopAnimation];
}
- (void)startWhenAnimation:(NSAnimation *)animation reachesProgress:(NSAnimationProgress)progress {
    _startMark=progressValue(progress); _startAnimation=animation;
    [animation addProgressMark:_startMark]; [self mineUpdateLinks];
}
- (void)stopWhenAnimation:(NSAnimation *)animation reachesProgress:(NSAnimationProgress)progress {
    _stopMark=progressValue(progress); _stopAnimation=animation;
    [animation addProgressMark:_stopMark]; [self mineUpdateLinks];
}
- (void)clearStartAnimation { _startAnimation=nil; [self mineUpdateLinks]; }
- (void)clearStopAnimation { _stopAnimation=nil; [self mineUpdateLinks]; }
- (id)copyWithZone:(NSZone *)zone {
    NSAnimation *copy=[[[self class] alloc] initWithDuration:_duration animationCurve:_curve];
    copy.animationBlockingMode=_mode; copy.frameRate=_frameRate; copy.delegate=_delegate;
    copy.progressMarks=_marks; return copy;
}
- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_marks release]; [_loop release]; [_modes release]; [super dealloc];
}
@end

@interface MineViewAnimationState : NSObject {
  @public
    id target;
    NSRect from, to;
    CGFloat alpha;
    BOOL window, fading, fadeOut;
}
@end
@implementation MineViewAnimationState
- (void)dealloc { [target release]; [super dealloc]; }
@end
@implementation NSViewAnimation {
    NSArray *_animations, *_states;
}
- (instancetype)init { return [self initWithViewAnimations:@[]]; }
- (instancetype)initWithViewAnimations:(NSArray *)animations {
    if ((self=[super initWithDuration:.5 animationCurve:NSAnimationEaseInOut])) {
        self.animationBlockingMode=NSAnimationNonblocking; self.viewAnimations=animations;
    }
    return self;
}
- (NSArray *)viewAnimations { return _animations; }
- (void)setViewAnimations:(NSArray *)animations {
    if (self.animating) [self stopAnimation];
    NSMutableArray *copy=[NSMutableArray array];
    for (NSDictionary *entry in animations) {
        id target=entry[NSViewAnimationTargetKey];
        if (![target isKindOfClass:NSView.class] && ![target isKindOfClass:NSWindow.class])
            mineRaise(NSInvalidArgumentException,@"View animation target must be a view or window");
        NSString *effect=entry[NSViewAnimationEffectKey];
        if (effect && ![effect isEqual:NSViewAnimationFadeInEffect] && ![effect isEqual:NSViewAnimationFadeOutEffect])
            mineRaise(NSInvalidArgumentException,@"Unknown view animation effect");
        [copy addObject:[[entry copy] autorelease]];
    }
    [_animations release]; _animations=[copy copy]; [_states release]; _states=nil;
}
- (void)minePrepare {
    NSMutableArray *states=[NSMutableArray array];
    for (NSDictionary *entry in _animations) {
        MineViewAnimationState *s=[[[MineViewAnimationState alloc] init] autorelease];
        s->target=[entry[NSViewAnimationTargetKey] retain]; s->window=[s->target isKindOfClass:NSWindow.class];
        s->from=entry[NSViewAnimationStartFrameKey] ? [entry[NSViewAnimationStartFrameKey] rectValue] : [s->target frame];
        s->to=entry[NSViewAnimationEndFrameKey] ? [entry[NSViewAnimationEndFrameKey] rectValue] : s->from;
        s->alpha=[s->target alphaValue]; s->fading=entry[NSViewAnimationEffectKey]!=nil;
        s->fadeOut=[entry[NSViewAnimationEffectKey] isEqual:NSViewAnimationFadeOutEffect];
        if (s->fading && !s->fadeOut) {
            if (s->window) { [s->target setAlphaValue:0]; [s->target orderFront:nil]; }
            else [s->target setHidden:NO];
        }
        [states addObject:s];
    }
    [_states release]; _states=[states copy];
}
- (void)mineApplyValue:(float)p complete:(BOOL)complete {
    if (!_states) [self minePrepare];
    for (MineViewAnimationState *s in _states) {
        NSRect a=s->from,b=s->to;
        NSRect frame=NSMakeRect(a.origin.x+(b.origin.x-a.origin.x)*p,a.origin.y+(b.origin.y-a.origin.y)*p,
            a.size.width+(b.size.width-a.size.width)*p,a.size.height+(b.size.height-a.size.height)*p);
        if (s->window) [s->target setFrame:frame display:NO]; else [s->target setFrame:frame];
        if (s->fading) [s->target setAlphaValue:s->fadeOut ? s->alpha*(1-p) : p];
        if (complete && s->fading) {
            if (s->fadeOut) {
                if (s->window) [s->target orderOut:nil]; else [s->target setHidden:YES];
                [s->target setAlphaValue:s->alpha];
            } else if (!s->window) [s->target setHidden:NSIsEmptyRect(frame)];
        }
        [(s->window ? s->target : [s->target window]) displayIfNeeded];
    }
}
- (void)mineApplyProgress { [self mineApplyValue:self.currentValue complete:self.currentProgress>=1]; }
- (void)mineFinishEffects:(BOOL)completed {
    if (!completed) [self mineApplyValue:1 complete:YES];
}
- (id)copyWithZone:(NSZone *)zone {
    NSViewAnimation *copy=[super copyWithZone:zone]; copy.viewAnimations=_animations; return copy;
}
- (void)dealloc { [_animations release]; [_states release]; [super dealloc]; }
@end
