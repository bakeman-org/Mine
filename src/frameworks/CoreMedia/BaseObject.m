/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreMedia/CMBaseObject.h>
#include <stdlib.h>

@interface MineCMDerivedObject : NSObject {
@public
    const CMBaseVTable *table;
    CMBaseClassID classID;
    void *storage;
}
@end
@implementation MineCMDerivedObject
- (void)dealloc {
    if (table && table->baseClass->finalize)
        table->baseClass->finalize((CMBaseObjectRef)self);
    free(storage);
    [super dealloc];
}
@end

OSStatus CMDerivedObjectCreate(CFAllocatorRef allocator, const CMBaseVTable *table,
                               CMBaseClassID classID, CMBaseObjectRef *out) {
    if (!out) return -50;
    *out = NULL;
    if (!classID || !table || !table->baseClass || !table->derivedClass) return -50;
    if (allocator && allocator != kCFAllocatorSystemDefault) return -4;
    MineCMDerivedObject *object = [MineCMDerivedObject new];
    if (!object) return -108;
    size_t size = table->baseClass->derivedStorageSize;
    object->storage = calloc(1, size ? size : 1);
    if (!object->storage) { [object release]; return -108; }
    object->table = table;
    object->classID = classID;
    *out = (CMBaseObjectRef)object;
    return 0;
}

static MineCMDerivedObject *derived(CMBaseObjectRef object) {
    return [(id)object isKindOfClass:[MineCMDerivedObject class]] ? (MineCMDerivedObject *)object : nil;
}
void *CMBaseObjectGetDerivedStorage(CMBaseObjectRef object) {
    MineCMDerivedObject *value = derived(object);
    return value ? value->storage : NULL;
}
const CMBaseVTable *CMBaseObjectGetVTable(CMBaseObjectRef object) {
    MineCMDerivedObject *value = derived(object);
    return value ? value->table : NULL;
}
CMBaseClassID MineCMBaseObjectClassID(CMBaseObjectRef object) {
    MineCMDerivedObject *value = derived(object);
    return value ? value->classID : NULL;
}
