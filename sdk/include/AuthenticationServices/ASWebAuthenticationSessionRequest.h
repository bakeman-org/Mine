/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>

@class ASWebAuthenticationSessionRequest;
@protocol ASWebAuthenticationSessionRequestDelegate <NSObject>
@optional
- (void)authenticationSessionRequest:(ASWebAuthenticationSessionRequest *)request
    didCompleteWithCallbackURL:(NSURL *)callbackURL;
- (void)authenticationSessionRequest:(ASWebAuthenticationSessionRequest *)request didCancelWithError:(NSError *)error;
@end
@interface ASWebAuthenticationSessionRequest : NSObject <NSCopying>
@property(nonatomic, readonly, copy) NSURL *URL;
@property(nonatomic, readonly, copy) NSString *callbackURLScheme;
@property(nonatomic, readonly) BOOL shouldUseEphemeralSession;
@property(nonatomic, readonly, copy) NSUUID *UUID;
@property(nonatomic, weak) id<ASWebAuthenticationSessionRequestDelegate> delegate;
- (void)completeWithCallbackURL:(NSURL *)callbackURL;
- (void)cancelWithError:(NSError *)error;
@end
