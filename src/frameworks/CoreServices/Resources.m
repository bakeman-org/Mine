/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreServices/Resources.h>
#import "MineHandles.h"
#include <mine/file_abi.h>
#include <errno.h>
#include <limits.h>
#include <stdlib.h>
#include <string.h>

enum { invalidParameter=-50, permissionDenied=-54, ioError=-36, missingFile=-43,
       outOfMemory=-108, malformedMap=-199, missingResource=-192, missingResourceFile=-193 };

@interface MineResource : NSObject { @public char *bytes;size_t length; }
- (instancetype)initWithBytes:(const void *)data length:(size_t)size;
@end
@implementation MineResource
- (instancetype)initWithBytes:(const void *)data length:(size_t)size {
    if (!(self=[super init]))return nil;
    bytes=malloc(size ? size : 1);
    if (!bytes) { [self release];return nil; }
    length=size;
    if (size && data)memcpy(bytes,data,size);
    return self;
}
- (void)dealloc { free(bytes);[super dealloc]; }
@end

@interface MineResourceFile : NSObject {
@public ResFileRefNum number;NSData *data;NSMutableDictionary *loaded;
    size_t dataOffset,dataEnd,mapEnd,typeList;
    NSArray *layers;
}
- (instancetype)initWithData:(NSData *)fork;
- (MineResource *)resourceWithType:(ResType)type identifier:(ResID)identifier;
- (NSDictionary<NSNumber *,NSData *> *)copyResourcesOfType:(ResType)type;
@end

static uint16_t read16(const uint8_t *bytes) { return (uint16_t)(bytes[0]<<8|bytes[1]); }
static uint32_t read32(const uint8_t *bytes) { return (uint32_t)read16(bytes)<<16|read16(bytes+2); }
static size_t minusOneCount(const uint8_t *bytes) {
    uint16_t count=read16(bytes);
    return count==UINT16_MAX ? 0 : (size_t)count+1;
}

static _Thread_local OSErr resourceError;
static _Thread_local OSErr memoryError;

@implementation MineResourceFile
- (instancetype)initWithData:(NSData *)fork {
    if (!(self=[super init]))return nil;
    const uint8_t *bytes=fork.bytes;
    size_t size=fork.length;
    if (size<16)goto invalid;
    dataOffset=read32(bytes);
    size_t map=read32(bytes+4),dataSize=read32(bytes+8),mapSize=read32(bytes+12);
    if (dataOffset<16 || dataOffset>size || dataSize>size-dataOffset || map<16 || map>size ||
        mapSize<28 || mapSize>size-map)goto invalid;
    dataEnd=dataOffset+dataSize;mapEnd=map+mapSize;
    if (map<dataEnd && dataOffset<mapEnd)goto invalid;
    typeList=map+read16(bytes+map+24);
    if (typeList<map+28 || typeList>mapEnd-2)goto invalid;
    size_t count=minusOneCount(bytes+typeList);
    if (count>(mapEnd-typeList-2)/8)goto invalid;
    for (size_t index=0;index<count;++index) {
        const uint8_t *entry=bytes+typeList+2+8*index;
        size_t references=typeList+read16(entry+6);
        if (references<typeList+2+8*count || references>mapEnd || minusOneCount(entry+4)>(mapEnd-references)/12)
            goto invalid;
    }
    data=[fork retain];loaded=[NSMutableDictionary new];
    return self;
invalid:
    [self release];return nil;
}
- (MineResource *)resourceWithType:(ResType)type identifier:(ResID)identifier {
    uint64_t key=(uint64_t)type<<16|(uint16_t)identifier;
    MineResource *cached=loaded[@(key)];
    if (cached)return cached;
    if (layers) {
        for (MineResourceFile *layer in layers) {
            MineResource *resource=[layer resourceWithType:type identifier:identifier];
            if (resource) {
                loaded[@(key)]=resource;
                [layer->loaded removeObjectForKey:@(key)];
                return resource;
            }
            if (resourceError) break;
        }
        return nil;
    }
    const uint8_t *bytes=data.bytes;
    size_t count=minusOneCount(bytes+typeList);
    for (size_t index=0;index<count;++index) {
        const uint8_t *entry=bytes+typeList+2+8*index;
        if (read32(entry)!=type)continue;
        size_t references=typeList+read16(entry+6),items=minusOneCount(entry+4);
        for (size_t item=0;item<items;++item) {
            const uint8_t *ref=bytes+references+12*item;
            if ((ResID)read16(ref)!=identifier)continue;
            size_t offset=dataOffset+(read32(ref+4)&0xFFFFFFu);
            if (offset>dataEnd || dataEnd-offset<4 || read32(bytes+offset)>dataEnd-offset-4) {
                resourceError=malformedMap;return nil;
            }
            MineResource *resource=[[MineResource alloc] initWithBytes:bytes+offset+4 length:read32(bytes+offset)];
            if (!resource) { resourceError=outOfMemory;return nil; }
            loaded[@(key)]=resource;
            return [resource autorelease];
        }
    }
    return nil;
}
- (NSDictionary<NSNumber *,NSData *> *)copyResourcesOfType:(ResType)type {
    const uint8_t *bytes=data.bytes;
    size_t count=minusOneCount(bytes+typeList);
    NSMutableDictionary *result=[NSMutableDictionary new];
    for (size_t i=0;i<count;++i) {
        const uint8_t *entry=bytes+typeList+2+8*i;
        if (read32(entry)!=type) continue;
        const uint8_t *references=bytes+typeList+read16(entry+6);
        for (size_t j=0;j<minusOneCount(entry+4);++j) {
            const uint8_t *reference=references+12*j;
            size_t offset=dataOffset+(read32(reference+4)&0xFFFFFFu);
            if (offset>dataEnd || dataEnd-offset<4 || read32(bytes+offset)>dataEnd-offset-4) {
                resourceError=malformedMap;
                [result release];
                return nil;
            }
            result[@((ResID)read16(reference))]=[NSData dataWithBytes:bytes+offset+4 length:read32(bytes+offset)];
        }
    }
    return result;
}
- (void)dealloc { [data release];[layers release];[loaded release];[super dealloc]; }
@end

static NSMutableArray *files;
static NSMutableDictionary *handles;
static ResFileRefNum currentFile,nextFile=1;

static MineResourceFile *findFile(ResFileRefNum number) {
    for (MineResourceFile *file in files)if (file->number==number)return file;
    return nil;
}

static NSData *readFork(const FSRef *file,UniCharCount nameLength,const UniChar *name) {
    char path[PATH_MAX];
    resourceError=(OSErr)FSRefMakePath(file,(UInt8 *)path,sizeof(path));
    if (resourceError)return nil;
    if (!nameLength) {
        NSString *filePath=[NSString stringWithUTF8String:path];
        NSData *data=[NSData dataWithContentsOfFile:filePath];
        if (!data)resourceError=ioError;
        return data;
    }
    HFSUniStr255 fork;
    FSGetResourceForkName(&fork);
    if (nameLength!=fork.length || memcmp(name,fork.unicode,nameLength*sizeof(*name))) {
        resourceError=missingFile;return nil;
    }
    const char *attribute="com.apple.ResourceFork";
    long length=mine_file_read_attribute(path,attribute,NULL,0,1);
    if (length<0) { resourceError=(errno==ENOATTR || errno==ENOENT) ? missingFile : ioError;return nil; }
    if (!length)return [NSData data];
    void *bytes=malloc((size_t)length);
    if (!bytes) { resourceError=outOfMemory;return nil; }
    long actual=mine_file_read_attribute(path,attribute,bytes,(size_t)length,1);
    if (actual<0) { free(bytes);resourceError=ioError;return nil; }
    return [NSData dataWithBytesNoCopy:bytes length:(size_t)actual];
}

NSDictionary<NSNumber *,NSData *> *mineCopyResourcesOfType(const FSRef *reference,ResType type,OSErr *status) {
    resourceError=0;
    HFSUniStr255 name;
    FSGetResourceForkName(&name);
    NSData *data=readFork(reference,name.length,name.unicode);
    if (!data && resourceError==missingFile) data=readFork(reference,0,NULL);
    if (!data) { *status=resourceError; return nil; }
    MineResourceFile *map=[[MineResourceFile alloc] initWithData:data];
    if (!map) { *status=malformedMap; return nil; }
    resourceError=0;
    NSDictionary *resources=[map copyResourcesOfType:type];
    [map release];
    *status=resourceError;
    return resources;
}

static OSErr registerResourceFile(MineResourceFile *file,ResFileRefNum *result) {
    @synchronized(MineResourceFile.class) {
        if (nextFile==INT32_MAX) return resourceError=outOfMemory;
        if (!files) files=[NSMutableArray new];
        *result=currentFile=file->number=nextFile++;
        [files addObject:file];
        return resourceError=0;
    }
}
int mine_open_bundle_resource_files(NSBundle *bundle,int *common,int *localized,BOOL combine) {
    if (!bundle || (!common && !localized)) return resourceError=invalidParameter;
    @autoreleasepool {
        NSString *base=bundle.resourcePath;
        NSString *exe=[bundle.executablePath lastPathComponent];
        NSString *global=base && exe ? [base stringByAppendingPathComponent:[exe stringByAppendingPathExtension:@"rsrc"]] : nil;
        NSString *local=nil;
        for (NSString *lang in bundle.preferredLocalizations) {
            NSString *directory=[base stringByAppendingPathComponent:[lang stringByAppendingPathExtension:@"lproj"]];
            NSString *candidate=[directory stringByAppendingPathComponent:@"Localized.rsrc"];
            if ([NSFileManager.defaultManager fileExistsAtPath:candidate]) { local=candidate;break; }
        }
        NSMutableArray *parts=[NSMutableArray array];
        NSString *paths[]={global,local};
        int *outputs[]={common,localized};
        for (int i=0;i<2;i++) {
            if (!paths[i] || (!combine && !outputs[i])) continue;
            NSData *content=[NSData dataWithContentsOfFile:paths[i]];
            if (!content) continue;
            MineResourceFile *file=[[[MineResourceFile alloc] initWithData:content] autorelease];
            if (!file) {
                if (!combine && common && *common>=0) { CloseResFile(*common); *common=-1; }
                return resourceError=malformedMap;
            }
            [parts insertObject:file atIndex:0]; // localized resources take precedence
            if (!combine && registerResourceFile(file,outputs[i])) {
                if (i && common && *common>=0) { CloseResFile(*common); *common=-1; }
                return resourceError=outOfMemory;
            }
        }
        if (!parts.count) return resourceError=missingFile;
        if (!combine) return resourceError=0;
        MineResourceFile *map=parts.firstObject;
        if (parts.count>1) {
            map=[[[MineResourceFile alloc] init] autorelease];
            map->layers=[parts copy];
            map->loaded=[NSMutableDictionary new];
        }
        return registerResourceFile(map,common);
    }
}
OSErr FSOpenResourceFile(const FSRef *reference,UniCharCount nameLength,const UniChar *name,int8_t permissions,ResFileRefNum *result) {
    if (!result)return resourceError=invalidParameter;
    *result=kResFileNotOpened;
    if (!reference || (nameLength && !name))return resourceError=invalidParameter;
    if (permissions!=fsCurPerm && permissions!=fsRdPerm)return resourceError=permissionDenied;
    @autoreleasepool {
        NSData *data=readFork(reference,nameLength,name);
        if (!data)return resourceError;
        MineResourceFile *file=[[MineResourceFile alloc] initWithData:data];
        if (!file)return resourceError=malformedMap;
        OSErr status=registerResourceFile(file,result);
        [file release];
        return status;
    }
}

void CloseResFile(ResFileRefNum number) {
    @synchronized(MineResourceFile.class) {
        MineResourceFile *file=findFile(number);
        if (!file) { resourceError=missingResourceFile;return; }
        [files removeObjectIdenticalTo:file];
        MineResourceFile *last=files.lastObject;
        if (currentFile==number)currentFile=last ? last->number : 0;
        resourceError=0;
    }
}
void UseResFile(ResFileRefNum number) {
    @synchronized(MineResourceFile.class) {
        if (!findFile(number)) { resourceError=missingResourceFile;return; }
        currentFile=number;resourceError=0;
    }
}
ResFileRefNum CurResFile(void) {
    @synchronized(MineResourceFile.class) { return currentFile; }
}
OSErr ResError(void) { return resourceError; }

static Handle getResource(ResType type,ResID identifier,BOOL currentOnly) {
    @autoreleasepool {
        @synchronized(MineResourceFile.class) {
            resourceError=0;
            MineResource *resource=[findFile(currentFile) resourceWithType:type identifier:identifier];
            if (!currentOnly && !resource && !resourceError) {
                for (MineResourceFile *file in files.reverseObjectEnumerator) {
                    if (file->number==currentFile)continue;
                    resource=[file resourceWithType:type identifier:identifier];
                    if (resource || resourceError)break;
                }
            }
            if (resource)return &resource->bytes;
            if (!resourceError)resourceError=missingResource;
            return NULL;
        }
    }
}
Handle Get1Resource(ResType type,ResID identifier) { return getResource(type,identifier,YES); }
Handle GetResource(ResType type,ResID identifier) { return getResource(type,identifier,NO); }

static MineResource *lookupHandle(Handle handle) {
    if (!handle)return nil;
    MineResource *result=handles[@((uintptr_t)handle)];
    if (result)return result;
    for (MineResourceFile *file in files)
        for (MineResource *resource in file->loaded.objectEnumerator)
            if (&resource->bytes==handle)return resource;
    return nil;
}

void ReleaseResource(Handle handle) {
    @synchronized(MineResourceFile.class) {
        for (MineResourceFile *file in files) {
            for (NSNumber *key in file->loaded) {
                MineResource *resource=file->loaded[key];
                if (&resource->bytes!=handle)continue;
                [file->loaded removeObjectForKey:key];
                resourceError=0;
                return;
            }
        }
    }
    resourceError=missingResource;
}

Handle NewHandle(Size length) {
    if (length<0) { memoryError=invalidParameter;return NULL; }
    @autoreleasepool {
        MineResource *value=[[MineResource alloc] initWithBytes:NULL length:(size_t)length];
        if (!value) { memoryError=outOfMemory;return NULL; }
        Handle handle=&value->bytes;
        @synchronized(MineResourceFile.class) {
            if (!handles)handles=[NSMutableDictionary new];
            handles[@((uintptr_t)handle)]=value;
        }
        [value release];memoryError=0;
        return handle;
    }
}
Handle NewHandleClear(Size length) {
    Handle handle=NewHandle(length);
    if (handle && length)memset(*handle,0,(size_t)length);
    return handle;
}
void DisposeHandle(Handle handle) {
    @autoreleasepool {
        @synchronized(MineResourceFile.class) {
            NSNumber *key=@((uintptr_t)handle);
            if (handles[key]) { [handles removeObjectForKey:key];memoryError=0; }
            else memoryError=missingResource;
        }
    }
}
static BOOL resizeHandle(MineResource *value,Size length) {
    if (!value || length<0) { memoryError=invalidParameter;return NO; }
    char *bytes=realloc(value->bytes,length ? (size_t)length : 1);
    if (!bytes) { memoryError=outOfMemory;return NO; }
    value->bytes=bytes;value->length=(size_t)length;memoryError=0;
    return YES;
}
void SetHandleSize(Handle handle,Size length) {
    @synchronized(MineResourceFile.class) { resizeHandle(lookupHandle(handle),length); }
}
Size GetHandleSize(Handle handle) {
    @synchronized(MineResourceFile.class) {
        MineResource *value=lookupHandle(handle);
        memoryError=value ? 0 : missingResource;
        return value ? (Size)value->length : 0;
    }
}
OSErr MemError(void) { return memoryError; }

NSData *mineCopyHandleData(Handle handle) {
    @synchronized(MineResourceFile.class) {
        MineResource *value=lookupHandle(handle);
        return value ? [[NSData alloc] initWithBytes:value->bytes length:value->length] : nil;
    }
}
BOOL mineReplaceHandleData(Handle handle,NSData *data) {
    @synchronized(MineResourceFile.class) {
        MineResource *value=lookupHandle(handle);
        if (!resizeHandle(value,(Size)data.length))return NO;
        if (data.length)memcpy(value->bytes,data.bytes,data.length);
        return YES;
    }
}
