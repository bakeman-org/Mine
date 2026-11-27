/* SPDX-License-Identifier: MIT */
#pragma once
#import <AuthenticationServices/ASWebAuthenticationSessionRequest.h>

@protocol ASWebAuthenticationSessionWebBrowserSessionHandling <NSObject>
- (void)beginHandlingWebAuthenticationSessionRequest:(ASWebAuthenticationSessionRequest *)request;
- (void)cancelWebAuthenticationSessionRequest:(ASWebAuthenticationSessionRequest *)request;
@end
@interface ASWebAuthenticationSessionWebBrowserSessionManager : NSObject
@property(class, nonatomic, readonly) ASWebAuthenticationSessionWebBrowserSessionManager *sharedManager;
@property(nonatomic, retain) id<ASWebAuthenticationSessionWebBrowserSessionHandling> sessionHandler;
@property(nonatomic, readonly) BOOL wasLaunchedByAuthenticationServices;
@end
