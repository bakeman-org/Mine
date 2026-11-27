/* SPDX-License-Identifier: MIT -- real failure for backends not implemented by Mine.
 * Never convert certificate decoding or policy construction into a trusted result.
 */
#include <Security/SecItem.h>
#include <Security/SecKeychain.h>
#include <Security/SecTrust.h>
#include <Security/SecPolicy.h>
#include <CoreFoundation/CoreFoundation.h>
OSStatus SecKeychainCopySearchList(CFArrayRef *result){if(!result)return errSecParam;*result=0;return errSecUnimplemented;}
OSStatus SecKeychainAddCallback(SecKeychainCallback fn,uint32_t events,void *context){(void)events;(void)context;return fn?errSecUnimplemented:errSecParam;}
OSStatus SecTrustSetKeychains(SecTrustRef trust,CFTypeRef keychains){(void)keychains;return trust?errSecUnimplemented:errSecParam;}

