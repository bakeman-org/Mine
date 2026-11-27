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
