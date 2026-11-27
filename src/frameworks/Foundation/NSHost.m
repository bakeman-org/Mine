/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSHost.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSNumber.h>
#include <ifaddrs.h>
#include <netdb.h>
#include <unistd.h>

typedef enum { HostLocal, HostName, HostAddress } HostQuery;

static void appendName(NSMutableArray *values,const char *utf8) {
    if (!utf8 || !*utf8) return;
    NSString *value=[NSString stringWithUTF8String:utf8];
    if (value.length && ![values containsObject:value]) [values addObject:value];
}

static void appendSocketAddress(NSMutableArray *addresses,const struct sockaddr *socket,socklen_t length) {
    if (!socket || (socket->sa_family != AF_INET && socket->sa_family != AF_INET6)) return;
    char host[1025];
    if (!getnameinfo(socket,length,host,sizeof(host),NULL,0,NI_NUMERICHOST))
        appendName(addresses,host);
}

@implementation NSHost {
    NSArray *_names,*_addresses;
    NSString *_localizedName;
}
static BOOL hostCacheEnabled=YES;
static NSMutableDictionary *hostCache;
static unsigned long hostCacheGeneration;

+ (instancetype)currentHost { return [self mineHost:nil query:HostLocal]; }
+ (instancetype)hostWithName:(NSString *)name {
    return name ? [self mineHost:name query:HostName] : self.currentHost;
}
+ (instancetype)hostWithAddress:(NSString *)address { return [self mineHost:address query:HostAddress]; }
+ (instancetype)mineHost:(NSString *)value query:(HostQuery)query {
    if (query!=HostLocal && (![value isKindOfClass:NSString.class] || !value.length)) return nil;
    NSArray *key=@[self,@(query),value.lowercaseString ?: @""];
    unsigned long generation;
    @synchronized(NSHost.class) {
        NSHost *cached=hostCache[key];
        if (cached) return [[cached retain] autorelease];
        generation=hostCacheGeneration;
    }
    NSHost *resolved=[[[self alloc] mineInitWithValue:value query:query] autorelease];
    if (!resolved) return nil;
    @synchronized(NSHost.class) {
        if (!hostCacheEnabled || generation!=hostCacheGeneration) return resolved;
        NSHost *cached=hostCache[key];
        if (cached) return [[cached retain] autorelease];
        if (!hostCache) hostCache=[NSMutableDictionary new];
        if (hostCache.count>=128) [hostCache removeAllObjects];
        hostCache[key]=resolved;
    }
    return resolved;
}
- (instancetype)mineInitWithValue:(NSString *)value query:(HostQuery)query {
    if (!(self=[super init])) return nil;
    NSMutableArray *names=[NSMutableArray array],*addresses=[NSMutableArray array];
    char hostname[256]={0};
    const char *request=value.UTF8String;
    if (query==HostLocal) {
        if (!gethostname(hostname,sizeof(hostname))) {
            hostname[sizeof(hostname)-1]=0;
            request=hostname;
            _localizedName=[[NSString alloc] initWithUTF8String:hostname];
        }
        struct ifaddrs *interfaces=NULL;
        if (!getifaddrs(&interfaces)) {
            for (const struct ifaddrs *item=interfaces;item;item=item->ifa_next)
                if (item->ifa_addr) appendSocketAddress(addresses,item->ifa_addr,item->ifa_addr->sa_len);
            freeifaddrs(interfaces);
        }
    }
    if (request && *request) {
        if (query!=HostAddress) appendName(names,request);
        struct addrinfo hints={.ai_flags=query==HostAddress?AI_NUMERICHOST:AI_CANONNAME,
                               .ai_socktype=SOCK_STREAM};
        struct addrinfo *results=NULL;
        if (!getaddrinfo(request,NULL,&hints,&results)) {
            for (const struct addrinfo *item=results;item;item=item->ai_next) {
                appendSocketAddress(addresses,item->ai_addr,item->ai_addrlen);
                appendName(names,item->ai_canonname);
                if (query==HostAddress && item->ai_addr) {
                    char domain[1025];
                    if (!getnameinfo(item->ai_addr,item->ai_addrlen,domain,sizeof(domain),NULL,0,NI_NAMEREQD))
                        appendName(names,domain);
                }
            }
            freeaddrinfo(results);
        }
    }
    if (query!=HostLocal && !addresses.count) { [self release];return nil; }
    _names=[names copy];_addresses=[addresses copy];
    return self;
}
+ (BOOL)isHostCacheEnabled { @synchronized(NSHost.class) { return hostCacheEnabled; } }
+ (void)setHostCacheEnabled:(BOOL)enabled {
    @synchronized(NSHost.class) {
        if (hostCacheEnabled==enabled) return;
        hostCacheEnabled=enabled;
        [self flushHostCache];
    }
}
+ (void)flushHostCache {
    @synchronized(NSHost.class) {
        ++hostCacheGeneration;
        [hostCache removeAllObjects];
    }
}
- (NSArray *)names { return _names; }
- (NSArray *)addresses { return _addresses; }
- (NSString *)name { return _names.firstObject; }
- (NSString *)address { return _addresses.firstObject; }
- (NSString *)localizedName { return _localizedName; }
- (BOOL)isEqualToHost:(NSHost *)other {
    if (self==other) return YES;
    if (![other isKindOfClass:NSHost.class]) return NO;
    for (NSString *address in _addresses)
        if ([other.addresses containsObject:address]) return YES;
    return NO;
}
- (void)dealloc {
    [_names release];[_addresses release];[_localizedName release];[super dealloc];
}
@end
