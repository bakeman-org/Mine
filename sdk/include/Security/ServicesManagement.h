/* SPDX-License-Identifier: MIT -- launchd job query subset. */
#pragma once
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFString.h>
#ifdef __cplusplus
extern "C" {
#endif
extern const CFStringRef kSMDomainSystemLaunchd;
extern const CFStringRef kSMDomainUserLaunchd;
CFArrayRef SMCopyAllJobDictionaries(CFStringRef domain);
Boolean SMLoginItemSetEnabled(CFStringRef identifier, Boolean enabled);
#ifdef __cplusplus
}
#endif
