/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <Foundation/NSURLRequest.h>
#import <Foundation/NSURLSession.h>
typedef NSUInteger NSURLCredentialPersistence;
enum {
    NSURLCredentialPersistenceNone = 0,
    NSURLCredentialPersistenceForSession = 1,
    NSURLCredentialPersistencePermanent = 2,
    NSURLCredentialPersistenceSynchronizable = 3,
};
@interface NSCachedURLResponse : NSObject
@end

#import <objc/runtime.h>
#include <dispatch/dispatch.h>
#include <stdint.h>

NSString *const NSURLAuthenticationMethodServerTrust = @"NSURLAuthenticationMethodServerTrust";
const int64_t NSURLSessionTransferSizeUnknown = -1;

static NSMutableArray *registeredProtocols(void) {
    static NSMutableArray *classes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ classes = [NSMutableArray new]; });
    return classes;
}
static void protocolKey(void) {}
static NSMutableDictionary *requestProperties(NSURLRequest *request) {
    @synchronized(NSStringFromClass([request class])) {
        NSMutableDictionary *dict = objc_getAssociatedObject(request, protocolKey);
        if (!dict) {
            dict = [NSMutableDictionary new];
            objc_setAssociatedObject(request, protocolKey, dict, OBJC_ASSOCIATION_RETAIN);
        }
        return dict;
    }
}

@interface NSURLProtocol : NSObject
+ (BOOL)canInitWithRequest:(NSURLRequest *)request;
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request;
@end
@implementation NSURLProtocol {
    NSURLRequest *_request;
}
+ (void)registerClass:(Class)protocolClass {
    if (protocolClass) [registeredProtocols() addObject:protocolClass];
}
+ (void)unregisterClass:(Class)protocolClass {
    [registeredProtocols() removeObject:protocolClass];
}
+ (NSArray *)registeredClasses { return registeredProtocols(); }
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { (void)request; return NO; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
+ (BOOL)requestIsCacheEquivalent:(NSURLRequest *)a toRequest:(NSURLRequest *)b {
    return [a.URL isEqual:b.URL] && a.cachePolicy == b.cachePolicy;
}
+ (id)propertyForKey:(NSString *)key inRequest:(NSURLRequest *)request {
    return request ? requestProperties(request)[key] : nil;
}
+ (void)setProperty:(id)value forKey:(NSString *)key inRequest:(NSMutableURLRequest *)request {
    if (request) requestProperties(request)[key] = value;
}
+ (void)removePropertyForKey:(NSString *)key inRequest:(NSMutableURLRequest *)request {
    if (request) [requestProperties(request) removeObjectForKey:key];
}
- (instancetype)initWithRequest:(NSURLRequest *)request
                 cachedResponse:(NSCachedURLResponse *)cachedResponse
                         client:(id)client {
    if ((self = [super init])) {
        _request = [request retain];
        (void)cachedResponse; (void)client;
    }
    return self;
}
- (instancetype)initWithRequest:(NSURLRequest *)request client:(id)client {
    return [self initWithRequest:request cachedResponse:nil client:client];
}
- (NSURLRequest *)request { return _request; }
- (void)startLoading {}
- (void)stopLoading {}
- (void)dealloc {
    [_request release];
    [super dealloc];
}
@end

@interface NSURLCredential : NSObject <NSCopying>
@property(readonly, copy) NSString *user, *password;
@end
@implementation NSURLCredential {
    NSString *_user, *_password;
    NSInteger _type;
    NSURLCredentialPersistence _persistence;
}
+ (instancetype)credentialWithUser:(NSString *)user password:(NSString *)password
                        persistence:(NSURLCredentialPersistence)persistence {
    return [[[self alloc] initWithUser:user password:password persistence:persistence] autorelease];
}
- (instancetype)initWithUser:(NSString *)user password:(NSString *)password
                 persistence:(NSURLCredentialPersistence)persistence {
    if ((self = [super init])) {
        _user = [user copy];
        _password = [password copy];
        _persistence = persistence;
    }
    return self;
}
@synthesize user = _user, password = _password;
- (NSURLCredentialPersistence)persistence { return _persistence; }
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc {
    [_user release];
    [_password release];
    [super dealloc];
}
@end

@interface NSURLCredentialStorage : NSObject
@end
@implementation NSURLCredentialStorage
+ (NSURLCredentialStorage *)sharedCredentialStorage {
    static NSURLCredentialStorage *storage;
    if (!storage) storage = [self new];
    return storage;
}
- (NSDictionary *)credentialsForProtectionSpace:(id)space { (void)space; return @{}; }
- (NSDictionary *)allCredentials { return @{}; }
@end

@interface NSURLCache : NSObject
@end
@implementation NSURLCache
+ (NSURLCache *)sharedURLCache {
    static NSURLCache *cache;
    if (!cache) cache = [self new];
    return cache;
}
- (NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)request { (void)request; return nil; }
- (void)storeCachedResponse:(NSCachedURLResponse *)response forRequest:(NSURLRequest *)request {
    (void)response; (void)request;
}
- (void)removeCachedResponseForRequest:(NSURLRequest *)request { (void)request; }
- (void)removeAllCachedResponses {}
- (void)removeAllCachedResponsesSinceDate:(NSDate *)date { (void)date; }
- (NSUInteger)memoryCapacity { return 0; }
- (void)setMemoryCapacity:(NSUInteger)capacity { (void)capacity; }
- (NSUInteger)diskCapacity { return 0; }
- (void)setDiskCapacity:(NSUInteger)capacity { (void)capacity; }
- (NSUInteger)currentMemoryUsage { return 0; }
- (NSUInteger)currentDiskUsage { return 0; }
@end
