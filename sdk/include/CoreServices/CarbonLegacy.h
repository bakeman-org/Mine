/* SPDX-License-Identifier: MIT -- legacy Carbon entry points used by bundled plugins. */
#pragma once
#include <CoreServices/AEDataModel.h>
#include <CoreServices/Files.h>
#include <CoreServices/Resources.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef Handle AliasHandle;

OSErr AESendMessage(void);
OSErr AEStreamCreateEvent(void);
OSErr AEStreamWriteKeyDesc(void);
OSErr AEStreamClose(void);
OSErr FSNewAlias(const FSRef *fromFile,const FSRef *targetFile,AliasHandle *alias);
OSStatus FSCopyAliasInfo(AliasHandle alias,CFStringRef *targetName,CFStringRef *volumeName,
                         CFStringRef *pathString,Boolean *wasChanged,CFURLRef *targetURL);
OSErr Gestalt(void);
const void *GetMacOSStatusCommentString(void);
void HLock(void);
void HUnlock(void);
OSErr PtrToHand(const void *source,Handle *destination,Size size);

#ifdef __cplusplus
}
#endif
void _CSCheckFixDisable(uint64_t);
