/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CFData.h>
#include <Security/SecRequirement.h>
#include <mine/codesign_cms_abi.h>

/* Supply immutable facts from the same successfully verified CodeDirectory.
 * verifiedCDHash is the canonical 20-byte cdhash. Each referenced fact is required. */
CF_EXTERN_C_BEGIN
OSStatus MineSecRequirementEvaluateVerified(SecRequirementRef requirement, CFStringRef verifiedIdentifier,
                                            CFDataRef verifiedCDHash);
/* verifiedSigner must come from successful CMS verification of that same CodeDirectory. */
OSStatus MineSecRequirementEvaluateVerifiedSigner(SecRequirementRef requirement, CFStringRef verifiedIdentifier,
    CFDataRef verifiedCDHash, const struct mine_codesign_cms_facts *verifiedSigner);
CF_EXTERN_C_END
