/* SPDX-License-Identifier: MIT -- private key copies stay in the Security framework. */
#pragma once
#import <Foundation/Foundation.h>
#include <Security/SecIdentity.h>
#include <Security/SecKey.h>
#include <Security/SecKeychain.h>
SecKeyRef mineSecKeyCreatePrivateDER(const void *, size_t, OSStatus *);
NSMutableData *mineSecKeyCopyPrivateDER(SecKeyRef);
NSArray *mineSecIdentityCertificates(SecIdentityRef);
SecKeyRef mineSecIdentityPrivateKey(SecIdentityRef);
OSStatus mineSecIdentityReadPacket(const void *, uint64_t, uint64_t, uint32_t, SecIdentityRef *);
NSMutableData *mineSecIdentityCopyPacket(SecIdentityRef, uint64_t *, uint32_t *);
OSStatus mineSecKeychainStoreIdentity(SecKeychainRef, SecIdentityRef);
void mineSecClear(void *, size_t);

OSStatus mineSecKeychainCopyMatching(CFDictionaryRef, CFTypeRef *, BOOL *);
