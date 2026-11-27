/* SPDX-License-Identifier: MIT */
#pragma once
#import <AuthenticationServices/ASAuthorizationController.h>

typedef NSString *ASAuthorizationPublicKeyCredentialUserVerificationPreference;
typedef NSString *ASAuthorizationPublicKeyCredentialAttestationKind;
FOUNDATION_EXPORT ASAuthorizationPublicKeyCredentialUserVerificationPreference const
    ASAuthorizationPublicKeyCredentialUserVerificationPreferencePreferred,
    ASAuthorizationPublicKeyCredentialUserVerificationPreferenceRequired,
    ASAuthorizationPublicKeyCredentialUserVerificationPreferenceDiscouraged;
FOUNDATION_EXPORT ASAuthorizationPublicKeyCredentialAttestationKind const
    ASAuthorizationPublicKeyCredentialAttestationKindNone,
    ASAuthorizationPublicKeyCredentialAttestationKindDirect,
    ASAuthorizationPublicKeyCredentialAttestationKindIndirect;

@protocol ASAuthorizationPublicKeyCredentialDescriptor <NSObject>
@property(nonatomic, readonly, copy) NSData *credentialID;
@end
@interface ASAuthorizationPlatformPublicKeyCredentialDescriptor : NSObject <ASAuthorizationPublicKeyCredentialDescriptor>
- (instancetype)initWithCredentialID:(NSData *)credentialID;
@property(nonatomic, readonly, copy) NSData *credentialID;
@end

@interface ASAuthorizationPlatformPublicKeyCredentialAssertionRequest : ASAuthorizationRequest
@property(nonatomic, readonly, copy) NSString *relyingPartyIdentifier;
@property(nonatomic, copy) NSData *challenge;
@property(nonatomic, copy) ASAuthorizationPublicKeyCredentialUserVerificationPreference userVerificationPreference;
@property(nonatomic, copy) NSArray<ASAuthorizationPlatformPublicKeyCredentialDescriptor *> *allowedCredentials;
@end

@interface ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest : ASAuthorizationRequest
@property(nonatomic, readonly, copy) NSString *relyingPartyIdentifier;
@property(nonatomic, copy) NSData *challenge;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *displayName;
@property(nonatomic, copy) NSData *userID;
@property(nonatomic, copy) ASAuthorizationPublicKeyCredentialUserVerificationPreference userVerificationPreference;
@property(nonatomic, copy) ASAuthorizationPublicKeyCredentialAttestationKind attestationPreference;
@property(nonatomic, copy) NSArray<ASAuthorizationPlatformPublicKeyCredentialDescriptor *> *excludedCredentials;
@end

@interface ASAuthorizationPlatformPublicKeyCredentialProvider : NSObject
- (instancetype)initWithRelyingPartyIdentifier:(NSString *)relyingPartyIdentifier;
@property(nonatomic, readonly, copy) NSString *relyingPartyIdentifier;
- (ASAuthorizationPlatformPublicKeyCredentialAssertionRequest *)createCredentialAssertionRequestWithChallenge:(NSData *)challenge;
- (ASAuthorizationPlatformPublicKeyCredentialRegistrationRequest *)createCredentialRegistrationRequestWithChallenge:(NSData *)challenge
    name:(NSString *)name userID:(NSData *)userID;
@end
