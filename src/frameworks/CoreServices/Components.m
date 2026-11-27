/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreServices/Components.h>
#import "MineHandles.h"
#include <dlfcn.h>
#include <limits.h>
#include <string.h>

enum { badParameter=-50,allocationFailed=-108,invalidComponent=-3000,
       unsupportedComponent=-4,missingComponentResource=-192,malformedComponentResource=-199 };

@interface MineComponentRecord : NSObject {
@public ComponentDescription description;ComponentRoutineUPP routine;
    NSData *name,*info,*icon;
    NSString *executable,*entryPoint;
    NSUInteger liveInstances;
}
@end
@implementation MineComponentRecord
- (void)dealloc { [name release];[info release];[icon release];[executable release];[entryPoint release];[super dealloc]; }
@end

@interface MineComponentConnection : NSObject {
@public MineComponentRecord *component;Handle storage;
    BOOL closing;
}
@end
@implementation MineComponentConnection
- (void)dealloc { [component release];[super dealloc]; }
@end

static NSMutableArray<MineComponentRecord *> *registered;
static NSMutableDictionary<NSValue *,MineComponentConnection *> *connections;

static MineComponentRecord *registeredComponent(Component handle) {
    for (MineComponentRecord *record in registered)if ((Component)record==handle)return record;
    return nil;
}
static MineComponentConnection *connection(ComponentInstance handle) {
    return handle ? connections[[NSValue valueWithPointer:handle]] : nil;
}
static BOOL matches(ComponentDescription item,const ComponentDescription *query) {
    return !query || ((!query->componentType || query->componentType==item.componentType) &&
        (!query->componentSubType || query->componentSubType==item.componentSubType) &&
        (!query->componentManufacturer || query->componentManufacturer==item.componentManufacturer) &&
        ((item.componentFlags^query->componentFlags)&query->componentFlagsMask)==0);
}

static ComponentResult invoke(MineComponentRecord *record,int16_t selector,void *argument,Handle storage) {
    ComponentRoutineUPP routine;
    @synchronized(record) { routine=record->routine; }
    if (!routine && record->executable) {
        void *image=dlopen(record->executable.fileSystemRepresentation,RTLD_NOW|RTLD_LOCAL);
        if (image) {
            routine=(ComponentRoutineUPP)dlsym(image,record->entryPoint.UTF8String);
            // Mine pins initialized guest images, including their entry points.
            dlclose(image);
        }
        if (!routine) return invalidComponent;
        @synchronized(record) { record->routine=routine; }
    }
    if (!routine) return invalidComponent;
    ComponentParameters parameters={.paramSize=sizeof(long),.what=selector,.params={(long)(uintptr_t)argument}};
    return routine(&parameters,storage);
}

static Component registerRecord(MineComponentRecord *record,int16_t options) {
    ComponentDescription description=record->description;
    @synchronized(MineComponentRecord.class) {
        if (options&registerComponentNoDuplicates) {
            for (MineComponentRecord *other in registered) {
                if (other->description.componentType==description.componentType &&
                    other->description.componentSubType==description.componentSubType &&
                    other->description.componentManufacturer==description.componentManufacturer &&
                    other->description.componentFlags==description.componentFlags) return NULL;
            }
        }
        if (!registered)registered=[NSMutableArray new];
        if (options&registerComponentAfterExisting)[registered addObject:record];
        else [registered insertObject:record atIndex:0];
    }
    Component handle=(Component)record;
    if (description.componentFlags&cmpWantsRegisterMessage && invoke(record,kComponentRegisterSelect,handle,NULL)) {
        @synchronized(MineComponentRecord.class) { [registered removeObjectIdenticalTo:record]; }
        return NULL;
    }
    return handle;
}
Component RegisterComponent(ComponentDescription *description,ComponentRoutineUPP routine,int16_t options,
                            Handle name,Handle info,Handle icon) {
    if (!description || !description->componentType || !routine || (options&~7))return NULL;
    @autoreleasepool {
        MineComponentRecord *record=[MineComponentRecord new];
        record->description=*description;
        record->routine=routine;
        record->name=mineCopyHandleData(name);
        record->info=mineCopyHandleData(info);
        record->icon=mineCopyHandleData(icon);
        if ((name && !record->name) || (info && !record->info) || (icon && !record->icon)) {
            [record release];return NULL;
        }
        Component handle=registerRecord(record,options);
        [record release];
        return handle;
    }
}

static uint16_t componentUInt16(const uint8_t *bytes) { return (uint16_t)(bytes[0]<<8|bytes[1]); }
static uint32_t componentUInt32(const uint8_t *bytes) {
    return (uint32_t)componentUInt16(bytes)<<16|componentUInt16(bytes+2);
}
static NSString *componentExecutable(NSString *path) {
    for (NSString *parent=path.stringByDeletingLastPathComponent; parent.length;) {
        if ([parent.pathExtension.lowercaseString isEqualToString:@"component"])
            return [NSBundle bundleWithPath:parent].executablePath;
        NSString *next=parent.stringByDeletingLastPathComponent;
        if ([next isEqualToString:parent]) break;
        parent=next;
    }
    return path;
}
static NSString *entryPointName(NSData *resource) {
    const uint8_t *bytes=resource.bytes;
    if (!resource.length) return nil;
    size_t length=resource.length-1;
    if (bytes[0]==length) ++bytes; // Rez Pascal string.
    else if (bytes[length]!=0) return nil;
    if (!length || memchr(bytes,0,length)) return nil;
    return [[[NSString alloc] initWithBytes:bytes length:length encoding:NSASCIIStringEncoding] autorelease];
}
OSErr RegisterComponentFileRef(const FSRef *reference,int16_t options) {
    if (!reference || (options&~7)) return badParameter;
    if (options&registerComponentGlobal) return unsupportedComponent;
    @autoreleasepool {
        char path[PATH_MAX];
        OSStatus status=FSRefMakePath(reference,(UInt8 *)path,sizeof(path));
        if (status) return (OSErr)status;
        NSString *resourcePath=[NSString stringWithUTF8String:path];
        BOOL directory=NO;
        [NSFileManager.defaultManager fileExistsAtPath:resourcePath isDirectory:&directory];
        NSString *executable=directory ? [NSBundle bundleWithPath:resourcePath].executablePath :
                                         componentExecutable(resourcePath);
        FSRef resourceRef=*reference;
        if (directory) {
            NSString *resources=[NSBundle bundleWithPath:resourcePath].resourcePath;
            if (!resources || !executable) return missingComponentResource;
            NSString *basename=executable.lastPathComponent;
            NSString *file=[resources stringByAppendingPathComponent:[basename stringByAppendingPathExtension:@"rsrc"]];
            status=FSPathMakeRef((const UInt8 *)file.fileSystemRepresentation,&resourceRef,NULL);
            if (status) return (OSErr)status;
        }
        enum { descriptorType=0x74686e67, entryType=0x646c6c65 };
#if defined(__aarch64__)
        enum { nativePlatform=9 };
#else
        enum { nativePlatform=8 };
#endif
        OSErr resourceStatus=0;
        NSDictionary *descriptors=[mineCopyResourcesOfType(&resourceRef,descriptorType,&resourceStatus) autorelease];
        if (resourceStatus) return resourceStatus;
        if (!descriptors.count || !executable) return missingComponentResource;
        NSDictionary *entries=[mineCopyResourcesOfType(&resourceRef,entryType,&resourceStatus) autorelease];
        if (resourceStatus) return resourceStatus;
        NSMutableArray<MineComponentRecord *> *records=[NSMutableArray array];
        for (NSNumber *identifier in [[descriptors allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            NSData *descriptor=descriptors[identifier];
            const uint8_t *bytes=descriptor.bytes;
            if (descriptor.length<44) return malformedComponentResource;
            ComponentDescription value={componentUInt32(bytes),componentUInt32(bytes+4),componentUInt32(bytes+8),
                                        componentUInt32(bytes+12),componentUInt32(bytes+16)};
            ResType codeType=componentUInt32(bytes+20);
            ResID codeID=(ResID)componentUInt16(bytes+24);
            if (descriptor.length>=58 && (componentUInt32(bytes+48)&8)) {
                uint32_t count=componentUInt32(bytes+54);
                if (count>(descriptor.length-58)/12) return malformedComponentResource;
                codeType=0;
                for (uint32_t i=0;i<count;++i) {
                    const uint8_t *platform=bytes+58+12*i;
                    if (componentUInt16(platform+10)!=nativePlatform) continue;
                    value.componentFlags=componentUInt32(platform);
                    codeType=componentUInt32(platform+4);
                    codeID=(ResID)componentUInt16(platform+8);
                    break;
                }
            }
            if (!value.componentType || codeType!=entryType) continue;
            NSString *symbol=entryPointName(entries[@(codeID)]);
            if (!symbol) return missingComponentResource;
            MineComponentRecord *record=[MineComponentRecord new];
            record->description=value;
            record->executable=[executable copy];
            record->entryPoint=[symbol copy];
            [records addObject:record];
            [record release];
        }
        if (!records.count) return unsupportedComponent;
        NSMutableArray<NSValue *> *installed=[NSMutableArray array];
        for (MineComponentRecord *record in records) {
            Component result=registerRecord(record,options);
            if (!result) {
                for (NSValue *previous in installed.reverseObjectEnumerator) UnregisterComponent(previous.pointerValue);
                return invalidComponent;
            }
            [installed addObject:[NSValue valueWithPointer:result]];
        }
        return 0;
    }
}

OSErr UnregisterComponent(Component handle) {
    MineComponentRecord *record;
    @synchronized(MineComponentRecord.class) {
        record=registeredComponent(handle);
        if (!record || record->liveInstances)return invalidComponent;
        [record retain];[registered removeObjectIdenticalTo:record];
    }
    if (record->description.componentFlags&cmpWantsRegisterMessage)invoke(record,kComponentUnregisterSelect,handle,NULL);
    [record release];
    return 0;
}

Component FindNextComponent(Component previous,const ComponentDescription *query) {
    @synchronized(MineComponentRecord.class) {
        BOOL search=!previous;
        for (MineComponentRecord *record in registered) {
            if (search && matches(record->description,query))return (Component)record;
            if ((Component)record==previous)search=YES;
        }
    }
    return NULL;
}
long CountComponents(const ComponentDescription *query) {
    long count=0;
    @synchronized(MineComponentRecord.class) {
        for (MineComponentRecord *record in registered)if (matches(record->description,query))++count;
    }
    return count;
}

OSErr GetComponentInfo(Component handle,ComponentDescription *description,Handle name,Handle info,Handle icon) {
    MineComponentRecord *record;
    @synchronized(MineComponentRecord.class) {
        MineComponentConnection *instance=connection((ComponentInstance)handle);
        record=[(instance ? instance->component : registeredComponent(handle)) retain];
    }
    if (!record)return invalidComponent;
    if (description)*description=record->description;
    BOOL copied=(!name || mineReplaceHandleData(name,record->name)) &&
        (!info || mineReplaceHandleData(info,record->info)) && (!icon || mineReplaceHandleData(icon,record->icon));
    [record release];
    return copied ? 0 : allocationFailed;
}

OSErr OpenAComponent(Component handle,ComponentInstance *result) {
    if (!result)return badParameter;
    *result=NULL;
    MineComponentConnection *instance;
    @synchronized(MineComponentRecord.class) {
        MineComponentRecord *record=registeredComponent(handle);
        if (!record)return invalidComponent;
        instance=[MineComponentConnection new];
        instance->component=[record retain];
        if (!connections)connections=[NSMutableDictionary new];
        connections[[NSValue valueWithPointer:instance]]=instance;
        ++record->liveInstances;
    }
    ComponentResult status=invoke(instance->component,kComponentOpenSelect,instance,NULL);
    if (status)CloseComponent((ComponentInstance)instance);
    else *result=(ComponentInstance)instance;
    [instance release];
    return (OSErr)status;
}
ComponentInstance OpenComponent(Component handle) {
    ComponentInstance result=NULL;
    OpenAComponent(handle,&result);
    return result;
}
OSErr CloseComponent(ComponentInstance handle) {
    MineComponentConnection *instance;
    Handle storage;
    @synchronized(MineComponentRecord.class) {
        instance=connection(handle);
        if (!instance || instance->closing)return invalidComponent;
        instance->closing=YES;
        storage=instance->storage;
        [instance retain];
    }
    ComponentResult status=invoke(instance->component,kComponentCloseSelect,instance,storage);
    @synchronized(MineComponentRecord.class) {
        [connections removeObjectForKey:[NSValue valueWithPointer:handle]];
        --instance->component->liveInstances;
    }
    [instance release];
    return (OSErr)status;
}
Handle GetComponentInstanceStorage(ComponentInstance handle) {
    @synchronized(MineComponentRecord.class) {
        MineComponentConnection *instance=connection(handle);
        return instance ? instance->storage : NULL;
    }
}
void SetComponentInstanceStorage(ComponentInstance handle,Handle storage) {
    @synchronized(MineComponentRecord.class) {
        MineComponentConnection *instance=connection(handle);
        if (instance)instance->storage=storage;
    }
}
