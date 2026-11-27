/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class NSWindow, ASAuthorization, ASAuthorizationController, ASAuthorizationRequest;
typedef NSWindow *ASPresentationAnchor;
@protocol ASAuthorizationProvider;

FOUNDATION_EXPORT NSErrorDomain const ASAuthorizationErrorDomain;
typedef NS_ENUM(NSInteger, ASAuthorizationError) {
    ASAuthorizationErrorUnknown = 1000,
    ASAuthorizationErrorCanceled,
    ASAuthorizationErrorInvalidResponse,
    ASAuthorizationErrorNotHandled,
    ASAuthorizationErrorFailed,
    ASAuthorizationErrorNotInteractive,
};
typedef NS_OPTIONS(NSUInteger, ASAuthorizationControllerRequestOptions) {
    ASAuthorizationControllerRequestOptionPreferImmediatelyAvailableCredentials = 1UL << 0,
};

@interface ASAuthorizationRequest : NSObject
@property(nonatomic, readonly, retain) id<ASAuthorizationProvider> provider;
@end
@protocol ASAuthorizationProvider <NSObject>
- (ASAuthorizationRequest *)createRequest;
@end
@protocol ASAuthorizationCredential <NSObject>
@end
@interface ASAuthorization : NSObject
@property(nonatomic, readonly, retain) id<ASAuthorizationProvider> provider;
@property(nonatomic, readonly, retain) id<ASAuthorizationCredential> credential;
@end
@protocol ASAuthorizationControllerDelegate <NSObject>
@optional
- (void)authorizationController:(ASAuthorizationController *)controller
    didCompleteWithAuthorization:(ASAuthorization *)authorization;
- (void)authorizationController:(ASAuthorizationController *)controller didCompleteWithError:(NSError *)error;
@end
@protocol ASAuthorizationControllerPresentationContextProviding <NSObject>
- (ASPresentationAnchor)presentationAnchorForAuthorizationController:(ASAuthorizationController *)controller;
@end
@interface ASAuthorizationController : NSObject
- (instancetype)initWithAuthorizationRequests:(NSArray<ASAuthorizationRequest *> *)authorizationRequests;
@property(nonatomic, readonly, copy) NSArray<ASAuthorizationRequest *> *authorizationRequests;
@property(nonatomic, weak) id<ASAuthorizationControllerDelegate> delegate;
@property(nonatomic, weak) id<ASAuthorizationControllerPresentationContextProviding> presentationContextProvider;
- (void)performRequests;
- (void)performRequestsWithOptions:(ASAuthorizationControllerRequestOptions)options;
- (void)performAutoFillAssistedRequests;
- (void)cancel;
@end
