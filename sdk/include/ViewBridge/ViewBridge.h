/* SPDX-License-Identifier: MIT -- own partial compatibility declarations from observed runtime API facts.
 * Layout follows Mine's real AppKit/objc runtime; no Native instance-size padding or Apple wire claim.
 */
#pragma once
#import <AppKit/AppKit.h>
#import <Foundation/NSXPCConnection.h>
@class NSRemoteViewController;
@interface NSRemoteView:NSView
@property(copy) NSString*serviceName;
@property(copy) NSString*serviceSubclassName;
@property(retain) NSXPCListenerEndpoint*serviceListenerEndpoint;
@property(readonly) BOOL isValid;
- (id)serviceViewControllerProxy;
- (id)serviceViewControllerProxyWithErrorHandler:(void(^)(NSError*))handler;
- (void)invalidate;
@end
@interface NSRemoteViewController:NSViewController
+ (void)requestViewController:(NSString*)className fromServiceListenerEndpoint:(NSXPCListenerEndpoint*)endpoint connectionHandler:(void(^)(NSRemoteViewController*,NSError*))handler;
+ (void)requestViewController:(NSString*)className fromServiceWithBundleIdentifier:(NSString*)identifier connectionHandler:(void(^)(NSRemoteViewController*,NSError*))handler;
+ (NSXPCInterface*)exportedInterface;
+ (NSXPCInterface*)serviceViewControllerInterface;
+ (void)deferBlockOntoMainThread:(void(^)(void))block;
- (NSXPCInterface*)exportedInterface;
- (NSXPCInterface*)serviceViewControllerInterface;
- (id)exportedObject;
- (id)serviceViewControllerProxy;
- (id)serviceViewControllerProxyWithErrorHandler:(void(^)(NSError*))handler;
- (void)disconnect;
- (void)viewServiceDidTerminateWithError:(NSError*)error;
@property(readonly,copy) NSString*remoteViewIdentifier;
@property(readonly,copy) NSString*serviceBundleIdentifier;
@property(readonly,copy) NSUUID*serviceInstanceIdentifier;
@property(readonly,copy) NSString*serviceViewControllerClassName;
@property(readonly,retain) NSXPCListenerEndpoint*serviceListenerEndpoint;
@property(readonly) pid_t serviceProcessIdentifier;
@property NSSize preferredContentSize;
@end
@interface NSServiceViewController:NSViewController
+ (NSXPCInterface*)exportedInterface;
+ (NSXPCInterface*)remoteViewControllerInterface;
+ (void)deferBlockOntoMainThread:(void(^)(void))block;
+ (NSBundle*)serviceBundle;
+ (NSXPCListenerEndpoint*)listenerEndpoint;
+ (BOOL)currentAppIsViewService;
- (NSXPCInterface*)exportedInterface;
- (NSXPCInterface*)remoteViewControllerInterface;
- (id)exportedObject;
- (id)remoteViewControllerProxy;
- (id)remoteViewControllerProxyWithErrorHandler:(void(^)(NSError*))handler;
- (void)remoteViewControllerProxy:(void(^)(id))block;
- (void)invalidate;
- (BOOL)remoteViewSizeChanged:(NSSize)size transaction:(id)transaction;
@property(readonly) BOOL isValid;
@property(readonly) NSSize remoteViewSize;
@property(readonly,copy) NSString*remoteViewIdentifier;
@property(readonly,copy) NSString*serviceViewControllerIdentifier;
@property(readonly,retain) NSWindow*serviceWindow;
@end
