/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreServices/Files.h>
#include <CoreServices/AEDataModel.h>

typedef int32_t ResFileRefNum;
typedef int16_t ResID;
typedef uint32_t ResType;
typedef char **Handle;
enum { kResFileNotOpened=-1,fsCurPerm=0,fsRdPerm=1,fsWrPerm=2,fsRdWrPerm=3,fsRdWrShPerm=4 };

CF_EXTERN_C_BEGIN
OSErr FSOpenResourceFile(const FSRef *file,UniCharCount nameLength,const UniChar *name,int8_t permissions,ResFileRefNum *result);
void CloseResFile(ResFileRefNum file);
ResFileRefNum CurResFile(void);
void UseResFile(ResFileRefNum file);
OSErr ResError(void);
Handle Get1Resource(ResType type,ResID identifier);
Handle GetResource(ResType type,ResID identifier);
void ReleaseResource(Handle resource);
Handle NewHandle(Size length);
Handle NewHandleClear(Size length);
void DisposeHandle(Handle handle);
void SetHandleSize(Handle handle,Size length);
Size GetHandleSize(Handle handle);
OSErr MemError(void);
CF_EXTERN_C_END
