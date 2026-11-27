/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class ASAuthorizationWebBrowserPlatformPublicKeyCredential;
typedef NS_ENUM(NSInteger, ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState) {
    ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateAuthorized = 0,
    ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateDenied = 1,
    ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationStateNotDetermined = 2,
};
@interface ASAuthorizationWebBrowserPublicKeyCredentialManager : NSObject
@property(class, nonatomic, readonly) BOOL isDeviceConfiguredForPasskeys;
@property(nonatomic, readonly) ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState
    authorizationStateForPlatformCredentials;
- (void)requestAuthorizationForPublicKeyCredentials:
    (void (^)(ASAuthorizationWebBrowserPublicKeyCredentialManagerAuthorizationState state))completionHandler;
- (void)platformCredentialsForRelyingParty:(NSString *)relyingParty
    completionHandler:(void (^)(NSArray<ASAuthorizationWebBrowserPlatformPublicKeyCredential *> *credentials))completionHandler;
@end
