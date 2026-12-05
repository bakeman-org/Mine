/* SPDX-License-Identifier: MIT -- HID manager and notification plumbing.
 * The host exposes no HID devices, so managers enumerate nothing and the
 * device-level accessors operate only on values created in-process. Electron
 * resolves these at load; without an attached HID device the callbacks simply
 * never fire. */
#import <Foundation/Foundation.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOReturn.h>
#include <mine/iokit_abi.h>
#include <dispatch/dispatch.h>
#include <pthread.h>

typedef NS_ENUM(int32_t, IOHIDAccessType) {
    kIOHIDAccessTypeDenied = 0,
    kIOHIDAccessTypeAllowed = 1
};

enum {
    kIOHIDElementTypeInputMisc = 1,
    kIOHIDElementTypeInputButton = 2,
    kIOHIDElementTypeInputAxis = 3,
    kIOHIDElementTypeOutput = 129,
    kIOHIDElementTypeFeature = 130,
    kIOHIDElementTypeCollection = 132
};

typedef void (^IOHIDValueBlock)(void *context, void *sender, void *value);
typedef void (^IOHIDDeviceBlock)(void *context, void *sender, void *device);
typedef void (^IOHIDReportBlock)(void *context, void *sender, int report_type,
                                 uint32_t report_id, uint8_t *report, size_t length);

typedef void (*IOHIDValueCallback)(void *context, void *sender, void *value);
typedef void (*IOHIDDeviceCallback)(void *context, void *sender, void *device);
typedef void (*IOHIDReportCallback)(void *context, void *sender, int report_type,
                                    uint32_t report_id, uint8_t *report, size_t length);
typedef void (*IOServiceMatchingCallback)(void *context, io_iterator_t iterator);

typedef struct OpaqueIOHIDManager IOHIDManagerStruct;
typedef struct OpaqueIOHIDDevice IOHIDDeviceStruct;
typedef struct OpaqueIOHIDElement IOHIDElementStruct;
typedef struct OpaqueIOHIDValue IOHIDValueStruct;
typedef IOHIDManagerStruct *IOHIDManagerRef;
typedef IOHIDDeviceStruct *IOHIDDeviceRef;
typedef IOHIDElementStruct *IOHIDElementRef;
typedef IOHIDValueStruct *IOHIDValueRef;

static BOOL mine_iokit_service_exists(io_service_t service) {
    return service != IO_OBJECT_NULL;
}
#define mine_iokit_valid_service(service) mine_iokit_service_exists(service)

@interface MineIOHIDElement : NSObject
@property(nonatomic, readonly) MineIOHIDElement *parent;
@property(nonatomic) int32_t type, usagePage, usage, reportID, reportSize;
@property(nonatomic) int32_t logicalMin, logicalMax;
@property(nonatomic) void *device;
@end
@implementation MineIOHIDElement
@end

@interface MineIOHIDValue : NSObject {
@public
    int64_t _integer;
}
@property(nonatomic, readonly) MineIOHIDElement *element;
@property(nonatomic) NSData *bytes;
@property(nonatomic) int64_t integer;
- (instancetype)initWithElement:(MineIOHIDElement *)element integer:(int64_t)integer;
@end
@implementation MineIOHIDValue
- (instancetype)initWithElement:(MineIOHIDElement *)element integer:(int64_t)integer {
    self = [super init];
    _element = element;
    _integer = integer;
    return self;
}
@end

@interface MineIOHIDDevice : NSObject
@property(nonatomic) CFMutableDictionaryRef properties;
- (instancetype)initDevice;
@end
@implementation MineIOHIDDevice
- (instancetype)initDevice {
    self = [super init];
    _properties = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks,
                                            &kCFTypeDictionaryValueCallBacks);
    return self;
}
@end

@interface MineIOHIDManager : NSObject
@property(nonatomic) NSArray *matchingMultiple;
@property(nonatomic) IOHIDValueBlock inputValue;
@property(nonatomic) IOHIDDeviceBlock deviceMatching;
@property(nonatomic) IOHIDDeviceBlock deviceRemoval;
@property(nonatomic) void *callbackContext;
@property(nonatomic) dispatch_queue_t dispatchQueue;
@property(nonatomic) CFRunLoopRef runLoop;
@property(nonatomic) CFStringRef runLoopMode;
@end
@implementation MineIOHIDManager
@end

int32_t IOHIDCheckAccess(int32_t type) {
    (void)type;
    return kIOHIDAccessTypeAllowed;
}

IOHIDManagerRef IOHIDManagerCreate(CFAllocatorRef allocator, IOOptionBits options) {
    (void)allocator;
    (void)options;
    return (IOHIDManagerRef)[MineIOHIDManager new];
}

/* IOHIDEventSystem clients enumerate the same host-side HID services the
 * manager does, which is none. The sensor sources in macmon still construct a
 * client and ask for its services, so return an empty immutable array and null
 * events/properties rather than failing the lookup at load time. */
@interface MineIOHIDEventSystemClient : NSObject
@property(nonatomic, copy) NSArray *services;
@end
@implementation MineIOHIDEventSystemClient
@end

void *IOHIDEventSystemClientCreate(CFAllocatorRef allocator) {
    (void)allocator;
    MineIOHIDEventSystemClient *client = [MineIOHIDEventSystemClient new];
    client.services = @[];
    return client;
}

void IOHIDEventSystemClientSetMatching(void *client, CFDictionaryRef matching) {
    (void)client;
    (void)matching;
}

CFArrayRef IOHIDEventSystemClientCopyServices(void *client) {
    if (![(id)client isKindOfClass:MineIOHIDEventSystemClient.class]) return NULL;
    return (CFArrayRef)[((MineIOHIDEventSystemClient *)client).services copy];
}

void *IOHIDServiceClientCopyEvent(void *service, int64_t type, int32_t options,
                                  uint64_t timestamp) {
    (void)service;
    (void)type;
    (void)options;
    (void)timestamp;
    return NULL;
}

CFTypeRef IOHIDServiceClientCopyProperty(void *service, CFStringRef key) {
    (void)service;
    (void)key;
    return NULL;
}

double IOHIDEventGetFloatValue(void *event, int32_t field) {
    (void)event;
    (void)field;
    return 0.0;
}

CFTypeID IOHIDManagerGetTypeID(void) {
    return (CFTypeID)[MineIOHIDManager class];
}

IOReturn IOHIDManagerClose(IOHIDManagerRef manager, IOOptionBits options) {
    (void)manager;
    (void)options;
    return kIOReturnSuccess;
}

IOReturn IOHIDManagerOpen(IOHIDManagerRef manager, IOOptionBits options) {
    (void)manager;
    (void)options;
    return kIOReturnSuccess;
}

void IOHIDManagerSetDeviceMatching(IOHIDManagerRef manager, CFDictionaryRef matching) {
    if (![manager isKindOfClass:MineIOHIDManager.class] || !matching) return;
    MineIOHIDManager *self = (MineIOHIDManager *)manager;
    if (matching)
        self.matchingMultiple = [NSArray arrayWithObject:(id)matching];
}

void IOHIDManagerSetDeviceMatchingMultiple(IOHIDManagerRef manager, CFArrayRef multiple) {
    if (![manager isKindOfClass:MineIOHIDManager.class] || !multiple) return;
    MineIOHIDManager *self = (MineIOHIDManager *)manager;
    if (multiple)
        self.matchingMultiple = [NSArray arrayWithArray:(NSArray *)multiple];
}

void IOHIDManagerRegisterDeviceMatchingCallback(IOHIDManagerRef manager,
                                                IOHIDDeviceCallback callback, void *context) {
    if (![manager isKindOfClass:MineIOHIDManager.class]) return;
    MineIOHIDManager *self = (MineIOHIDManager *)manager;
    self.callbackContext = context;
    if (callback)
        self.deviceMatching = ^(void *ctx, void *sender, void *device) {
            callback(ctx, sender, device);
        };
}

void IOHIDManagerRegisterDeviceRemovalCallback(IOHIDManagerRef manager,
                                               IOHIDDeviceCallback callback, void *context) {
    if (![manager isKindOfClass:MineIOHIDManager.class]) return;
    MineIOHIDManager *self = (MineIOHIDManager *)manager;
    self.callbackContext = context;
    if (callback)
        self.deviceRemoval = ^(void *ctx, void *sender, void *device) {
            callback(ctx, sender, device);
        };
}

void IOHIDManagerRegisterInputValueCallback(IOHIDManagerRef manager,
                                            IOHIDValueCallback callback, void *context) {
    if (![manager isKindOfClass:MineIOHIDManager.class]) return;
    MineIOHIDManager *self = (MineIOHIDManager *)manager;
    self.callbackContext = context;
    if (callback)
        self.inputValue = ^(void *ctx, void *sender, void *value) {
            callback(ctx, sender, value);
        };
}

void IOHIDManagerScheduleWithRunLoop(IOHIDManagerRef manager, CFRunLoopRef runLoop,
                                     CFStringRef mode) {
    if (![manager isKindOfClass:MineIOHIDManager.class]) return;
    MineIOHIDManager *self = (MineIOHIDManager *)manager;
    self.runLoop = (CFRunLoopRef)CFRetain(runLoop);
    self.runLoopMode = (CFStringRef)[(NSString *)mode copy];
}

void IOHIDManagerUnscheduleFromRunLoop(IOHIDManagerRef manager, CFRunLoopRef runLoop,
                                       CFStringRef mode) {
    if (![manager isKindOfClass:MineIOHIDManager.class]) return;
    MineIOHIDManager *self = (MineIOHIDManager *)manager;
    (void)runLoop;
    (void)mode;
    if (self.runLoop) { CFRelease(self.runLoop); self.runLoop = NULL; }
    if (self.runLoopMode) { CFRelease(self.runLoopMode); self.runLoopMode = NULL; }
}

IOHIDDeviceRef IOHIDDeviceCreate(CFAllocatorRef allocator, io_service_t service) {
    (void)allocator;
    if (!service || !mine_iokit_valid_service(service))
        return NULL;
    return (IOHIDDeviceRef)[MineIOHIDDevice new];
}
IOReturn IOHIDDeviceOpen(IOHIDDeviceRef device, IOOptionBits options) {
    (void)device;
    (void)options;
    return kIOReturnSuccess;
}

IOReturn IOHIDDeviceClose(IOHIDDeviceRef device, IOOptionBits options) {
    (void)device;
    (void)options;
    return kIOReturnSuccess;
}

IOReturn IOHIDDeviceScheduleWithRunLoop(IOHIDDeviceRef device, CFRunLoopRef runLoop,
                                        CFStringRef mode) {
    (void)device;
    (void)runLoop;
    (void)mode;
    return kIOReturnSuccess;
}

IOReturn IOHIDDeviceUnscheduleFromRunLoop(IOHIDDeviceRef device, CFRunLoopRef runLoop,
                                          CFStringRef mode) {
    (void)device;
    (void)runLoop;
    (void)mode;
    return kIOReturnSuccess;
}

CFTypeRef IOHIDDeviceGetProperty(IOHIDDeviceRef device, CFStringRef key) {
    if (![device isKindOfClass:MineIOHIDDevice.class] || !key) return NULL;
    MineIOHIDDevice *self = (MineIOHIDDevice *)device;
    return CFDictionaryGetValue(self.properties, key);
}

CFArrayRef IOHIDDeviceCopyMatchingElements(IOHIDDeviceRef device, CFDictionaryRef matching,
                                           IOReturn *error) {
    (void)device;
    (void)matching;
    if (error) *error = kIOReturnSuccess;
    return (CFArrayRef)@[];
}

IOReturn IOHIDDeviceGetReport(IOHIDDeviceRef device, int reportType, uint32_t reportID,
                              uint8_t *report, size_t *length) {
    (void)device;
    (void)reportType;
    (void)reportID;
    if (!report || !length || !*length) return kIOReturnBadArgument;
    *length = 0;
    return kIOReturnUnsupported;
}

IOReturn IOHIDDeviceSetReport(IOHIDDeviceRef device, int reportType, uint32_t reportID,
                              const uint8_t *report, size_t length) {
    (void)device;
    (void)reportType;
    (void)reportID;
    (void)report;
    (void)length;
    return kIOReturnUnsupported;
}

io_service_t IOHIDDeviceGetService(IOHIDDeviceRef device) {
    (void)device;
    return IO_OBJECT_NULL;
}

void IOHIDDeviceRegisterInputReportCallback(IOHIDDeviceRef device, uint8_t *report,
                                            size_t length, IOHIDReportCallback callback,
                                            void *context) {
    (void)device;
    (void)report;
    (void)length;
    (void)callback;
    (void)context;
}

int32_t IOHIDElementGetType(IOHIDElementRef element) {
    return element ? ((MineIOHIDElement *)element).type : 0;
}
int32_t IOHIDElementGetUsagePage(IOHIDElementRef element) {
    return element ? ((MineIOHIDElement *)element).usagePage : 0;
}
int32_t IOHIDElementGetUsage(IOHIDElementRef element) {
    return element ? ((MineIOHIDElement *)element).usage : 0;
}
int32_t IOHIDElementGetReportID(IOHIDElementRef element) {
    return element ? ((MineIOHIDElement *)element).reportID : 0;
}
int32_t IOHIDElementGetReportSize(IOHIDElementRef element) {
    return element ? ((MineIOHIDElement *)element).reportSize : 0;
}
int32_t IOHIDElementGetLogicalMin(IOHIDElementRef element) {
    return element ? ((MineIOHIDElement *)element).logicalMin : 0;
}
int32_t IOHIDElementGetLogicalMax(IOHIDElementRef element) {
    return element ? ((MineIOHIDElement *)element).logicalMax : 0;
}
IOHIDDeviceRef IOHIDElementGetDevice(IOHIDElementRef element) {
    return element ? ((MineIOHIDElement *)element).device : NULL;
}
IOHIDElementRef IOHIDElementGetParent(IOHIDElementRef element) {
    return element ? (IOHIDElementRef)((MineIOHIDElement *)element).parent : NULL;
}
CFIndex IOHIDValueGetLength(IOHIDValueRef value) {
    if (![value isKindOfClass:MineIOHIDValue.class]) return 0;
    return ((MineIOHIDValue *)value).bytes ? ((MineIOHIDValue *)value).bytes.length : 8;
}
const void *IOHIDValueGetBytePtr(IOHIDValueRef value) {
    if (![value isKindOfClass:MineIOHIDValue.class]) return NULL;
    NSData *bytes = ((MineIOHIDValue *)value).bytes;
    return bytes ? bytes.bytes : &((MineIOHIDValue *)value)->_integer;
}
int64_t IOHIDValueGetIntegerValue(IOHIDValueRef value) {
    return [value isKindOfClass:MineIOHIDValue.class] ? ((MineIOHIDValue *)value).integer : 0;
}
IOHIDElementRef IOHIDValueGetElement(IOHIDValueRef value) {
    return [value isKindOfClass:MineIOHIDValue.class]
               ? (IOHIDElementRef)((MineIOHIDValue *)value).element
               : NULL;
}

IONotificationPortRef IONotificationPortCreate(mach_port_t port) {
    (void)port;
    return (IONotificationPortRef)[MineIOHIDManager new];
}

void IONotificationPortSetDispatchQueue(IONotificationPortRef port, dispatch_queue_t queue) {
    if (![port isKindOfClass:MineIOHIDManager.class]) return;
    ((MineIOHIDManager *)port).dispatchQueue = queue;
}

IOReturn IOServiceAddInterestNotification(IONotificationPortRef port, io_service_t service,
                                          const char *interest, IOServiceInterestCallback callback,
                                          void *context, io_object_t *notification) {
    (void)port;
    (void)service;
    (void)interest;
    (void)callback;
    (void)context;
    if (notification) *notification = IO_OBJECT_NULL;
    return kIOReturnSuccess;
}

IOReturn IOServiceAddMatchingNotification(IONotificationPortRef port, io_service_t service,
                                          CFDictionaryRef matching, IOServiceMatchingCallback callback,
                                          void *context, io_iterator_t *notification) {
    (void)port;
    (void)service;
    (void)callback;
    (void)context;
    if (notification) *notification = IO_OBJECT_NULL;
    uint32_t iterator = 0;
    return mine_iokit_query("MineNotRegistered", NULL, &iterator) ? kIOReturnNoDevice : kIOReturnSuccess;
}

kern_return_t IORegistryEntryCreateIterator(mach_port_t port, const io_name_t plane,
                                            uint32_t options, io_iterator_t *iterator) {
    (void)port;
    (void)plane;
    (void)options;
    if (!iterator) return KERN_INVALID_ARGUMENT;
    *iterator = IO_OBJECT_NULL;
    return mine_iokit_query(NULL, NULL, iterator) ? KERN_FAILURE : KERN_SUCCESS;
}

kern_return_t IOCreatePlugInInterfaceForService(io_service_t service, CFUUIDRef pluginType,
                                                CFUUIDRef interfaceType,
                                                void **pluginInterface, int32_t *score) {
    (void)service;
    (void)pluginType;
    (void)interfaceType;
    if (pluginInterface) *pluginInterface = NULL;
    if (score) *score = 0;
    return kIOReturnUnsupported;
}
