/* SPDX-License-Identifier: MIT */
#pragma once
#include <stdint.h>

typedef uint32_t OSType,DescType,AEKeyword,AEEventClass,AEEventID;
typedef int16_t OSErr;
typedef long Size;
typedef struct MineAEDataStorage **AEDataStorage;

#pragma pack(push, 2)
typedef struct AEDesc {
    DescType descriptorType;
    AEDataStorage dataHandle;
} AEDesc;
#pragma pack(pop)

#ifdef __cplusplus
extern "C" {
#endif
OSErr AECreateDesc(DescType type,const void *bytes,Size length,AEDesc *result);
OSErr AEDuplicateDesc(const AEDesc *source,AEDesc *result);
OSErr AEDisposeDesc(AEDesc *desc);
Size AEGetDescDataSize(const AEDesc *desc);
OSErr AEGetDescData(const AEDesc *desc,void *bytes,Size capacity);
int32_t AEGetDescDataRange(const AEDesc *desc,void *bytes,Size offset,Size count);
OSErr AEReplaceDescData(DescType type,const void *bytes,Size length,AEDesc *desc);
typedef struct AEDesc AppleEvent;
OSErr AECreateAppleEvent(AEEventClass eventClass,AEEventID eventID,const AEDesc *target,
    int16_t returnID,int32_t transactionID,AppleEvent *result);
OSErr AEGetParamDesc(const AppleEvent *event,AEKeyword keyword,DescType desiredType,AEDesc *result);
OSErr AEPutParamDesc(AppleEvent *event,AEKeyword keyword,const AEDesc *value);
typedef OSErr (*AEEventHandlerProcPtr)(const AppleEvent *,AppleEvent *,int32_t);
OSErr AEInstallEventHandler(AEEventClass eventClass,AEEventID eventID,
    AEEventHandlerProcPtr handler,int32_t userRef,Boolean isSystem);
OSErr AERemoveEventHandler(AEEventClass eventClass,AEEventID eventID,
    AEEventHandlerProcPtr handler,Boolean isSystem);
#ifdef __cplusplus
}
#endif
