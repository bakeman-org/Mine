/* SPDX-License-Identifier: MIT */
#pragma once
#import <AppKit/NSButton.h>
#import <AppKit/NSWindow.h>
@class NSImage, NSAlert;
typedef NSUInteger NSAlertStyle;
enum { NSAlertStyleWarning, NSAlertStyleInformational, NSAlertStyleCritical };
enum { NSAlertFirstButtonReturn = 1000, NSAlertSecondButtonReturn, NSAlertThirdButtonReturn };
enum { NSAlertDefaultReturn=1,NSAlertAlternateReturn=0,NSAlertOtherReturn=-1,NSAlertErrorReturn=-2 };
FOUNDATION_EXPORT NSInteger NSRunCriticalAlertPanel(NSString *title, NSString *format,
    NSString *defaultButton, NSString *alternateButton, NSString *otherButton, ...);
FOUNDATION_EXPORT NSInteger NSRunAlertPanel(NSString *,NSString *,NSString *,NSString *,NSString *,...);
FOUNDATION_EXPORT void NSBeginAlertSheet(NSString *,NSString *,NSString *,NSString *,NSWindow *,id,SEL,SEL,void *,NSString *,...);
/* Legacy Carbon-era panel factories, still imported by older bundles. */
FOUNDATION_EXPORT NSAlert *NSGetAlertPanel(NSString *title, NSString *messageFormat,
                                           NSString *defaultButton, NSString *alternateButton,
                                           NSString *otherButton, ...);
FOUNDATION_EXPORT void NSReleaseAlertPanel(NSAlert *panel);

@interface NSAlert : NSObject
+ (instancetype)alert;
+ (instancetype)alertWithError:(NSError *)error;
+ (instancetype)alertWithMessageText:(NSString *)message defaultButton:(NSString *)defaultTitle
    alternateButton:(NSString *)alternateTitle otherButton:(NSString *)otherTitle
    informativeTextWithFormat:(NSString *)format, ...;
@property(nonatomic, copy) NSString *messageText, *informativeText;
@property(nonatomic) NSAlertStyle alertStyle;
@property(nonatomic, retain) NSImage *icon;
@property(nonatomic, retain) NSView *accessoryView;
@property(nonatomic) BOOL showsSuppressionButton;
@property(readonly) NSButton *suppressionButton;
@property(readonly, copy) NSArray<NSButton *> *buttons;
@property(readonly) NSWindow *window;
- (NSButton *)addButtonWithTitle:(NSString *)title;
- (void)layout;
- (NSModalResponse)runModal;
- (void)beginSheetModalForWindow:(NSWindow *)sheetWindow
               completionHandler:(void (^)(NSModalResponse))handler;
@end
@interface NSResponder (NSErrorPresentation)
- (BOOL)presentError:(NSError *)error;
@end
