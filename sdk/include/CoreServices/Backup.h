/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreFoundation/CoreFoundation.h>

CF_EXTERN_C_BEGIN
Boolean CSBackupIsItemExcluded(CFURLRef item,Boolean *excludeByPath);
int32_t CSBackupSetItemExcluded(CFURLRef item,Boolean exclude,Boolean excludeByPath);
CFStringRef CSCopyMachineName(void);
CF_EXTERN_C_END
