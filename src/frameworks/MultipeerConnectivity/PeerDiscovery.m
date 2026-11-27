/* SPDX-License-Identifier: MIT */
#import "PeerDiscoveryInternal.h"
#include <dispatch/dispatch.h>
#include <mine/netservice_abi.h>
#include <pthread.h>
#include <string.h>

static NSString *const instancePrefix = @"MineMC1-";
static const char displayPrefix[] = "mine-mc-display-v1-";

static void invalidParameters(void) __attribute__((noreturn));
static void invalidParameters(void) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException
                                   reason:@"Invalid nearby peer, service type or discovery info."
                                 userInfo:nil];
}

static BOOL validServiceType(NSString *type) {
    if (![type isKindOfClass:[NSString class]] || !type.length || type.length > 15)
        return NO;
    BOOL letter = NO, hyphen = YES;
    for (NSUInteger i = 0; i < type.length; ++i) {
        unichar c = [type characterAtIndex:i];
        if (c >= 'a' && c <= 'z')
            letter = YES;
        else if (!((c >= '0' && c <= '9') || (c == '-' && !hyphen)))
            return NO;
        hyphen = c == '-';
    }
    return letter && !hyphen;
}

static NSString *dnsType(NSString *serviceType) {
    return [NSString stringWithFormat:@"_%@._udp.", serviceType];
}

static NSString *instanceName(MCPeerID *peer) {
    return [instancePrefix stringByAppendingString:peer.mineIdentifier.UUIDString];
}

static NSUUID *instanceIdentifier(NSString *name) {
    if (![name.lowercaseString hasPrefix:instancePrefix.lowercaseString])
        return nil;
    return [[[NSUUID alloc] initWithUUIDString:[name substringFromIndex:instancePrefix.length]] autorelease];
}

static BOOL validKey(NSData *encoded) {
    if (!encoded.length)
        return NO;
    const uint8_t *bytes = encoded.bytes;
    for (NSUInteger i = 0; i < encoded.length; ++i) {
        if (bytes[i] < 0x20 || bytes[i] > 0x7e || bytes[i] == '=')
            return NO;
    }
    return YES;
}

static NSData *publicationTXT(MCPeerID *peer, NSDictionary *info, NSDictionary **snapshot) {
    if (info && ![info isKindOfClass:[NSDictionary class]])
        return nil;
    NSMutableDictionary *strings = [NSMutableDictionary dictionaryWithCapacity:info.count];
    NSMutableDictionary *pairs = [NSMutableDictionary dictionaryWithCapacity:info.count];
    NSMutableSet *keys = [NSMutableSet set];
    for (NSString *key in info) {
        NSString *value = info[key];
        if (![key isKindOfClass:[NSString class]] || ![value isKindOfClass:[NSString class]])
            return nil;
        NSData *encodedKey = [key dataUsingEncoding:NSUTF8StringEncoding];
        NSData *encodedValue = [value dataUsingEncoding:NSUTF8StringEncoding];
        NSString *folded = key.lowercaseString;
        if (!validKey(encodedKey) || !encodedValue || encodedKey.length + encodedValue.length > 254 ||
            [keys containsObject:folded])
            return nil;
        [keys addObject:folded];
        pairs[key] = encodedValue;
        strings[key] = [[value copy] autorelease];
    }
    NSString *display = [[peer.displayName dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    NSRange padding = [display rangeOfString:@"="];
    if (padding.location != NSNotFound)
        display = [display substringToIndex:padding.location];
    NSData *encodedDisplay = [display dataUsingEncoding:NSASCIIStringEncoding];
    uint8_t length = (uint8_t)(sizeof(displayPrefix) - 1 + encodedDisplay.length);
    NSData *applicationTXT = [NSNetService dataFromTXTRecordDictionary:pairs];
    if (!applicationTXT || applicationTXT.length > UINT16_MAX - (NSUInteger)length - 1)
        return nil;
    NSMutableData *result = [NSMutableData dataWithCapacity:1 + length + applicationTXT.length];
    /* The versioned valueless field is disjoint from the app's key=value fields. */
    [result appendBytes:&length length:1];
    [result appendBytes:displayPrefix length:sizeof(displayPrefix) - 1];
    [result appendData:encodedDisplay];
    [result appendData:applicationTXT];
    if (snapshot)
        *snapshot = info ? [[strings copy] autorelease] : nil;
    return result;
}

static NSString *displayName(NSData *txt, NSDictionary **discoveryInfo) {
    NSMutableData *pairs = [NSMutableData data];
    NSString *display = nil;
    const uint8_t *bytes = txt.bytes;
    const NSUInteger prefixLength = sizeof(displayPrefix) - 1;
    for (NSUInteger i = 0; i < txt.length;) {
        NSUInteger n = bytes[i++];
        if (n > txt.length - i)
            return nil;
        if (n > prefixLength && !memcmp(bytes + i, displayPrefix, prefixLength) && !memchr(bytes + i, '=', n)) {
            if (display || n - prefixLength > 84)
                return nil;
            NSMutableData *encoded = [NSMutableData dataWithBytes:bytes + i + prefixLength length:n - prefixLength];
            while (encoded.length % 4)
                [encoded appendBytes:"=" length:1];
            NSData *name = [[[NSData alloc] initWithBase64EncodedData:encoded options:0] autorelease];
            if (!name.length || name.length > 63)
                return nil;
            display = [[[NSString alloc] initWithData:name encoding:NSUTF8StringEncoding] autorelease];
            if (!display)
                return nil;
        } else {
            [pairs appendBytes:bytes + i - 1 length:n + 1];
        }
        i += n;
    }
    if (!display)
        return nil;
    NSDictionary *records = [NSNetService dictionaryFromTXTRecordData:pairs];
    if (!records)
        return nil;
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithCapacity:records.count];
    for (NSString *key in records) {
        NSString *value = [[[NSString alloc] initWithData:records[key] encoding:NSUTF8StringEncoding] autorelease];
        if (!value)
            return nil;
        info[key] = value;
    }
    *discoveryInfo = info.count ? [[info copy] autorelease] : nil;
    return display;
}

static NSError *discoveryError(NSString *reason) {
    return [NSError errorWithDomain:MCErrorDomain code:MCErrorUnavailable
                           userInfo:@{NSLocalizedDescriptionKey:reason}];
}

@class MinePeerPublication;
@interface MCNearbyServiceAdvertiser (MinePublication)
- (void)minePublication:(MinePeerPublication *)publication failed:(NSError *)error;
@end

__attribute__((visibility("hidden")))
@interface MinePeerPublication : NSObject
- (instancetype)initWithAdvertiser:(MCNearbyServiceAdvertiser *)owner type:(NSString *)type
                             name:(NSString *)name txt:(NSData *)txt;
- (BOOL)start;
- (void)cancel;
@end

@implementation MinePeerPublication {
    __weak MCNearbyServiceAdvertiser *_owner;
    NSString *_type, *_name;
    NSData *_txt;
    uintptr_t _handle;
    pthread_t _thread;
    BOOL _cancelled, _joinable;
}
- (instancetype)initWithAdvertiser:(MCNearbyServiceAdvertiser *)owner type:(NSString *)type
                             name:(NSString *)name txt:(NSData *)txt {
    if ((self = [super init])) {
        _owner = owner;
        _type = [type copy];
        _name = [name copy];
        _txt = [txt copy];
    }
    return self;
}
- (void)work {
    @autoreleasepool {
        uintptr_t handle = mine_dnssd_publish(_type.UTF8String, "local", _name.UTF8String,
                                               0, _txt.bytes, (uint32_t)_txt.length);
        BOOL cancelled;
        @synchronized(self) {
            _handle = handle;
            cancelled = _cancelled;
        }
        int32_t error = handle ? 0 : MINE_DNSSD_INVALID;
        while (handle && !cancelled) {
            mine_dnssd_event event = {0};
            int result = mine_dnssd_next(handle, 1000, &event);
            if (result == 1 && event.kind == MINE_DNSSD_ERROR) {
                error = event.error ?: MINE_DNSSD_INVALID;
                break;
            }
            if (result < 0 || result == 2) {
                error = MINE_DNSSD_INVALID;
                break;
            }
            @synchronized(self) { cancelled = _cancelled; }
        }
        @synchronized(self) { _handle = 0; cancelled = _cancelled; }
        if (handle)
            mine_dnssd_close(handle);
        if (error && !cancelled) {
            NSError *failure = discoveryError(error == MINE_DNSSD_COLLISION ?
                @"This peer is already advertised." : @"Bonjour peer publication is unavailable.");
            dispatch_async(dispatch_get_main_queue(), ^{
                MCNearbyServiceAdvertiser *owner = [_owner retain];
                [owner minePublication:self failed:failure];
                [owner release];
            });
        }
    }
}
static void *publicationWorker(void *argument) {
    MinePeerPublication *publication = argument;
    [publication work];
    [publication release];
    return NULL;
}
- (BOOL)start {
    [self retain];
    if (pthread_create(&_thread, NULL, publicationWorker, self)) {
        [self release];
        return NO;
    }
    _joinable = YES;
    return YES;
}
- (void)cancel {
    @synchronized(self) {
        _cancelled = YES;
        if (_handle)
            mine_dnssd_cancel(_handle);
    }
    if (_joinable) {
        pthread_join(_thread, NULL);
        _joinable = NO;
    }
}
- (void)dealloc {
    [_type release];
    [_name release];
    [_txt release];
    [super dealloc];
}
@end

@implementation MCNearbyServiceAdvertiser {
    __weak id<MCNearbyServiceAdvertiserDelegate> _delegate;
    NSData *_txt;
    MinePeerPublication *_publication;
}
@synthesize delegate = _delegate;
- (instancetype)init {
    return [self initWithPeer:nil discoveryInfo:nil serviceType:nil];
}
- (instancetype)initWithPeer:(MCPeerID *)peer discoveryInfo:(NSDictionary *)info serviceType:(NSString *)serviceType {
    NSDictionary *snapshot = nil;
    NSData *txt = [peer isKindOfClass:[MCPeerID class]] && validServiceType(serviceType) ?
        publicationTXT(peer, info, &snapshot) : nil;
    if (!txt) {
        [self release];
        invalidParameters();
    }
    if ((self = [super init])) {
        _myPeerID = [peer retain];
        _serviceType = [serviceType copy];
        _discoveryInfo = [snapshot retain];
        _txt = [txt copy];
    }
    return self;
}
- (void)startAdvertisingPeer {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self startAdvertisingPeer]; });
        return;
    }
    if (_publication)
        return;
    _publication = [[MinePeerPublication alloc] initWithAdvertiser:self type:dnsType(_serviceType)
        name:instanceName(_myPeerID) txt:_txt];
    if (![_publication start]) {
        MinePeerPublication *operation = _publication;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self minePublication:operation failed:discoveryError(@"Bonjour publication could not start.")];
        });
    }
}
- (void)mineStopPublication {
    MinePeerPublication *operation = _publication;
    _publication = nil;
    [operation cancel];
    [operation release];
}
- (void)stopAdvertisingPeer {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self stopAdvertisingPeer]; });
        return;
    }
    [self mineStopPublication];
}
- (void)minePublication:(MinePeerPublication *)publication failed:(NSError *)error {
    if (publication != _publication)
        return;
    [self mineStopPublication];
    id<MCNearbyServiceAdvertiserDelegate> delegate = [_delegate retain];
    @try {
        if ([delegate respondsToSelector:@selector(advertiser:didNotStartAdvertisingPeer:)])
            [delegate advertiser:self didNotStartAdvertisingPeer:error];
    } @finally {
        [delegate release];
    }
}
- (void)dealloc {
    [self mineStopPublication];
    [_myPeerID release];
    [_serviceType release];
    [_discoveryInfo release];
    [_txt release];
    [super dealloc];
}
@end

@interface MCNearbyServiceBrowser () <NSNetServiceBrowserDelegate,NSNetServiceDelegate>
@end
@implementation MCNearbyServiceBrowser {
    __weak id<MCNearbyServiceBrowserDelegate> _delegate;
    NSNetServiceBrowser *_browser;
    NSMutableDictionary<NSString *, NSNetService *> *_services;
    NSMutableDictionary<NSString *, MCPeerID *> *_peers;
}
@synthesize delegate = _delegate;
- (instancetype)init {
    return [self initWithPeer:nil serviceType:nil];
}
- (instancetype)initWithPeer:(MCPeerID *)peer serviceType:(NSString *)serviceType {
    if (![peer isKindOfClass:[MCPeerID class]] || !validServiceType(serviceType)) {
        [self release];
        invalidParameters();
    }
    if ((self = [super init])) {
        _myPeerID = [peer retain];
        _serviceType = [serviceType copy];
        _services = [[NSMutableDictionary alloc] init];
        _peers = [[NSMutableDictionary alloc] init];
    }
    return self;
}
- (void)startBrowsingForPeers {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self startBrowsingForPeers]; });
        return;
    }
    if (_browser)
        return;
    _browser = [[NSNetServiceBrowser alloc] init];
    _browser.delegate = self;
    [_browser searchForServicesOfType:dnsType(_serviceType) inDomain:@"local."];
}
- (void)mineStopBrowser {
    NSNetServiceBrowser *browser = _browser;
    _browser = nil;
    browser.delegate = nil;
    [browser stop];
    [browser release];
    NSArray *services = [[_services allValues] copy];
    [_services removeAllObjects];
    [_peers removeAllObjects];
    for (NSNetService *service in services) {
        service.delegate = nil;
        [service stop];
    }
    [services release];
}
- (void)stopBrowsingForPeers {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self stopBrowsingForPeers]; });
        return;
    }
    [self mineStopBrowser];
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didNotSearch:(NSDictionary *)error {
    if (browser != _browser)
        return;
    [self mineStopBrowser];
    id<MCNearbyServiceBrowserDelegate> delegate = [_delegate retain];
    @try {
        if ([delegate respondsToSelector:@selector(browser:didNotStartBrowsingForPeers:)])
            [delegate browser:self didNotStartBrowsingForPeers:discoveryError(@"Bonjour peer browsing is unavailable.")];
    } @finally {
        [delegate release];
    }
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didFindService:(NSNetService *)service moreComing:(BOOL)more {
    if (browser != _browser)
        return;
    NSString *key = service.name.lowercaseString;
    NSUUID *identifier = instanceIdentifier(service.name);
    if (!identifier || [identifier isEqual:_myPeerID.mineIdentifier] || _services[key])
        return;
    _services[key] = service;
    service.delegate = self;
    [service resolveWithTimeout:5];
}
- (void)netServiceDidResolveAddress:(NSNetService *)service {
    NSString *key = service.name.lowercaseString;
    if (_services[key] != service || _peers[key] || service.port != 0 || !service.addresses.count)
        return;
    NSDictionary *info = nil;
    NSString *name = displayName(service.TXTRecordData, &info);
    NSUUID *identifier = instanceIdentifier(service.name);
    MCPeerID *peer = [[[MCPeerID alloc] mineInitWithDisplayName:name identifier:identifier] autorelease];
    if (!peer)
        return;
    service.delegate = nil;
    [service stop];
    _peers[key] = peer;
    id<MCNearbyServiceBrowserDelegate> delegate = [_delegate retain];
    @try {
        if ([delegate respondsToSelector:@selector(browser:foundPeer:withDiscoveryInfo:)])
            [delegate browser:self foundPeer:peer withDiscoveryInfo:info];
    } @finally {
        [delegate release];
    }
}
- (void)netServiceBrowser:(NSNetServiceBrowser *)browser didRemoveService:(NSNetService *)service moreComing:(BOOL)more {
    if (browser != _browser)
        return;
    NSString *key = service.name.lowercaseString;
    NSNetService *resolving = [[_services objectForKey:key] retain];
    MCPeerID *peer = [[_peers objectForKey:key] retain];
    [_services removeObjectForKey:key];
    [_peers removeObjectForKey:key];
    resolving.delegate = nil;
    [resolving stop];
    [resolving release];
    id<MCNearbyServiceBrowserDelegate> delegate = [_delegate retain];
    @try {
        if (peer && [delegate respondsToSelector:@selector(browser:lostPeer:)])
            [delegate browser:self lostPeer:peer];
    } @finally {
        [delegate release];
        [peer release];
    }
}
- (void)invitePeer:(MCPeerID *)peer toSession:(MCSession *)session withContext:(NSData *)context
           timeout:(NSTimeInterval)timeout {
    if (![peer isKindOfClass:[MCPeerID class]] || ![session isKindOfClass:[MCSession class]])
        invalidParameters();
    /* Discovery-only advertisements have no transport endpoint to invite. */
    dispatch_async(dispatch_get_main_queue(), ^{
        id<MCSessionDelegate> delegate = [session.delegate retain];
        @try {
            if ([delegate respondsToSelector:@selector(session:peer:didChangeState:)])
                [delegate session:session peer:peer didChangeState:MCSessionStateNotConnected];
        } @finally {
            [delegate release];
        }
    });
}
- (void)dealloc {
    [self mineStopBrowser];
    [_myPeerID release];
    [_serviceType release];
    [_services release];
    [_peers release];
    [super dealloc];
}
@end
