/* SPDX-License-Identifier: MIT -- live interface list and reachability from the
 * process network namespace. No invented WWAN or VPN state. */
#import <Foundation/Foundation.h>
#include <SystemConfiguration/SystemConfiguration.h>
#include <mine/network_state_abi.h>
#include <arpa/inet.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>

CFStringRef const kSCNetworkInterfaceTypeEthernet = (CFStringRef)@"Ethernet";
CFStringRef const kSCNetworkInterfaceTypeIEEE80211 = (CFStringRef)@"IEEE80211";
CFStringRef const kSCNetworkInterfaceTypeBluetooth = (CFStringRef)@"Bluetooth";
CFStringRef const kSCNetworkInterfaceTypeWWAN = (CFStringRef)@"WWAN";
CFStringRef const kSCNetworkInterfaceTypeFireWire = (CFStringRef)@"FireWire";
CFStringRef const kSCNetworkInterfaceTypePPP = (CFStringRef)@"PPP";
CFStringRef const kSCNetworkInterfaceTypeBond = (CFStringRef)@"Bond";
CFStringRef const kSCNetworkInterfaceTypeVLAN = (CFStringRef)@"VLAN";
CFStringRef const kSCNetworkInterfaceTypeBridge = (CFStringRef)@"Bridge";
CFStringRef const kSCNetworkInterfaceTypeLoopback = (CFStringRef)@"Loopback";

static BOOL systemAllocator(CFAllocatorRef a) {
    return !a || a == kCFAllocatorDefault || a == kCFAllocatorSystemDefault || a == CFAllocatorGetDefault();
}

static CFStringRef interfaceType(NSString *name) {
    if ([name hasPrefix:@"lo"]) return kSCNetworkInterfaceTypeLoopback;
    if ([name hasPrefix:@"wl"] || [name hasPrefix:@"wlan"] || [name hasPrefix:@"wlp"])
        return kSCNetworkInterfaceTypeIEEE80211;
    if ([name hasPrefix:@"br"] || [name hasPrefix:@"docker"] || [name hasPrefix:@"veth"])
        return kSCNetworkInterfaceTypeBridge;
    if ([name hasPrefix:@"bond"]) return kSCNetworkInterfaceTypeBond;
    if ([name hasPrefix:@"vlan"]) return kSCNetworkInterfaceTypeVLAN;
    if ([name hasPrefix:@"tun"] || [name hasPrefix:@"tap"] || [name hasPrefix:@"wg"] || [name hasPrefix:@"ppp"])
        return kSCNetworkInterfaceTypePPP;
    if ([name hasPrefix:@"en"] || [name hasPrefix:@"eth"] || [name hasPrefix:@"em"] || [name hasPrefix:@"eno"] ||
        [name hasPrefix:@"ens"] || [name hasPrefix:@"enp"])
        return kSCNetworkInterfaceTypeEthernet;
    return kSCNetworkInterfaceTypeEthernet;
}

@interface MineSCNetworkInterface : NSObject {
  @public
    NSString *bsdName, *type, *displayName;
}
@end
@implementation MineSCNetworkInterface
- (void)dealloc {
    [bsdName release];
    [type release];
    [displayName release];
    [super dealloc];
}
@end

CFArrayRef SCNetworkInterfaceCopyAll(void) {
    struct ifaddrs *head = NULL;
    if (getifaddrs(&head)) return NULL;
    @try {
        NSMutableArray *result = [NSMutableArray array];
        NSMutableSet *seen = [NSMutableSet set];
        for (struct ifaddrs *p = head; p; p = p->ifa_next) {
            if (!p->ifa_name) continue;
            NSString *name = [NSString stringWithUTF8String:p->ifa_name];
            if (!name || [seen containsObject:name]) continue;
            [seen addObject:name];
            MineSCNetworkInterface *iface = [MineSCNetworkInterface new];
            iface->bsdName = [name copy];
            iface->type = (NSString *)CFRetain(interfaceType(name));
            iface->displayName = [[NSString alloc] initWithFormat:@"%@ (%@)", iface->type, name];
            [result addObject:iface];
            [iface release];
        }
        return (CFArrayRef)[result copy];
    } @finally {
        freeifaddrs(head);
    }
}

CFStringRef SCNetworkInterfaceGetBSDName(SCNetworkInterfaceRef value) {
    return [(id)value isKindOfClass:MineSCNetworkInterface.class] ? (CFStringRef)((MineSCNetworkInterface *)value)->bsdName
                                                                  : NULL;
}
CFStringRef SCNetworkInterfaceGetInterfaceType(SCNetworkInterfaceRef value) {
    return [(id)value isKindOfClass:MineSCNetworkInterface.class] ? (CFStringRef)((MineSCNetworkInterface *)value)->type
                                                                  : NULL;
}
CFStringRef SCNetworkInterfaceGetLocalizedDisplayName(SCNetworkInterfaceRef value) {
    return [(id)value isKindOfClass:MineSCNetworkInterface.class]
               ? (CFStringRef)((MineSCNetworkInterface *)value)->displayName
               : NULL;
}

static socklen_t addressLength(const struct sockaddr *address) {
    if (!address) return 0;
    if (address->sa_len) return address->sa_len;
    if (address->sa_family == AF_INET) return sizeof(struct sockaddr_in);
    if (address->sa_family == AF_INET6) return sizeof(struct sockaddr_in6);
    return sizeof(struct sockaddr);
}

static BOOL copyAddress(struct sockaddr_storage *out, const struct sockaddr *in) {
    socklen_t length = addressLength(in);
    if (!out || !in || length < 2 || length > sizeof(*out)) return NO;
    memset(out, 0, sizeof(*out));
    memcpy(out, in, length);
    out->ss_len = (uint8_t)length;
    return YES;
}

static BOOL isLoopback(const struct sockaddr *address) {
    if (!address) return NO;
    if (address->sa_family == AF_INET) {
        const struct sockaddr_in *in = (const struct sockaddr_in *)address;
        return ntohl(in->sin_addr.s_addr) == INADDR_LOOPBACK;
    }
    if (address->sa_family == AF_INET6) {
        const struct sockaddr_in6 *in6 = (const struct sockaddr_in6 *)address;
        return memcmp(&in6->sin6_addr, &in6addr_loopback, sizeof(in6addr_loopback)) == 0;
    }
    return NO;
}

static BOOL interfaceUp(void) {
    struct ifaddrs *head = NULL;
    if (getifaddrs(&head)) return NO;
    BOOL up = NO;
    for (struct ifaddrs *p = head; p; p = p->ifa_next) {
        if (!p->ifa_name || (p->ifa_flags & IFF_LOOPBACK) || !(p->ifa_flags & IFF_UP) || !(p->ifa_flags & IFF_RUNNING))
            continue;
        if (p->ifa_addr && (p->ifa_addr->sa_family == AF_INET || p->ifa_addr->sa_family == AF_INET6)) {
            up = YES;
            break;
        }
    }
    freeifaddrs(head);
    return up;
}

static BOOL primaryRoute(void) {
    struct mine_primary_ipv4 route;
    return mine_network_primary_ipv4(&route) == 0 && route.interface_name[0];
}

static SCNetworkReachabilityFlags flagsForAddress(const struct sockaddr *address) {
    if (isLoopback(address))
        return kSCNetworkReachabilityFlagsReachable | kSCNetworkReachabilityFlagsIsLocalAddress |
               kSCNetworkReachabilityFlagsIsDirect;
    if (primaryRoute() || interfaceUp())
        return kSCNetworkReachabilityFlagsReachable | kSCNetworkReachabilityFlagsIsDirect;
    return 0;
}

@interface MineSCNetworkReachability : NSObject {
  @public
    struct sockaddr_storage remote, local;
    BOOL hasRemote, hasLocal;
    NSString *name;
    SCNetworkReachabilityCallBack callback;
    SCNetworkReachabilityContext context;
    dispatch_queue_t queue;
    NSRecursiveLock *lock;
    NSMutableArray *schedules;
    CFRunLoopSourceRef source;
    SCNetworkReachabilityFlags last;
    BOOL haveLast;
}
- (SCNetworkReachabilityFlags)currentFlags;
- (void)notify:(SCNetworkReachabilityFlags)flags;
@end

@implementation MineSCNetworkReachability
- (instancetype)init {
    if ((self = [super init])) lock = [NSRecursiveLock new];
    return self;
}
- (void)dealloc {
    if (context.release && context.info) context.release(context.info);
    for (NSDictionary *entry in schedules) [entry[@"timer"] invalidate];
    [name release];
    [lock release];
    [schedules release];
    if (queue) dispatch_release(queue);
    [super dealloc];
}
- (SCNetworkReachabilityFlags)currentFlags {
    if (hasRemote) return flagsForAddress((const struct sockaddr *)&remote);
    if (!name.length) return interfaceUp() || primaryRoute() ? kSCNetworkReachabilityFlagsReachable : 0;
    struct addrinfo hints = {0}, *info = NULL;
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    int status = getaddrinfo(name.UTF8String, NULL, &hints, &info);
    if (status || !info) return 0;
    SCNetworkReachabilityFlags flags = flagsForAddress(info->ai_addr);
    if (isLoopback(info->ai_addr))
        flags |= kSCNetworkReachabilityFlagsIsLocalAddress | kSCNetworkReachabilityFlagsIsDirect;
    freeaddrinfo(info);
    return flags;
}
- (void)notify:(SCNetworkReachabilityFlags)flags {
    SCNetworkReachabilityCallBack fn;
    void *info;
    dispatch_queue_t target;
    CFRunLoopSourceRef signal;
    [lock lock];
    fn = callback;
    info = context.info;
    target = queue;
    signal = source;
    last = flags;
    haveLast = YES;
    [lock unlock];
    if (!fn) return;
    if (target) {
        dispatch_async(target, ^{ fn((SCNetworkReachabilityRef)self, flags, info); });
        return;
    }
    fn((SCNetworkReachabilityRef)self, flags, info);
    if (signal) CFRunLoopSourceSignal(signal);
}
- (void)poll:(NSTimer *)timer {
    (void)timer;
    SCNetworkReachabilityFlags flags = [self currentFlags];
    [lock lock];
    BOOL changed = !haveLast || flags != last;
    [lock unlock];
    if (changed) [self notify:flags];
}
@end

static SCNetworkReachabilityRef makeReachability(void) {
    return (SCNetworkReachabilityRef)[MineSCNetworkReachability new];
}

SCNetworkReachabilityRef SCNetworkReachabilityCreateWithAddress(CFAllocatorRef allocator,
                                                                const struct sockaddr *address) {
    if (!systemAllocator(allocator) || !address) return NULL;
    MineSCNetworkReachability *value = (id)makeReachability();
    if (!copyAddress(&value->remote, address)) {
        [value release];
        return NULL;
    }
    value->hasRemote = YES;
    return (SCNetworkReachabilityRef)value;
}

SCNetworkReachabilityRef SCNetworkReachabilityCreateWithAddressPair(CFAllocatorRef allocator,
                                                                    const struct sockaddr *local,
                                                                    const struct sockaddr *remote) {
    if (!systemAllocator(allocator) || (!local && !remote)) return NULL;
    MineSCNetworkReachability *value = (id)makeReachability();
    if (local) {
        if (!copyAddress(&value->local, local)) {
            [value release];
            return NULL;
        }
        value->hasLocal = YES;
    }
    if (remote) {
        if (!copyAddress(&value->remote, remote)) {
            [value release];
            return NULL;
        }
        value->hasRemote = YES;
    }
    return (SCNetworkReachabilityRef)value;
}

SCNetworkReachabilityRef SCNetworkReachabilityCreateWithName(CFAllocatorRef allocator, const char *nodename) {
    if (!systemAllocator(allocator) || !nodename || !nodename[0]) return NULL;
    MineSCNetworkReachability *value = (id)makeReachability();
    value->name = [[NSString alloc] initWithUTF8String:nodename];
    if (!value->name) {
        [value release];
        return NULL;
    }
    return (SCNetworkReachabilityRef)value;
}

Boolean SCNetworkReachabilityGetFlags(SCNetworkReachabilityRef target, SCNetworkReachabilityFlags *flags) {
    if (![(id)target isKindOfClass:MineSCNetworkReachability.class] || !flags) return 0;
    *flags = [(MineSCNetworkReachability *)target currentFlags];
    return 1;
}

Boolean SCNetworkReachabilitySetCallback(SCNetworkReachabilityRef target, SCNetworkReachabilityCallBack callout,
                                         SCNetworkReachabilityContext *context) {
    if (![(id)target isKindOfClass:MineSCNetworkReachability.class]) return 0;
    MineSCNetworkReachability *value = (id)target;
    [value->lock lock];
    if (value->context.release && value->context.info) value->context.release(value->context.info);
    value->callback = callout;
    memset(&value->context, 0, sizeof(value->context));
    if (context) {
        value->context = *context;
        if (context->retain && context->info) value->context.info = (void *)context->retain(context->info);
    }
    [value->lock unlock];
    return 1;
}

Boolean SCNetworkReachabilityScheduleWithRunLoop(SCNetworkReachabilityRef target, CFRunLoopRef runLoop,
                                                 CFStringRef mode) {
    if (![(id)target isKindOfClass:MineSCNetworkReachability.class] || !runLoop ||
        ![(id)mode isKindOfClass:NSString.class])
        return 0;
    MineSCNetworkReachability *value = (id)target;
    [value->lock lock];
    @try {
        if (!value->schedules) value->schedules = [NSMutableArray new];
        for (NSDictionary *entry in value->schedules)
            if (entry[@"loop"] == (id)runLoop && [entry[@"mode"] isEqual:(id)mode]) return 1;
        NSTimer *timer = [NSTimer timerWithTimeInterval:1.0 target:value selector:@selector(poll:) userInfo:nil
                                                repeats:YES];
        [value->schedules addObject:@{@"loop" : (id)runLoop, @"mode" : (id)mode, @"timer" : timer}];
        [(NSRunLoop *)runLoop addTimer:timer forMode:(NSString *)mode];
        [timer fire];
        return 1;
    } @finally {
        [value->lock unlock];
    }
}

Boolean SCNetworkReachabilityUnscheduleFromRunLoop(SCNetworkReachabilityRef target, CFRunLoopRef runLoop,
                                                   CFStringRef mode) {
    if (![(id)target isKindOfClass:MineSCNetworkReachability.class] || !runLoop ||
        ![(id)mode isKindOfClass:NSString.class])
        return 0;
    MineSCNetworkReachability *value = (id)target;
    [value->lock lock];
    @try {
        for (NSUInteger i = value->schedules.count; i > 0; --i) {
            NSDictionary *entry = [value->schedules objectAtIndex:i - 1];
            if (entry[@"loop"] == (id)runLoop && [entry[@"mode"] isEqual:(id)mode]) {
                [entry[@"timer"] invalidate];
                [value->schedules removeObjectAtIndex:i - 1];
                return 1;
            }
        }
        return 0;
    } @finally {
        [value->lock unlock];
    }
}

Boolean SCNetworkReachabilitySetDispatchQueue(SCNetworkReachabilityRef target, dispatch_queue_t queue) {
    if (![(id)target isKindOfClass:MineSCNetworkReachability.class]) return 0;
    MineSCNetworkReachability *value = (id)target;
    [value->lock lock];
    if (value->queue) dispatch_release(value->queue);
    value->queue = queue;
    if (queue) dispatch_retain(queue);
    [value->lock unlock];
    if (queue) [value poll:nil];
    return 1;
}
