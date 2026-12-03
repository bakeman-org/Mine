/* SPDX-License-Identifier: MIT */
/* CFMessagePort is the Mach-bootstrap IPC Chromium uses for its single
 * instance / crash-handler handshake. Mine runs every "process" in one guest
 * address space, so a registry of local ports keyed by name is enough: a
 * remote lookup resolves to the matching local port and SendRequest invokes
 * its callback directly. */
#import <CoreFoundation/CFMessagePort.h>
#import <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include <pthread.h>

@interface MineCFMessagePort : NSObject {
  @public
    NSString *name;
    CFMessagePortCallBack callback;
    CFMessagePortContext context;
    CFMessagePortInvalidationCallBack invalidation;
    BOOL valid;
    BOOL remote;
}
@end
@implementation MineCFMessagePort
@end

static pthread_mutex_t portLock = PTHREAD_MUTEX_INITIALIZER;
static NSMutableDictionary<NSString *, MineCFMessagePort *> *localPorts(void) {
    static NSMutableDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ table = [[NSMutableDictionary alloc] init]; });
    return table;
}

static MineCFMessagePort *checked(CFMessagePortRef ref) {
    return (MineCFMessagePort *)ref;
}

CFTypeID CFMessagePortGetTypeID(void) { return (CFTypeID)MineCFMessagePort.class; }

CFMessagePortRef CFMessagePortCreateLocal(CFAllocatorRef allocator, CFStringRef name,
                                          CFMessagePortCallBack callout,
                                          CFMessagePortContext *context, Boolean *shouldFreeInfo) {
    (void)allocator;
    if (shouldFreeInfo) *shouldFreeInfo = false;
    if (!name) return NULL;
    MineCFMessagePort *port = [[MineCFMessagePort alloc] init];
    port->name = [(NSString *)name copy];
    port->callback = callout;
    if (context) port->context = *context;
    port->valid = YES;
    pthread_mutex_lock(&portLock);
    localPorts()[port->name] = port;
    pthread_mutex_unlock(&portLock);
    [port release];
    return (CFMessagePortRef)port;
}

CFMessagePortRef CFMessagePortCreateRemote(CFAllocatorRef allocator, CFStringRef name) {
    (void)allocator;
    if (!name) return NULL;
    NSString *key = (NSString *)name;
    pthread_mutex_lock(&portLock);
    MineCFMessagePort *local = localPorts()[key];
    MineCFMessagePort *port = nil;
    if (local && local->valid) {
        port = [[MineCFMessagePort alloc] init];
        port->name = [key copy];
        port->callback = local->callback;
        port->context = local->context;
        port->valid = YES;
        port->remote = YES;
        [port autorelease];
    }
    pthread_mutex_unlock(&portLock);
    return (CFMessagePortRef)port;
}

Boolean CFMessagePortIsRemote(CFMessagePortRef ref) {
    return ref ? checked(ref)->remote : false;
}

CFStringRef CFMessagePortGetName(CFMessagePortRef ref) {
    return ref ? (CFStringRef)checked(ref)->name : NULL;
}

void CFMessagePortGetContext(CFMessagePortRef ref, CFMessagePortContext *context) {
    if (!context) return;
    if (ref) *context = checked(ref)->context;
    else *context = (CFMessagePortContext){0};
}

Boolean CFMessagePortIsValid(CFMessagePortRef ref) {
    return ref ? checked(ref)->valid : false;
}

void CFMessagePortInvalidate(CFMessagePortRef ref) {
    if (!ref) return;
    MineCFMessagePort *port = checked(ref);
    if (!port->valid) return;
    port->valid = NO;
    if (!port->remote) {
        pthread_mutex_lock(&portLock);
        [localPorts() removeObjectForKey:port->name];
        pthread_mutex_unlock(&portLock);
    }
    if (port->invalidation) port->invalidation(ref, port->context.info);
}

void CFMessagePortSetInvalidationCallBack(CFMessagePortRef ref,
                                          CFMessagePortInvalidationCallBack callout) {
    if (ref) checked(ref)->invalidation = callout;
}

SInt32 CFMessagePortSendRequest(CFMessagePortRef remote, SInt32 msgid, CFDataRef data,
                                CFTimeInterval sendTimeout, CFTimeInterval rcvTimeout,
                                CFStringRef replyMode, CFDataRef *returnData) {
    (void)sendTimeout; (void)rcvTimeout; (void)replyMode;
    if (returnData) *returnData = NULL;
    if (!remote || !checked(remote)->valid) return kCFMessagePortIsInvalid;
    MineCFMessagePort *port = checked(remote);
    if (!port->callback) return kCFMessagePortTransportError;
    CFDataRef reply = port->callback(remote, msgid, data, port->context.info);
    if (returnData) *returnData = reply;
    return reply ? kCFMessagePortSuccess : kCFMessagePortTransportError;
}

CFRunLoopSourceRef CFMessagePortCreateRunLoopSource(CFAllocatorRef allocator,
                                                     CFMessagePortRef local, CFIndex order) {
    (void)allocator; (void)local; (void)order;
    return NULL;
}

void CFMessagePortSetDispatchQueue(CFMessagePortRef port, void *queue) {
    (void)port; (void)queue;
}
