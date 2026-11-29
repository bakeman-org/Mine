/* SPDX-License-Identifier: MIT -- public Authorization ABI subset. */
#pragma once
#include <Security/SecBase.h>
#include <CoreFoundation/CFString.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct AuthorizationOpaqueRef *AuthorizationRef;
typedef CFStringRef AuthorizationString;
typedef const struct AuthorizationItemSet *AuthorizationRightsRef;
typedef const struct AuthorizationItemSet *AuthorizationEnvironmentRef;
typedef uint32_t AuthorizationFlags;

enum {
    kAuthorizationFlagDefaults = 0,
    kAuthorizationFlagInteractionAllowed = 1 << 0,
    kAuthorizationFlagExtendRights = 1 << 1,
    kAuthorizationFlagPartialRights = 1 << 2,
    kAuthorizationFlagDestroyRights = 1 << 3
};

OSStatus AuthorizationCreate(AuthorizationRightsRef rights,
    AuthorizationEnvironmentRef environment, AuthorizationFlags flags,
    AuthorizationRef *authorization);
OSStatus AuthorizationCopyRights(AuthorizationRef authorization,
    AuthorizationRightsRef rights, AuthorizationEnvironmentRef environment,
    AuthorizationFlags flags, AuthorizationRightsRef *authorizedRights);
OSStatus AuthorizationFree(AuthorizationRef authorization, AuthorizationFlags flags);

#ifdef __cplusplus
}
#endif
