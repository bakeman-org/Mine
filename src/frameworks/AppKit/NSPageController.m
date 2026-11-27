/* SPDX-License-Identifier: MIT */
#import <AppKit/NSPageController.h>
#import <AppKit/NSEvent.h>
#import <Foundation/Foundation.h>

@implementation NSPageController {
    NSMutableDictionary *_controllers;
    NSViewController *_selectedController;
    id _presentedObject;
}
@synthesize delegate = _delegate, arrangedObjects = _arrangedObjects, selectedIndex = _selectedIndex;
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
    if ((self = [super initWithNibName:name bundle:bundle])) _arrangedObjects = [@[] copy];
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSTransitionStyle"]) _transitionStyle = [coder decodeIntegerForKey:@"NSTransitionStyle"];
        if ([coder containsValueForKey:@"NSArrangedObjects"]) self.arrangedObjects = [coder decodeObjectForKey:@"NSArrangedObjects"];
        if ([coder containsValueForKey:@"NSSelectedIndex"]) self.selectedIndex = [coder decodeIntegerForKey:@"NSSelectedIndex"];
    }
    return self;
}
- (void)viewDidLoad { [super viewDidLoad]; [self completeTransition]; }
- (id)delegate { return _delegate; }
- (void)setDelegate:(id<NSPageControllerDelegate>)delegate {
    if (delegate == _delegate) return;
    _delegate = delegate;
    [_controllers removeAllObjects];
    [_presentedObject release]; _presentedObject = nil;
    [self completeTransition];
}
- (NSArray *)arrangedObjects { return _arrangedObjects; }
- (void)setArrangedObjects:(NSArray *)objects {
    NSArray *replacement = [objects copy] ?: [@[] copy];
    [_arrangedObjects release]; _arrangedObjects = replacement;
    if ((NSUInteger)_selectedIndex >= replacement.count)
        _selectedIndex = replacement.count ? (NSInteger)replacement.count - 1 : 0;
    [self completeTransition];
}
- (NSInteger)selectedIndex { return _selectedIndex; }
- (void)setSelectedIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _arrangedObjects.count || index == _selectedIndex) return;
    _selectedIndex = index;
    [self completeTransition];
}
- (NSViewController *)selectedViewController { return _selectedController; }
- (void)completeTransition {
    if (!self.viewLoaded) return;
    id object = (NSUInteger)_selectedIndex < _arrangedObjects.count ? _arrangedObjects[_selectedIndex] : nil;
    if (object && object == _presentedObject) return;
    id<NSPageControllerDelegate> delegate = self.delegate;
    NSViewController *child = nil;
    if (object && [delegate respondsToSelector:@selector(pageController:identifierForObject:)] &&
        [delegate respondsToSelector:@selector(pageController:viewControllerForIdentifier:)]) {
        NSString *identifier = [delegate pageController:self identifierForObject:object];
        if (identifier) {
            child = [_controllers objectForKey:identifier];
            if (!child) {
                child = [delegate pageController:self viewControllerForIdentifier:identifier];
                if (child) {
                    if (!_controllers) _controllers = [NSMutableDictionary new];
                    [_controllers setObject:child forKey:identifier];
                }
            }
        }
    }
    if (child != _selectedController) {
        if (_selectedController.isViewLoaded) [_selectedController.view removeFromSuperview];
        [_selectedController removeFromParentViewController];
        [child retain]; [_selectedController release]; _selectedController = child;
        if (child && !child.parentViewController) [self addChildViewController:child];
    }
    [object retain]; [_presentedObject release]; _presentedObject = object;
    if (!child) return;
    if ([delegate respondsToSelector:@selector(pageController:prepareViewController:withObject:)])
        [delegate pageController:self prepareViewController:child withObject:object];
    else child.representedObject = object;
    NSView *container = self.view, *view = child.view;
    if (!view || view == container) return;
    view.frame = [delegate respondsToSelector:@selector(pageController:frameForObject:)] ?
        [delegate pageController:self frameForObject:object] : container.bounds;
    view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    if (view.superview != container)
        [container addSubview:view positioned:NSWindowBelow relativeTo:container.subviews.firstObject];
}
- (void)navigateToIndex:(NSInteger)index {
    if (index < 0 || (NSUInteger)index >= _arrangedObjects.count || index == _selectedIndex) return;
    id<NSPageControllerDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(pageControllerWillStartLiveTransition:)])
        [delegate pageControllerWillStartLiveTransition:self];
    self.selectedIndex = index;
    if ([delegate respondsToSelector:@selector(pageController:didTransitionToObject:)])
        [delegate pageController:self didTransitionToObject:_presentedObject];
    if ([delegate respondsToSelector:@selector(pageControllerDidEndLiveTransition:)])
        [delegate pageControllerDidEndLiveTransition:self];
}
- (void)navigateBack:(id)sender { [self navigateToIndex:_selectedIndex - 1]; }
- (void)navigateForward:(id)sender { [self navigateToIndex:_selectedIndex + 1]; }
- (void)navigateForwardToObject:(id)object {
    if (!object) return;
    NSUInteger keep = _arrangedObjects.count ? (NSUInteger)_selectedIndex + 1 : 0;
    NSMutableArray *history = [NSMutableArray arrayWithArray:[_arrangedObjects subarrayWithRange:NSMakeRange(0, keep)]];
    [history addObject:object];
    self.arrangedObjects = history;
    self.selectedIndex = keep;
}
- (void)takeSelectedIndexFrom:(id)sender { [self navigateToIndex:[sender integerValue]]; }
- (instancetype)animator { return self; }
- (void)swipeWithEvent:(NSEvent *)event {
    if (event.deltaX > 0) [self navigateBack:self];
    else if (event.deltaX < 0) [self navigateForward:self];
}
- (void)dealloc {
    [_arrangedObjects release]; [_presentedObject release]; [_controllers release]; [_selectedController release];
    [super dealloc];
}
@end
