/* SPDX-License-Identifier: MIT */
#import <Foundation/NSData.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/Foundation.h>
#include <IOKit/IOKitLib.h>
#include <mine/iokit_abi.h>
#include <iconv.h>
#include <string.h>

const mach_port_t kIOMasterPortDefault = MACH_PORT_NULL;
const mach_port_t kIOMainPortDefault = MACH_PORT_NULL;
kern_return_t IOMainPort(mach_port_t bootstrap, mach_port_t *port) {
    (void)bootstrap;
    return mine_iokit_main(port);
}
kern_return_t IOMasterPort(mach_port_t bootstrap, mach_port_t *port) {
    return IOMainPort(bootstrap, port);
}

static CFMutableDictionaryRef matching(NSString *key, const char *name) {
    if (!name)
        return NULL;
    @autoreleasepool {
        size_t length = strlen(name);
        if (length > SIZE_MAX / 2)
            return NULL;
        NSMutableData *units = [NSMutableData dataWithLength:length * 2];
        iconv_t converter = iconv_open("UTF-16LE", "macintosh");
        if (converter == (iconv_t)-1)
            return NULL;
        char *input = (char *)name, *output = units.mutableBytes;
        size_t left = length, available = units.length;
        size_t result = iconv(converter, &input, &left, &output, &available);
        iconv_close(converter);
        if (result == (size_t)-1)
            return NULL;
        NSString *value = [NSString stringWithCharacters:units.bytes
                                                  length:(units.length - available) / 2];
        NSMutableDictionary *dictionary = [[NSMutableDictionary alloc] initWithCapacity:1];
        [dictionary setObject:value forKey:key];
        return (CFMutableDictionaryRef)dictionary;
    }
}
CFMutableDictionaryRef IOServiceMatching(const char *className) {
    return matching(@"IOProviderClass", className);
}
CFMutableDictionaryRef IOBSDNameMatching(mach_port_t port, uint32_t options, const char *name) {
    (void)port;
    (void)options;
    return matching(@"BSD Name", name);
}
CFMutableDictionaryRef IORegistryEntryIDMatching(uint64_t entryID) {
    NSMutableDictionary *dictionary = [[NSMutableDictionary alloc] initWithCapacity:1];
    [dictionary setObject:@(entryID) forKey:@"IORegistryEntryID"];
    return (CFMutableDictionaryRef)dictionary;
}
static uint64_t registryID(io_registry_entry_t object, const struct mine_iokit_info *info) {
    if (info->flags & MINE_IOKIT_DISPLAY_CONTROLLER) {
        struct mine_iokit_pci_info pci;
        if (!mine_iokit_get_pci(object, &pci)) return pci.registry_id;
    }
    return mine_iokit_catalog_id(info);
}
static NSDictionary *platformProperties(io_registry_entry_t object) {
    struct mine_iokit_platform_info info={.struct_size=sizeof(info),.version=MINE_IOKIT_PLATFORM_INFO_VERSION};
    if (mine_iokit_get_platform(object,&info)) return nil;
    NSMutableDictionary *properties=[NSMutableDictionary dictionary];
    /* Firmware byte-string properties remain CFData, including their NUL.
     * UUID and serial are CFStrings in the I/O Registry contract. */
    if (info.flags&MINE_IOKIT_PLATFORM_MANUFACTURER)
        properties[@"manufacturer"]=[NSData dataWithBytes:info.manufacturer length:strlen(info.manufacturer)+1];
    if (info.flags&MINE_IOKIT_PLATFORM_MODEL)
        properties[@"model"]=[NSData dataWithBytes:info.model length:strlen(info.model)+1];
    if (info.flags&MINE_IOKIT_PLATFORM_VERSION)
        properties[@"version"]=[NSData dataWithBytes:info.version_name length:strlen(info.version_name)+1];
    if (info.flags&MINE_IOKIT_PLATFORM_BOARD)
        properties[@"board-id"]=[NSData dataWithBytes:info.board_id length:strlen(info.board_id)+1];
    if (info.flags&MINE_IOKIT_PLATFORM_SERIAL) {
        NSString *serial=[NSString stringWithUTF8String:info.serial];
        if (serial) properties[@"IOPlatformSerialNumber"]=serial;
    }
    if (info.flags&MINE_IOKIT_PLATFORM_UUID) properties[@"IOPlatformUUID"]=[NSString stringWithUTF8String:info.uuid];
    return properties;
}
kern_return_t IOServiceGetMatchingServices(mach_port_t port,CFDictionaryRef criteria,io_iterator_t *out) {
    if(out)*out=IO_OBJECT_NULL;
    @autoreleasepool {
        NSDictionary *match=(id)criteria;
        @try {
            if(!out || ![match isKindOfClass:NSDictionary.class])return kIOReturnBadArgument;
            if(port!=kIOMainPortDefault && !mine_iokit_valid_main(port))return KERN_INVALID_NAME;
            for (id key in match)
                if (![key isEqual:@"IOProviderClass"] && ![key isEqual:@"BSD Name"] && ![key isEqual:@"IOName"] &&
                    ![key isEqual:@"IONameMatch"] && ![key isEqual:@"IORegistryEntryID"]) return kIOReturnUnsupported;
            NSString *provider = match[@"IOProviderClass"], *bsd = match[@"BSD Name"];
            NSString *name = match[@"IOName"], *nameMatch = match[@"IONameMatch"];
            NSNumber *entryID = match[@"IORegistryEntryID"];
            if ((provider && ![provider isKindOfClass:NSString.class]) || (bsd && ![bsd isKindOfClass:NSString.class]) ||
                (name && ![name isKindOfClass:NSString.class]) || (nameMatch && ![nameMatch isKindOfClass:NSString.class]) ||
                (entryID && ![entryID isKindOfClass:NSNumber.class])) return kIOReturnBadArgument;
            if (name && nameMatch && ![name isEqual:nameMatch]) return mine_iokit_query("MineNotRegistered", NULL, out);
            uint64_t wanted = [entryID unsignedLongLongValue];
            return mine_iokit_match(provider.UTF8String, bsd.UTF8String, (name ?: nameMatch).UTF8String,
                                    entryID ? &wanted : NULL, out);
        } @finally { [match release]; }
    }
}
io_service_t IOServiceGetMatchingService(mach_port_t port,CFDictionaryRef match) {
    io_iterator_t iterator=IO_OBJECT_NULL;
    if(IOServiceGetMatchingServices(port,match,&iterator)!=KERN_SUCCESS)return IO_OBJECT_NULL;
    io_service_t result=IOIteratorNext(iterator);IOObjectRelease(iterator);return result;
}
io_object_t IOIteratorNext(io_iterator_t iterator) { return mine_iokit_next(iterator); }
/* Mine has no in-flight driver I/O queue, so the system is always quiet. */
kern_return_t IOKitWaitQuiet(mach_port_t port, mach_timespec_t *waitTime) {
    (void)port;
    if (waitTime) *waitTime = (mach_timespec_t){0, 0};
    return KERN_SUCCESS;
}boolean_t IOIteratorIsValid(io_iterator_t iterator) {
    struct mine_iokit_info info;
    return !mine_iokit_info(iterator,&info) && (info.flags&MINE_IOKIT_ITERATOR);
}
kern_return_t IOObjectRetain(io_object_t object) {
    return mach_port_insert_right(mach_task_self(),object,object,MACH_MSG_TYPE_COPY_SEND);
}
kern_return_t IOObjectRelease(io_object_t object) { return mach_port_deallocate(mach_task_self(),object); }
kern_return_t IORegistryEntryGetParentEntry(io_registry_entry_t entry, const io_name_t plane, io_registry_entry_t *parent) {
    return mine_iokit_parent(entry, plane, parent);
}
/* The Mine registry exposes only the upward links it synthesizes. */
kern_return_t IORegistryEntryGetChildEntry(io_registry_entry_t entry, const io_name_t plane, io_registry_entry_t *child) {
    (void)entry; (void)plane;
    if (!child) return kIOReturnBadArgument;
    *child = IO_OBJECT_NULL;
    return kIOReturnNoDevice;
}
kern_return_t IOServiceAuthorize(io_service_t service, uint32_t options) {
    (void)service; (void)options;
    return kIOReturnSuccess;
}
boolean_t IOObjectConformsTo(io_object_t object,const char *name) { return mine_iokit_conforms(object,name); }
kern_return_t IOObjectGetClass(io_object_t object,io_name_t name) {
    if(!name)return kIOReturnBadArgument;
    struct mine_iokit_info info;int status=mine_iokit_info(object,&info);name[0]=0;
    if(!status)memcpy(name,info.class_name,sizeof(info.class_name));return status;
}
CFTypeRef IORegistryEntryCreateCFProperty(io_registry_entry_t object,CFStringRef property,CFAllocatorRef allocator,uint32_t options) {
    if(!property || options || (allocator && allocator!=kCFAllocatorSystemDefault))return NULL;
    struct mine_iokit_info info;if(mine_iokit_info(object,&info) || (info.flags&MINE_IOKIT_ITERATOR))return NULL;
    @autoreleasepool {
        id value=nil;NSString *key=(id)property;
        if([key isEqual:@"IOClass"])value=[NSString stringWithUTF8String:info.class_name];
        else if([key isEqual:@"IORegistryEntryID"])value=@(registryID(object, &info));
        else if ([key isEqual:@"IOName"])
            value = (info.flags & MINE_IOKIT_DISPLAY_CONTROLLER) ? @"display" : [NSString stringWithUTF8String:info.name];
        else if (info.flags & MINE_IOKIT_PLATFORM) value=platformProperties(object)[key];
        else if (info.flags & MINE_IOKIT_PCI) {
            struct mine_iokit_pci_info pci;
            if (mine_iokit_get_pci(object, &pci)) return NULL;
            if ([key isEqual:@"model"] && pci.model[0]) value = [NSData dataWithBytes:pci.model length:strlen(pci.model) + 1];
            else if ([key isEqual:@"vendor-id"]) value = [NSData dataWithBytes:&pci.vendor length:sizeof(pci.vendor)];
            else if ([key isEqual:@"device-id"]) value = [NSData dataWithBytes:&pci.device length:sizeof(pci.device)];
            else if ([key isEqual:@"class-code"]) value = [NSData dataWithBytes:&pci.class_code length:sizeof(pci.class_code)];
            else if ([key isEqual:@"revision-id"]) value = [NSData dataWithBytes:&pci.revision length:sizeof(pci.revision)];
            else if ([key isEqual:@"VRAM,totalsize"] && pci.dedicated_bytes) value = @(pci.dedicated_bytes);
        } else if(info.bsd_name[0]){
            if([key isEqual:@"BSD Name"])value=[NSString stringWithUTF8String:info.bsd_name];
            else if([key isEqual:@"Size"] && (info.flags&MINE_IOKIT_SIZE))value=@(info.size);
            else if([key isEqual:@"Whole"])value=@(!(info.flags&MINE_IOKIT_PARTITION));
            else if([key isEqual:@"BSD Major"] && (info.flags&MINE_IOKIT_DEVICE))value=@(info.major);
            else if([key isEqual:@"BSD Minor"] && (info.flags&MINE_IOKIT_DEVICE))value=@(info.minor);
        }
        return (CFTypeRef)[value retain];
    }
}
kern_return_t IORegistryEntryCreateCFProperties(io_registry_entry_t object, CFMutableDictionaryRef *properties,
                                                CFAllocatorRef allocator, uint32_t options) {
    if (!properties || options || (allocator && allocator != kCFAllocatorSystemDefault)) return kIOReturnBadArgument;
    *properties = NULL;
    struct mine_iokit_info info;
    if (mine_iokit_info(object, &info) || (info.flags & MINE_IOKIT_ITERATOR)) return kIOReturnNoDevice;
    static NSString *const keys[] = {@"IOClass", @"IORegistryEntryID", @"BSD Name", @"Size", @"Whole", @"BSD Major",
                                     @"BSD Minor", @"IOName", @"model", @"vendor-id", @"device-id", @"class-code",
                                     @"revision-id", @"VRAM,totalsize"};
    NSMutableDictionary *dictionary = [NSMutableDictionary dictionary];
    if (info.flags&MINE_IOKIT_PLATFORM) {
        NSDictionary *platform=platformProperties(object);
        if (platform) [dictionary addEntriesFromDictionary:platform];
    }
    for (unsigned i = 0; i < sizeof(keys) / sizeof(keys[0]); ++i) {
        if ((info.flags&MINE_IOKIT_PLATFORM) && ![keys[i] isEqual:@"IOClass"] &&
            ![keys[i] isEqual:@"IORegistryEntryID"] && ![keys[i] isEqual:@"IOName"]) continue;
        CFTypeRef value = IORegistryEntryCreateCFProperty(object, (CFStringRef)keys[i], allocator, 0);
        if (!value) continue;
        [dictionary setObject:(id)value forKey:keys[i]];
        CFRelease(value);
    }
    *properties = (CFMutableDictionaryRef)[dictionary retain];
    return kIOReturnSuccess;
}
CFTypeRef IORegistryEntrySearchCFProperty(io_registry_entry_t entry,const io_name_t plane,CFStringRef key,CFAllocatorRef allocator,IOOptionBits options) {
    CFTypeRef value=IORegistryEntryCreateCFProperty(entry,key,allocator,0);
    if(value || !(options&kIORegistryIterateParents) || !plane)return value;
    io_registry_entry_t current=entry;
    if(IOObjectRetain(current))return NULL;
    for(;;){
        io_registry_entry_t parent=IO_OBJECT_NULL;
        if(IORegistryEntryGetParentEntry(current,plane,&parent)){
            IOObjectRelease(current);
            return NULL;
        }
        IOObjectRelease(current);
        current=parent;
        value=IORegistryEntryCreateCFProperty(current,key,allocator,0);
        if(value || !(options&kIORegistryIterateRecursively)){
            IOObjectRelease(current);
            return value;
        }
    }
}
static kern_return_t copyEntryName(io_registry_entry_t entry,io_name_t name) {
    if(!name)return kIOReturnBadArgument;
    struct mine_iokit_info info;int status=mine_iokit_info(entry,&info);name[0]=0;
    if (!status) {
        if (info.flags & MINE_IOKIT_DISPLAY_CONTROLLER) strcpy(name, "display");
        else memcpy(name, info.name[0] ? info.name : info.class_name, sizeof(info.name));
    }
    return status;
}
kern_return_t IORegistryEntryGetName(io_registry_entry_t entry,io_name_t name) {
    return copyEntryName(entry,name);
}
kern_return_t IORegistryEntryGetNameInPlane(io_registry_entry_t entry,const io_name_t plane,io_name_t name) {
    if(!plane)return kIOReturnBadArgument;
    if(strcmp(plane,"IOService"))return kIOReturnNoDevice;
    return copyEntryName(entry,name);
}
kern_return_t IORegistryEntryGetRegistryEntryID(io_registry_entry_t entry, uint64_t *entryID) {
    if (!entryID) return kIOReturnBadArgument;
    struct mine_iokit_info info;
    kern_return_t status=mine_iokit_info(entry,&info);
    if (status) return status;
    if (info.flags&MINE_IOKIT_ITERATOR) return kIOReturnBadArgument;
    *entryID=registryID(entry, &info);
    return KERN_SUCCESS;
}
kern_return_t IORegistryCreateIterator(mach_port_t port,const io_name_t plane,IOOptionBits options,io_iterator_t *out) {
    if(out)*out=IO_OBJECT_NULL;
    if(!out || !plane)return kIOReturnBadArgument;
    if(port!=kIOMainPortDefault && !mine_iokit_valid_main(port))return KERN_INVALID_NAME;
    if(strcmp(plane,"IOService"))return kIOReturnUnsupported;
    (void)options;
    return mine_iokit_query(NULL,NULL,out);
}
// Registry paths address the IOService plane, e.g. "IOService:/" for the
// registry root or "IOService:/id" for an entry below it. Path segments are
// matched against the real parent chain of catalog entries, so only entries
// actually published by this registry resolve.
static kern_return_t registryRoot(io_registry_entry_t *out) {
    io_iterator_t iterator=IO_OBJECT_NULL;
    if(mine_iokit_query(NULL,NULL,&iterator))return kIOReturnNoDevice;
    kern_return_t status=kIOReturnNoDevice;
    io_registry_entry_t candidate=IO_OBJECT_NULL;
    for(;;){
        candidate=IOIteratorNext(iterator);
        if(candidate==IO_OBJECT_NULL)break;
        struct mine_iokit_info info;
        if(!mine_iokit_info(candidate,&info) && (info.flags&MINE_IOKIT_REGISTRY_ROOT)){
            *out=candidate;
            status=KERN_SUCCESS;
            break;
        }
        IOObjectRelease(candidate);
    }
    IOObjectRelease(iterator);
    return status;
}
static kern_return_t chainToRoot(io_registry_entry_t entry,NSMutableArray **chain) {
    // Collect the names from the entry up to (but excluding) the root.
    *chain=[NSMutableArray array];
    io_registry_entry_t current=entry;
    kern_return_t status=kIOReturnNoDevice;
    for(;;){
        struct mine_iokit_info info;
        if(mine_iokit_info(current,&info)){IOObjectRelease(current);return status;}
        if(info.flags&MINE_IOKIT_REGISTRY_ROOT){
            IOObjectRelease(current);
            return KERN_SUCCESS;
        }
        io_name_t name={0};
        if(IORegistryEntryGetName(current,name)){IOObjectRelease(current);return status;}
        [*chain addObject:[NSString stringWithUTF8String:name]];
        io_registry_entry_t parent=IO_OBJECT_NULL;
        if(IORegistryEntryGetParentEntry(current,"IOService",&parent)){IOObjectRelease(current);return status;}
        IOObjectRelease(current);
        current=parent;
    }
}
kern_return_t IORegistryEntryFromPath(mach_port_t master,const io_string_t path,io_registry_entry_t *entry) {
    if(entry)*entry=IO_OBJECT_NULL;
    if(!entry || !path)return kIOReturnBadArgument;
    if(master!=kIOMainPortDefault && !mine_iokit_valid_main(master))return KERN_INVALID_NAME;
    const char *plane=strchr(path,':');
    if(!plane || strncmp(path,"IOService",plane-path))return kIOReturnBadArgument;
    const char *remainder=plane+1;
    while(*remainder=='/')++remainder;
    io_registry_entry_t root=IO_OBJECT_NULL;
    kern_return_t status=registryRoot(&root);
    if(status)return status;
    if(!*remainder){
        *entry=root;
        return KERN_SUCCESS;
    }
    // Every path element below the root must name one entry of the parent
    // chain, matching the registry's actual shape rather than fabricating one.
    NSMutableArray *segments=[NSMutableArray array];
    NSString *rest=[NSString stringWithUTF8String:remainder];
    for(NSString *part in [rest componentsSeparatedByString:@"/"])
        if(part.length) [segments addObject:part];
    if(!segments.count){
        IOObjectRelease(root);
        return kIOReturnBadArgument;
    }
    io_iterator_t iterator=IO_OBJECT_NULL;
    if(mine_iokit_query(NULL,NULL,&iterator)){
        IOObjectRelease(root);
        return kIOReturnNoDevice;
    }
    kern_return_t result=kIOReturnNoDevice;
    io_registry_entry_t candidate=IO_OBJECT_NULL;
    for(;;){
        candidate=IOIteratorNext(iterator);
        if(candidate==IO_OBJECT_NULL)break;
        NSMutableArray *chain=nil;
        if(!chainToRoot(candidate,&chain) && [chain isEqualToArray:segments]){
            *entry=candidate;
            result=KERN_SUCCESS;
            break;
        }
        IOObjectRelease(candidate);
    }
    IOObjectRelease(iterator);
    IOObjectRelease(root);
    return result;
}
kern_return_t IOServiceOpen(io_service_t service,task_t task,uint32_t type,io_connect_t *connection) {
    if(!connection)return kIOReturnBadArgument;*connection=IO_OBJECT_NULL;
    if(task!=mach_task_self())return KERN_INVALID_TASK;
    struct mine_iokit_info info;if(mine_iokit_info(service,&info))return kIOReturnNoDevice;
    // The catalog exposes real devices; kernel-family user clients are separate
    // protocols and are not emulated by this query implementation.
    return kIOReturnUnsupported;
}
mach_port_t IORegistryGetRootEntry(mach_port_t port) {
    (void)port;
    return MACH_PORT_NULL;
}
kern_return_t IOServiceClose(io_connect_t connection) { return IOObjectRelease(connection); }
