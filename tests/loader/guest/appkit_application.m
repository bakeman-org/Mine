/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <AppKit/AppKit.h>
#import <dispatch/dispatch.h>
#include <string.h>
@interface TerminationDelegate : NSObject <NSApplicationDelegate>
@property NSUInteger requests;
@property NSApplicationTerminateReply result;
@property BOOL answer, synchronous, reenter, raises, sawModalMode;
@end
@implementation TerminationDelegate
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
    self.requests++;
    printf("termination:delegate:%lu\n",(unsigned long)self.requests);fflush(stdout);
    if(self.reenter)[app terminate:nil];
    if(self.raises)@throw [NSException exceptionWithName:@"TerminationDelegateFailure" reason:@"restore request state" userInfo:nil];
    if(self.result==NSTerminateLater) {
        if(self.synchronous)[app replyToApplicationShouldTerminate:self.answer];
        else dispatch_async(dispatch_get_main_queue(),^{
            self.sawModalMode=[NSRunLoop.currentRunLoop.currentMode isEqual:NSModalPanelRunLoopMode];
            CHECK(self.sawModalMode);
            puts("termination:later-modal-mode");fflush(stdout);
            [app replyToApplicationShouldTerminate:self.answer];
        });
    }
    return self.result;
}
@end
static NSWindow *window(void) {
    NSWindow *w=[[NSWindow alloc] initWithContentRect:NSMakeRect(20,30,90,60)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    w.releasedWhenClosed=NO;return w;
}
static void attempt(NSApplication *app,TerminationDelegate *delegate,NSUInteger calls) {
    NSUInteger before=delegate.requests;[app terminate:nil];CHECK(delegate.requests==before+calls);
}
static int cancelCases(NSApplication *app,TerminationDelegate *delegate) {
    delegate.result=NSTerminateCancel;
    NSWindow *outer=window(),*inner=window();
    CHECK(outer.preventsApplicationTerminationWhenModal && inner.preventsApplicationTerminationWhenModal);
    attempt(app,delegate,1); // An ordinary window is never a modal blocker.
    NSModalSession first=[app beginModalSessionForWindow:outer];attempt(app,delegate,0);
    outer.preventsApplicationTerminationWhenModal=NO;attempt(app,delegate,1);
    inner.preventsApplicationTerminationWhenModal=NO;
    NSModalSession second=[app beginModalSessionForWindow:inner];attempt(app,delegate,1);
    outer.preventsApplicationTerminationWhenModal=YES;attempt(app,delegate,0);
    outer.preventsApplicationTerminationWhenModal=NO;inner.preventsApplicationTerminationWhenModal=YES;attempt(app,delegate,0);
    inner.preventsApplicationTerminationWhenModal=NO;[app endModalSession:second];attempt(app,delegate,1);
    [app endModalSession:first];[outer orderOut:nil];[inner orderOut:nil];
    NSWindow *document=window(),*sheet=window(),*queued=window(),*critical=window();
    [document beginSheet:sheet completionHandler:nil];attempt(app,delegate,0);
    sheet.preventsApplicationTerminationWhenModal=NO;attempt(app,delegate,1);
    [document beginSheet:queued completionHandler:nil];CHECK(document.attachedSheet==sheet);attempt(app,delegate,1);
    [document beginCriticalSheet:critical completionHandler:nil];attempt(app,delegate,0);
    critical.preventsApplicationTerminationWhenModal=NO;attempt(app,delegate,1);
    [document endSheet:critical];attempt(app,delegate,1);
    [document endSheet:sheet];CHECK(document.attachedSheet==queued);attempt(app,delegate,0);
    [document endSheet:queued];attempt(app,delegate,1);
    delegate.raises=YES;BOOL raised=NO;
    @try { [app terminate:nil]; } @catch(NSException *exception) { raised=[exception.name isEqual:@"TerminationDelegateFailure"]; }
    CHECK(raised);delegate.raises=NO;attempt(app,delegate,1);
    delegate.reenter=YES;attempt(app,delegate,1);delegate.reenter=NO;
    [outer close];[inner close];[document close];[sheet close];[queued close];[critical close];
    puts("termination:cancel-suite-passed");return 0;
}
static int terminationCase(int argc,const char **argv) {
    @autoreleasepool {
        CHECK(argc==2);NSString *mode=[NSString stringWithUTF8String:argv[1]];
        NSApplication *app=NSApplication.sharedApplication;
        TerminationDelegate *delegate=[TerminationDelegate new];app.delegate=delegate;
        CHECK(strcmp(@encode(NSApplicationTerminateReply),"Q")==0);
        CHECK(strcmp([delegate methodSignatureForSelector:@selector(applicationShouldTerminate:)].methodReturnType,"Q")==0);
        __block NSUInteger notifications=0;
        id observer=[NSNotificationCenter.defaultCenter addObserverForName:NSApplicationWillTerminateNotification
            object:app queue:nil usingBlock:^(NSNotification *notification) {
                notifications++;CHECK(notifications==1);
                puts("termination:will-terminate");fflush(stdout);
                [app terminate:nil]; // A notification observer must not recurse.
            }];
        if([mode isEqual:@"cancel-suite"]) {
            int result=cancelCases(app,delegate);CHECK(notifications==0);
            [NSNotificationCenter.defaultCenter removeObserver:observer];return result;
        }
        if([mode isEqual:@"later-no"]) {
            delegate.result=NSTerminateLater;delegate.answer=NO;
            [app terminate:nil];CHECK(delegate.requests==1 && delegate.sawModalMode && notifications==0);
            delegate.result=NSTerminateCancel;attempt(app,delegate,1);
            puts("termination:later-no-passed");return 0;
        }
        if([mode isEqual:@"modal-now"]) {
            NSWindow *modal=window();modal.preventsApplicationTerminationWhenModal=NO;
            [app beginModalSessionForWindow:modal];delegate.result=NSTerminateNow;
        } else if([mode isEqual:@"later-yes"]) {
            delegate.result=NSTerminateLater;delegate.answer=YES;
        } else if([mode isEqual:@"synchronous-yes"]) {
            delegate.result=NSTerminateLater;delegate.answer=YES;delegate.synchronous=YES;
        } else CHECK(0);
        [app terminate:nil];
        CHECK(0); // A successful termination must exit rather than returning.
    }
    return 97;
}

@interface FlippedView : NSView
@end
@implementation FlippedView
- (BOOL)isFlipped {
    return YES;
}
@end
@interface InputView : NSView
@property int presses, commands;
- (void)command:(id)sender;
@end
@implementation InputView
- (BOOL)acceptsFirstResponder {
    return YES;
}
- (void)mouseDown:(NSEvent *)e {
    CHECK(NSApp.currentEvent == e && e.window == self.window);
    self.presses++;
}
- (void)command:(id)sender {
    self.commands++;
}
@end
@interface PolicyWindow : NSWindow
@property NSUInteger activationRequests;
@end
@implementation PolicyWindow
// Keep this state/dispatch regression independent of a desktop connection.
- (NSInteger)windowNumber { return -1; }
- (void)makeKeyAndOrderFront:(id)sender { _activationRequests++; }
@end
static void policies(NSApplication *app) {
    NSApplicationActivationPolicy initial=app.activationPolicy;
    CHECK(initial==NSApplicationActivationPolicyProhibited);
    PolicyWindow *window=[[PolicyWindow alloc] initWithContentRect:NSMakeRect(0,0,80,60)
        styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:YES];
    window.releasedWhenClosed=NO;[window makeMainWindow];
    CHECK(![app setActivationPolicy:(NSApplicationActivationPolicy)-1] && app.activationPolicy==initial);
    CHECK([app setActivationPolicy:NSApplicationActivationPolicyRegular] && app.activationPolicy==NSApplicationActivationPolicyRegular);
    [app activateIgnoringOtherApps:YES];CHECK(window.activationRequests==1);
    CHECK([app setActivationPolicy:NSApplicationActivationPolicyAccessory] && app.activationPolicy==NSApplicationActivationPolicyAccessory);
    [app activateIgnoringOtherApps:NO];CHECK(window.activationRequests==2);
    CHECK([app setActivationPolicy:NSApplicationActivationPolicyProhibited] && app.activationPolicy==NSApplicationActivationPolicyProhibited);
    [app activateIgnoringOtherApps:YES];CHECK(window.activationRequests==2);
    CHECK(![app setActivationPolicy:99] && app.activationPolicy==NSApplicationActivationPolicyProhibited);
    [window close];CHECK([app setActivationPolicy:initial]);
}
static NSEvent *custom(NSInteger value) {
    return [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                              location:NSZeroPoint
                         modifierFlags:0
                             timestamp:value
                          windowNumber:0
                               context:nil
                               subtype:0
                                 data1:value
                                 data2:0];
}
int main(int argc,const char **argv) {
    if(argc==2)return terminationCase(argc,argv);
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        CHECK(app == NSApp);
        policies(app);
        NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(4, 7, 200, 100)
                                                  styleMask:NSWindowStyleMaskTitled
                                                    backing:NSBackingStoreBuffered
                                                      defer:YES];
        w.releasedWhenClosed = NO;
        FlippedView *parent = [[FlippedView alloc] initWithFrame:NSMakeRect(20, 15, 100, 60)];
        parent.bounds = NSMakeRect(5, 10, 50, 30);
        InputView *v = [[InputView alloc] initWithFrame:NSMakeRect(10, 15, 20, 10)];
        [w.contentView addSubview:parent];
        [parent addSubview:v];
        NSPoint center = [v convertPoint:NSMakePoint(10, 5) toView:nil];
        CHECK(NSEqualPoints(center, NSMakePoint(50, 55)));
        CHECK(NSEqualPoints([v convertPoint:center fromView:nil], NSMakePoint(10, 5)) &&
              [w.contentView hitTest:center] == v);
        v.hidden = YES;
        CHECK([w.contentView hitTest:center] == parent);
        v.hidden = NO;
        [w makeKeyWindow];
        [w makeMainWindow];
        CHECK([w makeFirstResponder:v]);
        CHECK([app sendAction:@selector(command:) to:nil from:app] && v.commands == 1);
        NSEvent *mouse = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown
                                            location:center
                                       modifierFlags:0
                                           timestamp:2
                                        windowNumber:w.windowNumber
                                             context:nil
                                         eventNumber:14
                                          clickCount:1
                                            pressure:1];
        [app postEvent:custom(1) atStart:NO];
        [app postEvent:mouse atStart:NO];
        [app postEvent:custom(3) atStart:YES];
        NSEventMask mouseMask = NSEventMaskFromType(NSEventTypeLeftMouseDown);
        CHECK([app nextEventMatchingMask:mouseMask
                               untilDate:nil
                                  inMode:NSDefaultRunLoopMode
                                 dequeue:NO] == mouse);
        [app sendEvent:[app nextEventMatchingMask:mouseMask
                                        untilDate:nil
                                           inMode:NSDefaultRunLoopMode
                                          dequeue:YES]];
        CHECK(v.presses == 1);
        [app discardEventsMatchingMask:NSEventMaskAny beforeEvent:mouse];
        CHECK([app nextEventMatchingMask:NSEventMaskAny
                               untilDate:nil
                                  inMode:NSDefaultRunLoopMode
                                 dequeue:YES]
                  .data1 == 3);
        InputView *flex = [[InputView alloc] initWithFrame:NSMakeRect(0, 0, 200, 10)];
        flex.autoresizingMask = NSViewWidthSizable;
        [w.contentView addSubview:flex];
        [w setContentSize:NSMakeSize(250, 100)];
        CHECK(flex.frame.size.width == 250);
        [v removeFromSuperview];
        CHECK(v.window == nil && w.firstResponder == w && parent.subviews.count == 0);
        __block int launches = 0;
        id token = [NSNotificationCenter.defaultCenter
            addObserverForName:NSApplicationDidFinishLaunchingNotification
                        object:app
                         queue:nil
                    usingBlock:^(NSNotification *note) {
                      launches++;
                      dispatch_async(dispatch_get_main_queue(), ^{
                        CHECK(NSThread.isMainThread);
                        [app stop:nil];
                      });
                    }];
        [app run];
        CHECK(launches == 1 && !app.running);
        [NSNotificationCenter.defaultCenter removeObserver:token];
        [w close];
    }
    puts(
        "appkit-application:launch dispatch-main masks peek action flipped-hit resize detach stop");
    return 0;
}
