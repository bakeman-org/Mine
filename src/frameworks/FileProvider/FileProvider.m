/* SPDX-License-Identifier: MIT -- FileProvider backed by real persistent filesystem domains & SQLite registry. */
#import <FileProvider/FileProvider.h>
#include <dispatch/dispatch.h>
#include <sqlite3.h>
#include <stdlib.h>
#include <string.h>

NSErrorDomain const NSFileProviderErrorDomain = @"NSFileProviderErrorDomain";
NSFileProviderItemIdentifier const NSFileProviderRootContainerItemIdentifier = @"NSFileProviderRootContainerItemIdentifier";
NSFileProviderItemIdentifier const NSFileProviderWorkingSetContainerItemIdentifier = @"NSFileProviderWorkingSetContainerItemIdentifier";
NSFileProviderItemIdentifier const NSFileProviderTrashContainerItemIdentifier = @"NSFileProviderTrashContainerItemIdentifier";
NSNotificationName const NSFileProviderDomainDidChange = @"NSFileProviderDomainDidChange";

static NSString *fileProviderRootDir(void) {
    const char *state = getenv("XDG_STATE_HOME");
    NSString *stateDir = state ? [NSString stringWithUTF8String:state] : nil;
    NSString *base = stateDir.isAbsolutePath ? [stateDir stringByAppendingPathComponent:@"mine/fileprovider"]
        : [NSHomeDirectory() stringByAppendingPathComponent:@".local/state/mine/fileprovider"];
    [[NSFileManager defaultManager] createDirectoryAtPath:base withIntermediateDirectories:YES
                                               attributes:@{NSFilePosixPermissions: @0700} error:NULL];
    return base;
}

static NSString *sanitizeDomainComponent(NSString *raw) {
    if (!raw.length) return @"default";
    NSMutableString *out = [NSMutableString stringWithCapacity:raw.length];
    for (NSUInteger i = 0; i < raw.length; ++i) {
        unichar c = [raw characterAtIndex:i];
        if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_' || c == '.')
            [out appendFormat:@"%C", c];
        else
            [out appendString:@"_"];
    }
    if ([out isEqualToString:@"."] || [out isEqualToString:@".."]) return @"domain";
    return out;
}

static NSError *fpError(NSFileProviderErrorCode code, NSString *desc) {
    return [NSError errorWithDomain:NSFileProviderErrorDomain code:code
                           userInfo:@{NSLocalizedDescriptionKey: desc ?: @"FileProvider error"}];
}

static sqlite3 *openFileProviderDB(void) {
    NSString *path = [fileProviderRootDir() stringByAppendingPathComponent:@"domains.sqlite"];
    sqlite3 *db = NULL;
    if (sqlite3_open(path.UTF8String, &db) != SQLITE_OK) {
        if (db) sqlite3_close(db);
        return NULL;
    }
    sqlite3_exec(db, "CREATE TABLE IF NOT EXISTS domains ("
                     "identifier TEXT PRIMARY KEY, "
                     "display_name TEXT NOT NULL, "
                     "rel_path TEXT NOT NULL, "
                     "hidden INTEGER NOT NULL DEFAULT 0, "
                     "user_enabled INTEGER NOT NULL DEFAULT 1, "
                     "signal_seq INTEGER NOT NULL DEFAULT 0);", NULL, NULL, NULL);
    return db;
}

@implementation NSFileProviderItemVersion {
    NSData *_contentVersion, *_metadataVersion;
}
@synthesize contentVersion = _contentVersion, metadataVersion = _metadataVersion;
+ (BOOL)supportsSecureCoding { return YES; }
+ (NSData *)beforeFirstSyncComponent {
    static NSData *marker = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char bytes[] = "mine-fp-before-sync";
        marker = [[NSData alloc] initWithBytes:bytes length:sizeof(bytes) - 1];
    });
    return marker;
}
- (instancetype)initWithContentVersion:(NSData *)contentVersion metadataVersion:(NSData *)metadataVersion {
    if ((self = [super init])) {
        _contentVersion = [contentVersion copy] ?: [[NSData data] retain];
        _metadataVersion = [metadataVersion copy] ?: [[NSData data] retain];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    return [self initWithContentVersion:[coder decodeObjectOfClass:NSData.class forKey:@"contentVersion"]
                        metadataVersion:[coder decodeObjectOfClass:NSData.class forKey:@"metadataVersion"]];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_contentVersion forKey:@"contentVersion"];
    [coder encodeObject:_metadataVersion forKey:@"metadataVersion"];
}
- (BOOL)isEqual:(id)other {
    if (self == other) return YES;
    if (![other isKindOfClass:NSFileProviderItemVersion.class]) return NO;
    NSFileProviderItemVersion *o = (NSFileProviderItemVersion *)other;
    return [_contentVersion isEqualToData:o.contentVersion] && [_metadataVersion isEqualToData:o.metadataVersion];
}
- (NSUInteger)hash { return _contentVersion.hash ^ _metadataVersion.hash; }
- (void)dealloc { [_contentVersion release]; [_metadataVersion release]; [super dealloc]; }
@end

@interface MineFileProviderFSItem : NSObject <NSFileProviderItem> {
    NSFileProviderItemIdentifier _itemIdentifier, _parentItemIdentifier;
    NSString *_filename;
    NSNumber *_documentSize;
    NSDate *_creationDate, *_contentModificationDate;
    NSFileProviderItemVersion *_itemVersion;
    NSFileProviderItemCapabilities _capabilities;
}
- (instancetype)initWithURL:(NSURL *)url rootURL:(NSURL *)rootURL;
@end

@implementation MineFileProviderFSItem
@synthesize itemIdentifier = _itemIdentifier, parentItemIdentifier = _parentItemIdentifier, filename = _filename;
@synthesize documentSize = _documentSize, creationDate = _creationDate, contentModificationDate = _contentModificationDate;
@synthesize itemVersion = _itemVersion, capabilities = _capabilities;

- (instancetype)initWithURL:(NSURL *)url rootURL:(NSURL *)rootURL {
    if ((self = [super init])) {
        NSString *rootPath = rootURL.path.stringByStandardizingPath;
        NSString *itemPath = url.path.stringByStandardizingPath;
        NSString *rel = [itemPath hasPrefix:rootPath] ? [itemPath substringFromIndex:rootPath.length] : itemPath.lastPathComponent;
        while ([rel hasPrefix:@"/"]) rel = [rel substringFromIndex:1];
        _itemIdentifier = [(rel.length ? rel : NSFileProviderRootContainerItemIdentifier) copy];
        NSString *parentRel = rel.stringByDeletingLastPathComponent;
        _parentItemIdentifier = [(parentRel.length ? parentRel : NSFileProviderRootContainerItemIdentifier) copy];
        _filename = [(url.lastPathComponent ?: @"") copy];
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:itemPath error:NULL];
        _documentSize = [(attrs[NSFileSize] ?: @0) copy];
        _creationDate = [(attrs[NSFileCreationDate] ?: [NSDate date]) retain];
        _contentModificationDate = [(attrs[NSFileModificationDate] ?: [NSDate date]) retain];
        double mtime = _contentModificationDate.timeIntervalSince1970;
        uint64_t fsz = _documentSize.unsignedLongLongValue;
        NSString *verStr = [NSString stringWithFormat:@"%llu:%.6f", (unsigned long long)fsz, mtime];
        NSData *verData = [verStr dataUsingEncoding:NSUTF8StringEncoding];
        _itemVersion = [[NSFileProviderItemVersion alloc] initWithContentVersion:verData metadataVersion:verData];
        _capabilities = NSFileProviderItemCapabilitiesAllowsAll;
    }
    return self;
}
- (void)dealloc {
    [_itemIdentifier release]; [_parentItemIdentifier release]; [_filename release];
    [_documentSize release]; [_creationDate release]; [_contentModificationDate release];
    [_itemVersion release];
    [super dealloc];
}
@end

@implementation NSFileProviderDomain {
    NSFileProviderDomainIdentifier _identifier;
    NSString *_displayName, *_pathRelativeToDocumentStorage;
    BOOL _disconnected, _userEnabled, _hidden;
    NSData *_backingStoreIdentity;
}
@synthesize identifier = _identifier, displayName = _displayName;
@synthesize pathRelativeToDocumentStorage = _pathRelativeToDocumentStorage;
@synthesize disconnected = _disconnected, userEnabled = _userEnabled, hidden = _hidden;
@synthesize backingStoreIdentity = _backingStoreIdentity;
+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithIdentifier:(NSFileProviderDomainIdentifier)identifier displayName:(NSString *)displayName {
    return [self initWithIdentifier:identifier displayName:displayName
      pathRelativeToDocumentStorage:sanitizeDomainComponent(identifier)];
}

- (instancetype)initWithIdentifier:(NSFileProviderDomainIdentifier)identifier
                       displayName:(NSString *)displayName
     pathRelativeToDocumentStorage:(NSString *)pathRelativeToDocumentStorage {
    if ((self = [super init])) {
        _identifier = [identifier copy] ?: [@"default" copy];
        _displayName = [displayName copy] ?: [_identifier copy];
        _pathRelativeToDocumentStorage = [(pathRelativeToDocumentStorage.length ? pathRelativeToDocumentStorage : sanitizeDomainComponent(_identifier)) copy];
        _userEnabled = YES;
        _disconnected = NO;
        _hidden = NO;
        _backingStoreIdentity = [[_identifier dataUsingEncoding:NSUTF8StringEncoding] copy];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    NSFileProviderDomainIdentifier ident = [coder decodeObjectOfClass:NSString.class forKey:@"identifier"] ?: @"default";
    NSString *name = [coder decodeObjectOfClass:NSString.class forKey:@"displayName"] ?: ident;
    NSString *rel = [coder decodeObjectOfClass:NSString.class forKey:@"pathRelativeToDocumentStorage"] ?: sanitizeDomainComponent(ident);
    if ((self = [self initWithIdentifier:ident displayName:name pathRelativeToDocumentStorage:rel])) {
        _disconnected = [coder decodeBoolForKey:@"disconnected"];
        _userEnabled = [coder decodeBoolForKey:@"userEnabled"];
        _hidden = [coder decodeBoolForKey:@"hidden"];
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_identifier forKey:@"identifier"];
    [coder encodeObject:_displayName forKey:@"displayName"];
    [coder encodeObject:_pathRelativeToDocumentStorage forKey:@"pathRelativeToDocumentStorage"];
    [coder encodeBool:_disconnected forKey:@"disconnected"];
    [coder encodeBool:_userEnabled forKey:@"userEnabled"];
    [coder encodeBool:_hidden forKey:@"hidden"];
}

- (BOOL)isEqual:(id)other {
    if (self == other) return YES;
    if (![other isKindOfClass:NSFileProviderDomain.class]) return NO;
    return [_identifier isEqualToString:[(NSFileProviderDomain *)other identifier]];
}
- (NSUInteger)hash { return _identifier.hash; }
- (void)dealloc {
    [_identifier release]; [_displayName release]; [_pathRelativeToDocumentStorage release];
    [_backingStoreIdentity release];
    [super dealloc];
}
@end

static dispatch_queue_t fpQueue(void) {
    static dispatch_queue_t q = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ q = dispatch_queue_create("com.mine.fileprovider", DISPATCH_QUEUE_SERIAL); });
    return q;
}

@implementation NSFileProviderManager {
    NSString *_providerIdentifier;
    NSURL *_documentStorageURL;
    NSFileProviderDomain *_domain;
}
@synthesize providerIdentifier = _providerIdentifier, documentStorageURL = _documentStorageURL, domain = _domain;

+ (NSFileProviderManager *)defaultManager {
    static NSFileProviderManager *shared = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"com.mine.fileprovider.default";
        NSString *dir = [fileProviderRootDir() stringByAppendingPathComponent:@"domains/default"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
        shared = [[NSFileProviderManager alloc] initWithProviderID:bundleID storageURL:[NSURL fileURLWithPath:dir isDirectory:YES] domain:nil];
    });
    return shared;
}

+ (nullable instancetype)managerForDomain:(NSFileProviderDomain *)domain {
    if (!domain || !domain.identifier.length) return nil;
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"com.mine.fileprovider";
    NSString *sub = sanitizeDomainComponent(domain.pathRelativeToDocumentStorage ?: domain.identifier);
    NSString *dir = [[fileProviderRootDir() stringByAppendingPathComponent:@"domains"] stringByAppendingPathComponent:sub];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return [[[self alloc] initWithProviderID:bundleID storageURL:[NSURL fileURLWithPath:dir isDirectory:YES] domain:domain] autorelease];
}

- (instancetype)initWithProviderID:(NSString *)providerID storageURL:(NSURL *)storageURL domain:(NSFileProviderDomain *)domain {
    if ((self = [super init])) {
        _providerIdentifier = [providerID copy];
        _documentStorageURL = [storageURL retain];
        _domain = [domain retain];
    }
    return self;
}

+ (void)addDomain:(NSFileProviderDomain *)domain completionHandler:(void (^)(NSError * _Nullable error))completionHandler {
    dispatch_sync(fpQueue(), ^{
        NSError *err = nil;
        if (!domain || !domain.identifier.length) {
            err = fpError(NSFileProviderErrorProviderNotFound, @"Domain identifier is required");
        } else {
            NSString *sub = sanitizeDomainComponent(domain.pathRelativeToDocumentStorage ?: domain.identifier);
            NSString *dir = [[fileProviderRootDir() stringByAppendingPathComponent:@"domains"] stringByAppendingPathComponent:sub];
            [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&err];
            if (!err) {
                sqlite3 *db = openFileProviderDB();
                if (db) {
                    sqlite3_stmt *st = NULL;
                    if (sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO domains (identifier, display_name, rel_path, hidden, user_enabled) VALUES (?, ?, ?, ?, ?);", -1, &st, NULL) == SQLITE_OK) {
                        sqlite3_bind_text(st, 1, domain.identifier.UTF8String, -1, SQLITE_TRANSIENT);
                        sqlite3_bind_text(st, 2, (domain.displayName ?: domain.identifier).UTF8String, -1, SQLITE_TRANSIENT);
                        sqlite3_bind_text(st, 3, sub.UTF8String, -1, SQLITE_TRANSIENT);
                        sqlite3_bind_int(st, 4, domain.hidden ? 1 : 0);
                        sqlite3_bind_int(st, 5, domain.userEnabled ? 1 : 0);
                        sqlite3_step(st);
                        sqlite3_finalize(st);
                    }
                    sqlite3_close(db);
                }
            }
        }
        if (!err) [[NSNotificationCenter defaultCenter] postNotificationName:NSFileProviderDomainDidChange object:domain];
        if (completionHandler) completionHandler(err);
    });
}

+ (void)removeDomain:(NSFileProviderDomain *)domain completionHandler:(void (^)(NSError * _Nullable error))completionHandler {
    dispatch_sync(fpQueue(), ^{
        NSError *err = nil;
        if (!domain || !domain.identifier.length) {
            err = fpError(NSFileProviderErrorNoSuchItem, @"Domain identifier is required");
        } else {
            sqlite3 *db = openFileProviderDB();
            if (db) {
                sqlite3_stmt *st = NULL;
                if (sqlite3_prepare_v2(db, "DELETE FROM domains WHERE identifier = ?;", -1, &st, NULL) == SQLITE_OK) {
                    sqlite3_bind_text(st, 1, domain.identifier.UTF8String, -1, SQLITE_TRANSIENT);
                    sqlite3_step(st);
                    sqlite3_finalize(st);
                }
                sqlite3_close(db);
            }
        }
        if (!err) [[NSNotificationCenter defaultCenter] postNotificationName:NSFileProviderDomainDidChange object:domain];
        if (completionHandler) completionHandler(err);
    });
}

+ (void)removeAllDomainsWithCompletionHandler:(void (^)(NSError * _Nullable error))completionHandler {
    dispatch_sync(fpQueue(), ^{
        sqlite3 *db = openFileProviderDB();
        if (db) {
            sqlite3_exec(db, "DELETE FROM domains;", NULL, NULL, NULL);
            sqlite3_close(db);
        }
        [[NSNotificationCenter defaultCenter] postNotificationName:NSFileProviderDomainDidChange object:nil];
        if (completionHandler) completionHandler(nil);
    });
}

+ (void)getDomainsWithCompletionHandler:(void (^)(NSArray<NSFileProviderDomain *> *domains, NSError * _Nullable error))completionHandler {
    dispatch_sync(fpQueue(), ^{
        NSMutableArray<NSFileProviderDomain *> *list = [NSMutableArray array];
        sqlite3 *db = openFileProviderDB();
        if (db) {
            sqlite3_stmt *st = NULL;
            if (sqlite3_prepare_v2(db, "SELECT identifier, display_name, rel_path, hidden, user_enabled FROM domains ORDER BY identifier;", -1, &st, NULL) == SQLITE_OK) {
                while (sqlite3_step(st) == SQLITE_ROW) {
                    const char *idS = (const char *)sqlite3_column_text(st, 0);
                    const char *dnS = (const char *)sqlite3_column_text(st, 1);
                    const char *rpS = (const char *)sqlite3_column_text(st, 2);
                    if (!idS) continue;
                    NSFileProviderDomain *d = [[[NSFileProviderDomain alloc]
                        initWithIdentifier:[NSString stringWithUTF8String:idS]
                               displayName:dnS ? [NSString stringWithUTF8String:dnS] : [NSString stringWithUTF8String:idS]
             pathRelativeToDocumentStorage:rpS ? [NSString stringWithUTF8String:rpS] : sanitizeDomainComponent([NSString stringWithUTF8String:idS])] autorelease];
                    d.hidden = sqlite3_column_int(st, 3) != 0;
                    d.userEnabled = sqlite3_column_int(st, 4) != 0;
                    [list addObject:d];
                }
                sqlite3_finalize(st);
            }
            sqlite3_close(db);
        }
        if (completionHandler) completionHandler([[list copy] autorelease], nil);
    });
}

+ (void)getIdentifierForUserVisibleFileAtURL:(NSURL *)url
                           completionHandler:(void (^)(NSFileProviderItemIdentifier _Nullable itemIdentifier,
                                                       NSFileProviderDomainIdentifier _Nullable domainIdentifier,
                                                       NSError * _Nullable error))completionHandler {
    if (!url || !url.isFileURL) {
        if (completionHandler) completionHandler(nil, nil, fpError(NSFileProviderErrorNoSuchItem, @"URL must be a file URL"));
        return;
    }
    NSString *std = url.path.stringByStandardizingPath;
    [self getDomainsWithCompletionHandler:^(NSArray<NSFileProviderDomain *> *domains, NSError *err) {
        if (err) { if (completionHandler) completionHandler(nil, nil, err); return; }
        for (NSFileProviderDomain *d in domains) {
            NSFileProviderManager *mgr = [NSFileProviderManager managerForDomain:d];
            NSString *root = mgr.documentStorageURL.path.stringByStandardizingPath;
            if ([std isEqualToString:root]) {
                if (completionHandler) completionHandler(NSFileProviderRootContainerItemIdentifier, d.identifier, nil);
                return;
            }
            NSString *prefix = [root stringByAppendingString:@"/"];
            if ([std hasPrefix:prefix]) {
                NSString *rel = [std substringFromIndex:prefix.length];
                if (completionHandler) completionHandler(rel, d.identifier, nil);
                return;
            }
        }
        if (completionHandler) completionHandler(nil, nil, fpError(NSFileProviderErrorNoSuchItem, @"File does not belong to any registered domain"));
    }];
}

- (void)signalEnumeratorForContainerItemIdentifier:(NSFileProviderItemIdentifier)containerItemIdentifier
                                 completionHandler:(void (^)(NSError * _Nullable error))completion {
    dispatch_sync(fpQueue(), ^{
        if (_domain.identifier.length) {
            sqlite3 *db = openFileProviderDB();
            if (db) {
                sqlite3_stmt *st = NULL;
                if (sqlite3_prepare_v2(db, "UPDATE domains SET signal_seq = signal_seq + 1 WHERE identifier = ?;", -1, &st, NULL) == SQLITE_OK) {
                    sqlite3_bind_text(st, 1, _domain.identifier.UTF8String, -1, SQLITE_TRANSIENT);
                    sqlite3_step(st);
                    sqlite3_finalize(st);
                }
                sqlite3_close(db);
            }
        }
        NSDictionary *info = containerItemIdentifier ? @{@"containerItemIdentifier": containerItemIdentifier} : @{};
        [[NSNotificationCenter defaultCenter] postNotificationName:@"NSFileProviderEnumeratorDidSignal" object:self userInfo:info];
        if (completion) completion(nil);
    });
}

- (void)getUserVisibleURLForItemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
                         completionHandler:(void (^)(NSURL * _Nullable userVisibleFile, NSError * _Nullable error))completionHandler {
    if (!itemIdentifier.length || [itemIdentifier isEqualToString:NSFileProviderRootContainerItemIdentifier]) {
        if (completionHandler) completionHandler(_documentStorageURL, nil);
        return;
    }
    if ([itemIdentifier containsString:@".."]) {
        if (completionHandler) completionHandler(nil, fpError(NSFileProviderErrorNoSuchItem, @"Invalid item identifier"));
        return;
    }
    NSURL *target = [_documentStorageURL URLByAppendingPathComponent:itemIdentifier];
    if (completionHandler) completionHandler(target, nil);
}

- (nullable NSURL *)temporaryDirectoryURLWithError:(NSError **)error {
    NSString *tmp = [fileProviderRootDir() stringByAppendingPathComponent:@"tmp"];
    if (![[NSFileManager defaultManager] createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:error])
        return nil;
    return [NSURL fileURLWithPath:tmp isDirectory:YES];
}

- (void)evictItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
              completionHandler:(void (^)(NSError * _Nullable error))completionHandler {
    if (!itemIdentifier.length || [itemIdentifier isEqualToString:NSFileProviderRootContainerItemIdentifier]) {
        if (completionHandler) completionHandler(fpError(NSFileProviderErrorNonEvictable, @"Cannot evict root container"));
        return;
    }
    NSURL *target = [_documentStorageURL URLByAppendingPathComponent:itemIdentifier];
    if (![[NSFileManager defaultManager] fileExistsAtPath:target.path]) {
        if (completionHandler) completionHandler(fpError(NSFileProviderErrorNoSuchItem, @"Item not found"));
        return;
    }
    if (completionHandler) completionHandler(nil);
}

- (NSArray<id<NSFileProviderItem>> *)enumeratedItemsInContainer:(NSFileProviderItemIdentifier)containerItemIdentifier
                                                          error:(NSError **)error {
    NSURL *dir = (!containerItemIdentifier.length || [containerItemIdentifier isEqualToString:NSFileProviderRootContainerItemIdentifier])
        ? _documentStorageURL : [_documentStorageURL URLByAppendingPathComponent:containerItemIdentifier];
    NSArray<NSString *> *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir.path error:error];
    if (!entries) return @[];
    NSMutableArray<id<NSFileProviderItem>> *items = [NSMutableArray arrayWithCapacity:entries.count];
    for (NSString *entry in entries) {
        NSURL *child = [dir URLByAppendingPathComponent:entry];
        MineFileProviderFSItem *item = [[[MineFileProviderFSItem alloc] initWithURL:child rootURL:_documentStorageURL] autorelease];
        if (item) [items addObject:item];
    }
    return items;
}

- (void)dealloc {
    [_providerIdentifier release]; [_documentStorageURL release]; [_domain release];
    [super dealloc];
}
@end

@implementation NSFileProviderExtension {
    NSFileProviderDomain *_domain;
}
@synthesize domain = _domain;

- (nullable NSURL *)URLForItemWithPersistentIdentifier:(NSFileProviderItemIdentifier)identifier {
    NSFileProviderManager *mgr = _domain ? [NSFileProviderManager managerForDomain:_domain] : [NSFileProviderManager defaultManager];
    if (!identifier.length || [identifier isEqualToString:NSFileProviderRootContainerItemIdentifier])
        return mgr.documentStorageURL;
    return [mgr.documentStorageURL URLByAppendingPathComponent:identifier];
}

- (nullable NSFileProviderItemIdentifier)persistentIdentifierForItemAtURL:(NSURL *)url {
    if (!url || !url.isFileURL) return nil;
    NSFileProviderManager *mgr = _domain ? [NSFileProviderManager managerForDomain:_domain] : [NSFileProviderManager defaultManager];
    NSString *root = mgr.documentStorageURL.path.stringByStandardizingPath;
    NSString *path = url.path.stringByStandardizingPath;
    if ([path isEqualToString:root]) return NSFileProviderRootContainerItemIdentifier;
    NSString *prefix = [root stringByAppendingString:@"/"];
    if ([path hasPrefix:prefix]) return [path substringFromIndex:prefix.length];
    return nil;
}

- (nullable id<NSFileProviderItem>)itemForIdentifier:(NSFileProviderItemIdentifier)identifier error:(NSError **)error {
    NSURL *url = [self URLForItemWithPersistentIdentifier:identifier];
    if (!url || ![[NSFileManager defaultManager] fileExistsAtPath:url.path]) {
        if (error) *error = fpError(NSFileProviderErrorNoSuchItem, @"FileProvider item does not exist");
        return nil;
    }
    NSFileProviderManager *mgr = _domain ? [NSFileProviderManager managerForDomain:_domain] : [NSFileProviderManager defaultManager];
    return [[[MineFileProviderFSItem alloc] initWithURL:url rootURL:mgr.documentStorageURL] autorelease];
}

- (void)dealloc { [_domain release]; [super dealloc]; }
@end
