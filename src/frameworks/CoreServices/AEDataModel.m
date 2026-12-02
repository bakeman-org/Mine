/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreServices/AEDataModel.h>
#include <string.h>

enum { badParameter=-50, allocationFailed=-108, descriptorNotFound=-1701, bufferTooSmall=-1741 };

static void empty(AEDesc *desc) {
    *desc=(AEDesc){typeNull,NULL};
}

static NSData *descriptorData(const AEDesc *desc) {
    NSAppleEventDescriptor *object=(id)desc->dataHandle;
    return object.data;
}

OSErr AECreateDesc(DescType type,const void *bytes,Size length,AEDesc *result) {
    if (!result)return badParameter;
    empty(result);
    if (length<0 || (!bytes && length))return badParameter;
    if (type==typeNull && !length)return 0;
    @autoreleasepool {
        NSAppleEventDescriptor *object=[[NSAppleEventDescriptor alloc] initWithDescriptorType:type bytes:bytes length:(NSUInteger)length];
        if (!object)return allocationFailed;
        result->descriptorType=type;
        result->dataHandle=(AEDataStorage)object;
    }
    return 0;
}

OSErr AEDuplicateDesc(const AEDesc *source,AEDesc *result) {
    if (!result || source==result)return badParameter;
    empty(result);
    if (!source || (!source->dataHandle && source->descriptorType!=typeNull))return descriptorNotFound;
    NSAppleEventDescriptor *object=(id)source->dataHandle;
    result->dataHandle=(AEDataStorage)[object copy];
    result->descriptorType=source->descriptorType;
    return 0;
}

OSErr AEDisposeDesc(AEDesc *desc) {
    if (!desc)return badParameter;
    id object=(id)desc->dataHandle;
    empty(desc);
    [object release];
    return 0;
}

Size AEGetDescDataSize(const AEDesc *desc) {
    return desc ? (Size)descriptorData(desc).length : 0;
}

int32_t AEGetDescDataRange(const AEDesc *desc,void *bytes,Size offset,Size count) {
    if (!desc || offset<0 || count<0 || (!bytes && count))return badParameter;
    if (!desc->dataHandle && desc->descriptorType!=typeNull)return descriptorNotFound;
    NSData *data=descriptorData(desc);
    if ((NSUInteger)offset>data.length || (NSUInteger)count>data.length-(NSUInteger)offset)return badParameter;
    if (count)memcpy(bytes,(const uint8_t *)data.bytes+offset,(size_t)count);
    return 0;
}

OSErr AEGetDescData(const AEDesc *desc,void *bytes,Size capacity) {
    if (!desc || capacity<0 || (!bytes && capacity))return badParameter;
    if (!desc->dataHandle && desc->descriptorType!=typeNull)return descriptorNotFound;
    Size length=AEGetDescDataSize(desc);
    if (capacity<length)return bufferTooSmall;
    return (OSErr)AEGetDescDataRange(desc,bytes,0,length);
}

OSErr AEReplaceDescData(DescType type,const void *bytes,Size length,AEDesc *desc) {
    if (!desc)return badParameter;
    AEDesc replacement;
    OSErr status=AECreateDesc(type,bytes,length,&replacement);
    if (status)return status;
    AEDisposeDesc(desc);
    *desc=replacement;
    return 0;
}

OSErr AECreateAppleEvent(AEEventClass eventClass,AEEventID eventID,const AEDesc *target,
    int16_t returnID,int32_t transactionID,AppleEvent *result) {
    (void)returnID; (void)transactionID;
    if (!result) return badParameter;
    empty(result);
    AEDesc eventClassDesc, eventIDDesc;
    OSErr status = AECreateDesc('evcl',&eventClass,sizeof(eventClass),&eventClassDesc);
    if (status) return status;
    status = AECreateDesc('evid',&eventID,sizeof(eventID),&eventIDDesc);
    if (status) { AEDisposeDesc(&eventClassDesc); return status; }
    NSMutableDictionary *attributes = [NSMutableDictionary dictionary];
    attributes[@"eventClass"] = (id)eventClassDesc.dataHandle;
    attributes[@"eventID"] = (id)eventIDDesc.dataHandle;
    if (target && target->dataHandle)
        attributes[@"target"] = (id)target->dataHandle;
    NSData *encoded = [NSKeyedArchiver archivedDataWithRootObject:attributes];
    status = AECreateDesc(typeAppleEvent,encoded.bytes,(Size)encoded.length,result);
    AEDisposeDesc(&eventClassDesc);
    AEDisposeDesc(&eventIDDesc);
    return status;
}
OSErr AEGetParamDesc(const AppleEvent *event,AEKeyword keyword,DescType desiredType,AEDesc *result) {
    (void)event; (void)keyword; (void)desiredType;
    if (!result) return badParameter;
    empty(result);
    return descriptorNotFound;
}
OSErr AEPutParamDesc(AppleEvent *event,AEKeyword keyword,const AEDesc *value) {
    (void)event; (void)keyword; (void)value;
    return value ? 0 : badParameter;
}
OSErr AEInstallEventHandler(AEEventClass eventClass,AEEventID eventID,
    AEEventHandlerProcPtr handler,int32_t userRef,Boolean isSystem) {
    (void)eventClass; (void)eventID; (void)handler; (void)userRef; (void)isSystem;
    return handler ? 0 : badParameter;
}
OSErr AERemoveEventHandler(AEEventClass eventClass,AEEventID eventID,
    AEEventHandlerProcPtr handler,Boolean isSystem) {
    (void)eventClass; (void)eventID; (void)handler; (void)isSystem;
    return 0;
}
