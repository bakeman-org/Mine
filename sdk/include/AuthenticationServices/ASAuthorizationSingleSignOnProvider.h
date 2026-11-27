/* SPDX-License-Identifier: MIT */
#pragma once
#import <AuthenticationServices/ASAuthorizationController.h>

@interface ASAuthorizationSingleSignOnRequest : ASAuthorizationRequest
@property(nonatomic, copy) NSString *requestedOperation;
@property(nonatomic, copy) NSArray<NSString *> *requestedScopes;
@property(nonatomic, copy) NSArray<NSURLQueryItem *> *authorizationOptions;
@end

@interface ASAuthorizationSingleSignOnProvider : NSObject <ASAuthorizationProvider>
+ (instancetype)authorizationProviderWithIdentityProviderURL:(NSURL *)url;
@property(nonatomic, readonly, copy) NSURL *URL;
@property(nonatomic, readonly) BOOL canPerformAuthorization;
- (ASAuthorizationSingleSignOnRequest *)createRequest;
@end
