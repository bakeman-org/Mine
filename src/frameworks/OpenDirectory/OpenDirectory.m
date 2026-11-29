/* SPDX-License-Identifier: MIT
 * Own read-only OpenDirectory model over Mine's existing real POSIX NSS service.
 * Public ABI/constants: Apple OpenDirectory headers; no upstream implementation.
 */
#import <OpenDirectory/OpenDirectory.h>
#include <pwd.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>

NSString *const kODAttributeTypeAllAttributes = @"dsAttributesAll";
NSString *const kODAttributeTypeAltSecurityIdentities = @"dsAttrTypeStandard:AltSecurityIdentities";
NSString *const kODAttributeTypeMetaRecordName = @"dsAttrTypeStandard:AppleMetaRecordName";
NSString *const kODAttributeTypeRecordName = @"dsAttrTypeStandard:RecordName";
NSString *const kODAttributeTypeStandardOnly = @"dsAttrTypeStandard:StandardOnly";
NSString *const kODAttributeTypeUserShell = @"dsAttrTypeStandard:UserShell";
NSString *const kODRecordTypeUsers = @"dsRecTypeStandard:Users";
static NSString *const localNode = @"/Local/Default";

/* This subset reports real POSIX-domain failures, not guessed OD error numbers. */
static void clearError(NSError **error) { if (error) *error = nil; }
static id fail(NSError **error, NSInteger code, NSString *message) {
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:code
        userInfo:[NSDictionary dictionaryWithObject:message forKey:NSLocalizedDescriptionKey]];
    return nil;
}
static NSArray *strings(id input) {
    NSArray *items = [input isKindOfClass:[NSString class]] ? [NSArray arrayWithObject:input]
                   : [input isKindOfClass:[NSArray class]] ? input : nil;
    if (!items || ![items count]) return nil;
    for (id item in items) {
        if (![item isKindOfClass:[NSString class]]) return nil;
        const char *bytes = [item UTF8String];
        if (!bytes || strlen(bytes) != [item lengthOfBytesUsingEncoding:NSUTF8StringEncoding]) return nil;
    }
    return items;
}
static BOOL allEqual(NSArray *items, NSString *value) {
    if (!items) return NO;
    for (NSString *item in items) if (![item isEqualToString:value]) return NO;
    return YES;
}
static BOOL validAttributes(id input) {
    if (!input) return YES; /* currently supported standard attributes */
    NSArray *items = strings(input);
    if (!items) return NO;
    for (NSString *item in items)
        if (![item isEqualToString:kODAttributeTypeAllAttributes] &&
            ![item isEqualToString:kODAttributeTypeRecordName] &&
            ![item isEqualToString:kODAttributeTypeMetaRecordName] &&
            ![item isEqualToString:kODAttributeTypeAltSecurityIdentities] &&
            ![item isEqualToString:kODAttributeTypeStandardOnly] &&
            ![item isEqualToString:kODAttributeTypeUserShell]) return NO;
    return YES;
}

@implementation ODSession
+ (id)defaultSession {
    static ODSession *shared;
    @synchronized([ODSession class]) {
        if (!shared) shared = [[ODSession alloc] initWithOptions:nil error:NULL];
    }
    return shared;
}
+ (id)sessionWithOptions:(NSDictionary *)options error:(NSError **)error {
    return [[[self alloc] initWithOptions:options error:error] autorelease];
}
- (id)init { return [self initWithOptions:nil error:NULL]; }
- (id)initWithOptions:(NSDictionary *)options error:(NSError **)error {
    clearError(error);
    if (options && ![options isKindOfClass:[NSDictionary class]]) {
        [self release]; return fail(error, EINVAL, @"Session options must be a dictionary.");
    }
    if ([options count]) {
        [self release]; return fail(error, ENOTSUP, @"Remote and proxy directory sessions are not supported.");
    }
    return [super init];
}
- (NSArray *)nodeNamesAndReturnError:(NSError **)error {
    clearError(error);
    return [NSArray arrayWithObject:localNode];
}
@end

@implementation ODNode
+ (id)nodeWithSession:(ODSession *)session type:(ODNodeType)type error:(NSError **)error {
    return [[[self alloc] initWithSession:session type:type error:error] autorelease];
}
+ (id)nodeWithSession:(ODSession *)session name:(NSString *)name error:(NSError **)error {
    return [[[self alloc] initWithSession:session name:name error:error] autorelease];
}
- (id)init { return [self initWithSession:nil type:kODNodeTypeLocalNodes error:NULL]; }
- (id)initWithSession:(ODSession *)session type:(ODNodeType)type error:(NSError **)error {
    clearError(error);
    if (type != kODNodeTypeLocalNodes && type != kODNodeTypeAuthentication) {
        [self release]; return fail(error, ENOTSUP, @"Only the local read-only directory search view is supported.");
    }
    return [self initWithSession:session name:localNode error:error];
}
- (id)initWithSession:(ODSession *)session name:(NSString *)name error:(NSError **)error {
    clearError(error);
    if (session && ![session isKindOfClass:[ODSession class]]) {
        [self release]; return fail(error, EINVAL, @"Invalid directory session.");
    }
    if (![name isKindOfClass:[NSString class]] || ![name isEqualToString:localNode]) {
        [self release]; return fail(error, ENOTSUP, @"Remote or unknown directory nodes are not supported.");
    }
    if ((self = [super init])) {
        _session = [(session ?: [ODSession defaultSession]) retain]; _name = [name copy];
    }
    return self;
}
- (NSString *)nodeName { return _name; }
- (BOOL)setCredentialsWithRecordType:(ODRecordType)type recordName:(NSString *)name
                            password:(NSString *)password error:(NSError **)error {
    (void)type; (void)name; (void)password;
    fail(error, ENOTSUP, @"Directory credential authentication is not supported."); return NO;
}
- (void)dealloc { [_name release]; [_session release]; [super dealloc]; }
@end

@interface ODRecord (MinePrivate)
- (id)mine_initWithNode:(ODNode *)node name:(NSString *)name;
@end
@implementation ODQuery
+ (ODQuery *)queryWithNode:(ODNode *)node forRecordTypes:(id)recordTypes
                attribute:(ODAttributeType)attribute matchType:(ODMatchType)matchType
              queryValues:(id)values returnAttributes:(id)attributes
           maximumResults:(NSInteger)maximumResults error:(NSError **)error {
    return [[[self alloc] initWithNode:node forRecordTypes:recordTypes attribute:attribute
        matchType:matchType queryValues:values returnAttributes:attributes
        maximumResults:maximumResults error:error] autorelease];
}
- (id)initWithNode:(ODNode *)node forRecordTypes:(id)recordTypes
         attribute:(ODAttributeType)attribute matchType:(ODMatchType)matchType
       queryValues:(id)values returnAttributes:(id)attributes
    maximumResults:(NSInteger)maximumResults error:(NSError **)error {
    clearError(error);
    NSArray *names = strings(values);
    if (![node isKindOfClass:[ODNode class]] || ![node nodeName] || !names || maximumResults < 0) {
        [self release]; return fail(error, EINVAL, @"Invalid node, exact query values or maximum result count.");
    }
    if (!allEqual(strings(recordTypes), kODRecordTypeUsers) ||
        ![attribute isKindOfClass:[NSString class]] || ![attribute isEqualToString:kODAttributeTypeRecordName] ||
        matchType != kODMatchEqualTo || !validAttributes(attributes)) {
        [self release]; return fail(error, ENOTSUP, @"Only exact Users record-name queries and the supported attribute set are available.");
    }
    for (NSString *name in names) if (![name length]) {
        [self release]; return fail(error, EINVAL, @"Record names must not be empty.");
    }
    if ((self = [super init])) {
        _node = [node retain]; _names = [[NSArray alloc] initWithArray:names copyItems:YES];
        _maximumResults = maximumResults;
    }
    return self;
}
- (NSArray *)resultsAllowingPartial:(BOOL)allowPartial error:(NSError **)error {
    clearError(error);
    if (allowPartial) return fail(error, ENOTSUP, @"Immediate partial directory results require an asynchronous provider.");
    if (!_node || !_names) return fail(error, EINVAL, @"The query was not initialized with a directory node.");
    NSMutableArray *records = [NSMutableArray array];
    NSMutableArray *seen = [NSMutableArray array];
    for (NSString *name in _names) {
        size_t capacity = 1024;
        char *buffer = NULL; struct passwd entry; struct passwd *result = NULL; int status;
        do {
            free(buffer); buffer = malloc(capacity);
            if (!buffer) return fail(error, ENOMEM, @"Could not allocate a directory lookup buffer.");
            status = getpwnam_r([name UTF8String], &entry, buffer, capacity, &result);
            if (status == ERANGE) capacity *= 2;
        } while (status == ERANGE && capacity <= 1024 * 1024);
        if (status) { free(buffer); return fail(error, status, @"The POSIX directory lookup failed."); }
        if (result) {
            NSString *canonicalName = result->pw_name ? [[NSString alloc] initWithUTF8String:result->pw_name] : nil;
            free(buffer);
            if (!canonicalName) return fail(error, EILSEQ, @"The POSIX directory record name is not valid UTF-8.");
            if (![seen containsObject:canonicalName]) {
                ODRecord *record = [[ODRecord alloc] mine_initWithNode:_node name:canonicalName];
                [records addObject:record]; [record release]; [seen addObject:canonicalName];
            }
            [canonicalName release];
            if (_maximumResults && [records count] >= (NSUInteger)_maximumResults) break;
        } else free(buffer);
    }
    return [[records copy] autorelease];
}
- (void)dealloc { [_names release]; [_node release]; [super dealloc]; }
@end

@implementation ODRecord
- (id)mine_initWithNode:(ODNode *)node name:(NSString *)name {
    if ((self = [super init])) { _node = [node retain]; _name = [name copy]; }
    return self;
}
- (NSString *)recordName { return _name; }
- (NSString *)recordType { return _name ? kODRecordTypeUsers : nil; }
- (NSArray *)valuesForAttribute:(ODAttributeType)attribute error:(NSError **)error {
    clearError(error);
    if (!_name || ![attribute isKindOfClass:[NSString class]])
        return fail(error, EINVAL, @"Invalid directory record or attribute.");
    if ([attribute isEqualToString:kODAttributeTypeRecordName]) return [NSArray arrayWithObject:_name];
    return fail(error, ENOTSUP, @"The POSIX directory backend does not expose this directory attribute or LDAP identity metadata.");
}
- (BOOL)setValue:(id)value forAttribute:(ODAttributeType)attribute error:(NSError **)error {
    (void)value; (void)attribute;
    fail(error, EROFS, @"The local directory view is read only."); return NO;
}
- (void)dealloc { [_name release]; [_node release]; [super dealloc]; }
@end
