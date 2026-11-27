/* SPDX-License-Identifier: MIT -- DeviceCheck framework public interface. */
#pragma once
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSErrorDomain const DCErrorDomain;

typedef NS_ENUM(NSInteger, DCError) {
    DCErrorUnknownSystemFailure = 0,
    DCErrorFeatureUnsupported = 1,
    DCErrorInvalidInput = 2,
    DCErrorInvalidKey = 3,
    DCErrorServerUnavailable = 4,
};

@interface DCDevice : NSObject
@property(class, readonly) DCDevice *currentDevice;
@property(readonly, getter=isSupported) BOOL supported;
- (void)generateTokenWithCompletionHandler:(void (^)(NSData *token, NSError *error))completion;
@end

@interface DCAppAttestService : NSObject
@property(class, readonly) DCAppAttestService *sharedService;
@property(readonly, getter=isSupported) BOOL supported;
- (void)generateKeyWithCompletionHandler:(void (^)(NSString *keyId, NSError *error))completionHandler;
- (void)attestKey:(NSString *)keyId
   clientDataHash:(NSData *)clientDataHash
completionHandler:(void (^)(NSData *attestationObject, NSError *error))completionHandler;
- (void)generateAssertion:(NSString *)keyId
           clientDataHash:(NSData *)clientDataHash
        completionHandler:(void (^)(NSData *assertionObject, NSError *error))completionHandler;
@end
