/* SPDX-License-Identifier: MIT */
#pragma once
#import <AuthenticationServices/ASAuthorizationController.h>

@class ASWebAuthenticationSession;
FOUNDATION_EXPORT NSErrorDomain const ASWebAuthenticationSessionErrorDomain;
typedef NS_ENUM(NSInteger, ASWebAuthenticationSessionErrorCode) {
    ASWebAuthenticationSessionErrorCodeCanceledLogin = 1,
    ASWebAuthenticationSessionErrorCodePresentationContextNotProvided,
    ASWebAuthenticationSessionErrorCodePresentationContextInvalid,
};
typedef void (^ASWebAuthenticationSessionCompletionHandler)(NSURL *callbackURL, NSError *error);
@protocol ASWebAuthenticationPresentationContextProviding <NSObject>
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session;
@end
@interface ASWebAuthenticationSession : NSObject
- (instancetype)initWithURL:(NSURL *)URL callbackURLScheme:(NSString *)callbackURLScheme
    completionHandler:(ASWebAuthenticationSessionCompletionHandler)completionHandler;
@property(nonatomic, weak) id<ASWebAuthenticationPresentationContextProviding> presentationContextProvider;
@property(nonatomic) BOOL prefersEphemeralWebBrowserSession;
@property(nonatomic, readonly) BOOL canStart;
- (BOOL)start;
- (void)cancel;
@end
