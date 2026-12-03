/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSEvent.h>
#import <AppKit/NSWindow.h>
@class NSApplication, NSMenu, NSImage;
typedef NS_ENUM(NSUInteger,NSApplicationTerminateReply) {
    NSTerminateCancel=0, NSTerminateNow=1, NSTerminateLater=2
};
typedef NSUInteger NSApplicationPresentationOptions;
typedef NS_OPTIONS(NSInteger, NSWindowListOptions) {
    NSWindowListOrderedFrontToBack = 1 << 0
};
typedef NSInteger NSApplicationActivationPolicy;
enum { NSApplicationActivationPolicyRegular=0, NSApplicationActivationPolicyAccessory=1,
       NSApplicationActivationPolicyProhibited=2 };
/* Darwin NSApplicationPresentationOptions bits. Only the ones Mine can honour
 * are defined; unsupported requests are reported rather than silently kept. */
enum {
    NSApplicationPresentationDefault = 0,
    NSApplicationPresentationHideDock = 1UL<<1,
    NSApplicationPresentationHideMenuBar = 1UL<<3,
    NSApplicationPresentationDisableAppleMenu = 1UL<<4,
    NSApplicationPresentationDisableProcessSwitching = 1UL<<5,
    NSApplicationPresentationDisableForceQuit = 1UL<<6,
    NSApplicationPresentationDisableSessionTermination = 1UL<<7,
    NSApplicationPresentationDisableHideApplication = 1UL<<8,
    NSApplicationPresentationDisableMenuBarTransparency = 1UL<<9,
    NSApplicationPresentationFullScreen = 1UL<<10,
    NSApplicationPresentationAutoHideDock = 1UL<<0,
    NSApplicationPresentationAutoHideMenuBar = 1UL<<2,
    NSApplicationPresentationAutoHideToolbar = 1UL<<11,
};
/* Every bit above is a documented option; this is the mask of what Mine can
 * actually reflect on a Wayland compositor. */
#define NSApplicationPresentationOptionsSupported \
    (NSApplicationPresentationFullScreen | NSApplicationPresentationDefault)
FOUNDATION_EXPORT NSApplication *NSApp;
FOUNDATION_EXPORT NSRunLoopMode const NSEventTrackingRunLoopMode;
FOUNDATION_EXPORT NSRunLoopMode const NSModalPanelRunLoopMode;
FOUNDATION_EXPORT NSNotificationName const NSApplicationWillFinishLaunchingNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationDidFinishLaunchingNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationWillBecomeActiveNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationDidBecomeActiveNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationWillResignActiveNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationDidResignActiveNotification;
FOUNDATION_EXPORT NSString *const NSApplicationLaunchUserNotificationKey;
FOUNDATION_EXPORT NSNotificationName const NSApplicationWillTerminateNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationWillHideNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationDidHideNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationWillUnhideNotification;
FOUNDATION_EXPORT NSNotificationName const NSApplicationDidUnhideNotification;
FOUNDATION_EXPORT int NSApplicationMain(int argc, const char *argv[]);
FOUNDATION_EXPORT BOOL NSApplicationLoad(void);
@protocol NSApplicationDelegate <NSObject>
@optional
- (void)applicationWillFinishLaunching:(NSNotification *)note;
- (void)applicationDidFinishLaunching:(NSNotification *)note;
- (void)applicationWillBecomeActive:(NSNotification *)note;
- (void)applicationDidBecomeActive:(NSNotification *)note;
- (void)applicationWillResignActive:(NSNotification *)note;
- (void)applicationDidResignActive:(NSNotification *)note;
- (void)applicationWillTerminate:(NSNotification *)note;
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender;
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender;
@end
@interface NSApplication : NSResponder <NSAppearanceCustomization>
@property(readonly,getter=isFullKeyboardAccessEnabled) BOOL fullKeyboardAccessEnabled;
@property(readonly) NSUserInterfaceLayoutDirection userInterfaceLayoutDirection;
+ (NSApplication *)sharedApplication;
@property(assign) id<NSApplicationDelegate> delegate;
@property(retain) NSMenu *mainMenu;
@property(nonatomic, retain) NSMenu *windowsMenu;
@property(nonatomic, retain) NSMenu *servicesMenu;
@property(retain, nullable) NSMenu *helpMenu;
@property(retain, null_resettable) NSImage *applicationIconImage;
- (void)addWindowsItem:(NSWindow *)window title:(NSString *)title filename:(BOOL)filename;
- (void)changeWindowsItem:(NSWindow *)window title:(NSString *)title filename:(BOOL)filename;
- (void)removeWindowsItem:(NSWindow *)window;
- (void)updateWindowsItem:(NSWindow *)window;
@property(readonly, getter=isRunning) BOOL running;
@property(readonly, getter=isActive) BOOL active;
@property(readonly, getter=isHidden) BOOL hidden;
- (void)hide:(id)sender;
- (void)unhide:(id)sender;
- (void)unhideWithoutActivation;
@property(readonly) NSApplicationActivationPolicy activationPolicy;
- (BOOL)setActivationPolicy:(NSApplicationActivationPolicy)policy;
@property(readonly) NSApplicationPresentationOptions currentSystemPresentationOptions;
/* Set when the application is in fullscreen; Mine cannot hide the compositor
 * dock or menu bar on Wayland, so other options are rejected with NSException
 * instead of being stored and ignored. nil restores the default. */
@property NSApplicationPresentationOptions presentationOptions;
@property(readonly, copy) NSArray<NSWindow *> *windows, *orderedWindows;
- (void)enumerateWindowsWithOptions:(NSWindowListOptions)options
                         usingBlock:(void (^)(NSWindow *window, BOOL *stop))block;
@property(readonly, assign) NSWindow *keyWindow, *mainWindow;
@property(readonly, retain) NSEvent *currentEvent;
- (NSWindow *)windowWithWindowNumber:(NSInteger)number;
- (void)finishLaunching;
- (void)activateIgnoringOtherApps:(BOOL)ignoreOtherApps;
- (void)run;
- (void)stop:(id)sender;
- (void)terminate:(id)sender;
- (void)replyToApplicationShouldTerminate:(BOOL)shouldTerminate;
- (void)postEvent:(NSEvent *)event atStart:(BOOL)front;
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask
                         untilDate:(NSDate *)expiration
                            inMode:(NSRunLoopMode)mode
                           dequeue:(BOOL)dequeue;
- (void)discardEventsMatchingMask:(NSEventMask)mask beforeEvent:(NSEvent *)event;
- (void)sendEvent:(NSEvent *)event;
- (BOOL)sendAction:(SEL)action to:(id)target from:(id)sender;
- (id)targetForAction:(SEL)action;
- (id)targetForAction:(SEL)action to:(id)target from:(id)sender;
- (void)updateWindows;
- (void)registerServicesMenuSendTypes:(NSArray *)sendTypes returnTypes:(NSArray *)returnTypes;
- (void)setServicesProvider:(id)provider;
@end
typedef struct _NSModalSession *NSModalSession;
@interface NSApplication (NSModalWindows)
@property(readonly,assign) NSWindow *modalWindow;
- (NSModalResponse)runModalForWindow:(NSWindow *)window;
- (NSModalSession)beginModalSessionForWindow:(NSWindow *)window;
- (NSModalResponse)runModalSession:(NSModalSession)session;
- (void)endModalSession:(NSModalSession)session;
- (void)stopModal;
- (void)stopModalWithCode:(NSModalResponse)code;
- (void)abortModal;
- (void)beginSheet:(NSWindow *)sheet modalForWindow:(NSWindow *)document
     modalDelegate:(id)delegate didEndSelector:(SEL)selector contextInfo:(void *)context;
- (void)endSheet:(NSWindow *)sheet;
- (void)endSheet:(NSWindow *)sheet returnCode:(NSModalResponse)code;
@end
