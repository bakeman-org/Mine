/* SPDX-License-Identifier: MIT */
#import "MineBackgroundAssets.h"
#include <CommonCrypto/CommonDigest.h>
#include <errno.h>

NSErrorDomain const BAErrorDomain = @"BAErrorDomain";
BADownloaderPriority const BADownloaderPriorityMin = -1000;
BADownloaderPriority const BADownloaderPriorityDefault = 0;
BADownloaderPriority const BADownloaderPriorityMax = 1000;

BOOL mineAssetIsHTTPS(NSURL *url) {
    return url.host.length && [url.scheme.lowercaseString isEqualToString:@"https"];
}

NSError *mineAssetError(BAErrorCode code, NSString *reason, NSError *underlying) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (reason) info[NSLocalizedDescriptionKey] = reason;
    if (underlying) info[NSUnderlyingErrorKey] = underlying;
    return [NSError errorWithDomain:BAErrorDomain code:code userInfo:info];
}

NSError *mineAssetFilesystemError(void) {
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:nil];
}

NSDictionary *mineAssetReadPlist(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    if (!data) return nil;
    id value = [NSPropertyListSerialization propertyListWithData:data
        options:NSPropertyListImmutable format:NULL error:NULL];
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

BOOL mineAssetWritePlist(NSDictionary *fields, NSString *path, NSError **error) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:fields
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    return data && [data writeToFile:path options:NSDataWritingAtomic error:error];
}

NSString *mineAssetPathKey(NSString *identifier) {
    NSData *bytes = [identifier dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes.length || bytes.length > UINT32_MAX) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, digest);
    const char hex[] = "0123456789abcdef";
    char key[sizeof(digest) * 2 + 1];
    for (size_t i = 0; i < sizeof(digest); ++i) {
        key[i * 2] = hex[digest[i] >> 4];
        key[i * 2 + 1] = hex[digest[i] & 15];
    }
    key[sizeof(digest) * 2] = '\0';
    return [NSString stringWithUTF8String:key];
}

@implementation BADownload {
@protected
    NSString *_identifier;
    NSString *_uniqueIdentifier;
    BOOL _essential;
    BADownloaderPriority _priority;
    BADownloadState _state;
}
@synthesize identifier = _identifier, uniqueIdentifier = _uniqueIdentifier,
            essential = _essential, priority = _priority;

+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    [self release];
    return nil;
}
- (void)encodeWithCoder:(NSCoder *)coder {}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (instancetype)copyAsNonEssential { return [self copy]; }
- (BADownloadState)state {
    @synchronized(self) { return _state; }
}
- (void)mineSetState:(BADownloadState)state {
    @synchronized(self) { _state = state; }
}
- (NSUInteger)hash { return _uniqueIdentifier.hash; }
- (BOOL)isEqual:(id)other {
    return other == self || ([other isKindOfClass:BADownload.class] &&
        _uniqueIdentifier && [_uniqueIdentifier isEqualToString:[(BADownload *)other uniqueIdentifier]]);
}
- (void)dealloc {
    [_identifier release];
    [_uniqueIdentifier release];
    [super dealloc];
}
@end

@implementation BAURLDownload {
    NSURLRequest *_request;
    NSString *_applicationGroup;
    NSUInteger _fileSize;
}
- (instancetype)initWithIdentifier:(NSString *)identifier request:(NSURLRequest *)request
         applicationGroupIdentifier:(NSString *)group {
    return [self initWithIdentifier:identifier request:request essential:NO fileSize:0
         applicationGroupIdentifier:group priority:BADownloaderPriorityDefault];
}
- (instancetype)initWithIdentifier:(NSString *)identifier request:(NSURLRequest *)request
         applicationGroupIdentifier:(NSString *)group priority:(BADownloaderPriority)priority {
    return [self initWithIdentifier:identifier request:request essential:NO fileSize:0
         applicationGroupIdentifier:group priority:priority];
}
- (instancetype)initWithIdentifier:(NSString *)identifier request:(NSURLRequest *)request
                          fileSize:(NSUInteger)fileSize applicationGroupIdentifier:(NSString *)group {
    return [self initWithIdentifier:identifier request:request essential:NO fileSize:fileSize
         applicationGroupIdentifier:group priority:BADownloaderPriorityDefault];
}
- (instancetype)initWithIdentifier:(NSString *)identifier request:(NSURLRequest *)request
                         essential:(BOOL)essential fileSize:(NSUInteger)fileSize
         applicationGroupIdentifier:(NSString *)group priority:(BADownloaderPriority)priority {
    if ((self = [super init])) {
        _identifier = [identifier copy];
        _uniqueIdentifier = [NSUUID.UUID.UUIDString copy];
        _request = [request copy];
        _applicationGroup = [group copy];
        _fileSize = fileSize;
        _essential = essential;
        _priority = priority;
    }
    return self;
}
- (NSURLRequest *)mineRequest { return _request; }
- (NSString *)mineApplicationGroup { return _applicationGroup; }
- (NSUInteger)mineFileSize { return _fileSize; }
- (NSDictionary *)mineRecord {
    return @{
        @"version": @1, @"identifier": _identifier ?: @"", @"unique": _uniqueIdentifier ?: @"",
        @"request": _request.URL.absoluteString ?: @"", @"headers": _request.allHTTPHeaderFields ?: @{},
        @"method": _request.HTTPMethod ?: @"GET", @"body": _request.HTTPBody ?: [NSData data],
        @"timeout": @(_request.timeoutInterval), @"group": _applicationGroup ?: @"",
        @"fileSize": @(_fileSize), @"essential": @(_essential), @"priority": @(_priority),
        @"state": @(self.state),
    };
}
- (instancetype)mineInitWithRecord:(NSDictionary *)record {
    if ([record isKindOfClass:NSDictionary.class] && [record[@"version"] isEqual:@1]) {
        NSArray *strings = @[@"identifier", @"unique", @"request", @"group", @"method"];
        NSArray *numbers = @[@"fileSize", @"essential", @"priority", @"timeout", @"state"];
        for (NSString *key in strings)
            if (![record[key] isKindOfClass:NSString.class] || ![record[key] length]) goto invalid;
        for (NSString *key in numbers)
            if (![record[key] isKindOfClass:NSNumber.class]) goto invalid;
        NSDictionary *headers = record[@"headers"];
        NSData *body = record[@"body"];
        if (![headers isKindOfClass:NSDictionary.class] || ![body isKindOfClass:NSData.class] ||
            ![[[NSUUID alloc] initWithUUIDString:record[@"unique"]] autorelease]) goto invalid;
        NSMutableURLRequest *request = [[[NSMutableURLRequest alloc]
            initWithURL:[NSURL URLWithString:record[@"request"]] cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
            timeoutInterval:[record[@"timeout"] doubleValue]] autorelease];
        if (!request) goto invalid;
        for (NSString *name in headers) {
            NSString *value = headers[name];
            if (![name isKindOfClass:NSString.class] || ![value isKindOfClass:NSString.class]) goto invalid;
            [request setValue:value forHTTPHeaderField:name];
        }
        request.HTTPMethod = record[@"method"];
        if (body.length) request.HTTPBody = body;
        self = [self initWithIdentifier:record[@"identifier"] request:request
            essential:[record[@"essential"] boolValue] fileSize:[record[@"fileSize"] unsignedIntegerValue]
            applicationGroupIdentifier:record[@"group"] priority:[record[@"priority"] integerValue]];
        if (self) {
            [_uniqueIdentifier release];
            _uniqueIdentifier = [record[@"unique"] copy];
            _state = [record[@"state"] integerValue];
        }
        return self;
    }
invalid:
    [self release];
    return nil;
}
+ (instancetype)mineDownloadWithRecord:(NSDictionary *)record {
    return [[[self alloc] mineInitWithRecord:record] autorelease];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSSet *classes = [NSSet setWithArray:@[NSDictionary.class, NSString.class, NSNumber.class, NSData.class]];
    return [self mineInitWithRecord:[coder decodeObjectOfClasses:classes forKey:@"asset"]];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:self.mineRecord forKey:@"asset"]; }
- (id)copyWithZone:(NSZone *)zone {
    return [[[self class] allocWithZone:zone] mineInitWithRecord:self.mineRecord];
}
- (instancetype)copyAsNonEssential {
    BAURLDownload *download = [self copy];
    download->_essential = NO;
    return download;
}
- (void)dealloc { [_request release]; [_applicationGroup release]; [super dealloc]; }
@end
