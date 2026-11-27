/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineFileVersionPresenter.h"
#import <Foundation/NSFileVersion.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSPropertyList.h>
#import <Foundation/NSSortDescriptor.h>
#import <Foundation/NSUUID.h>
#include <CommonCrypto/CommonDigest.h>
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *versionFilePath(NSURL *url) {
    if (!url.isFileURL || (url.host.length && ![url.host.lowercaseString isEqual:@"localhost"])) return nil;
    return url.path.stringByResolvingSymlinksInPath;
}

static BOOL versionError(NSError **error, NSString *path, int code) {
    if (error) mineFileError(error,path,code,YES);
    return NO;
}

static BOOL versionDirectory(NSString *path, BOOL create, NSError **error) {
    const char *bytes = path.fileSystemRepresentation;
    if (!bytes) return versionError(error,path,EINVAL);
    if (create && mkdir(bytes,0700) && errno != EEXIST) return versionError(error,path,errno);
    struct stat information;
    if (lstat(bytes,&information)) return versionError(error,path,errno);
    if (!S_ISDIR(information.st_mode) || information.st_uid != geteuid() || (information.st_mode & 0077))
        return versionError(error,path,EACCES);
    return YES;
}

static NSString *documentStore(NSString *path, BOOL create, NSError **error) {
    if (!path) return nil;
    NSString *support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory,NSUserDomainMask,YES).firstObject;
    if (create && ![NSFileManager.defaultManager createDirectoryAtPath:support withIntermediateDirectories:YES
                                                            attributes:nil error:error]) return nil;
    NSString *store = [support stringByAppendingPathComponent:@"FileVersions"];
    if (!versionDirectory(store,create,error)) return nil;
    NSData *bytes = [path dataUsingEncoding:NSUTF8StringEncoding];
    if (!bytes.length || bytes.length > UINT32_MAX) return nil;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    if (!CC_SHA256(bytes.bytes,(CC_LONG)bytes.length,digest)) return nil;
    static const char hex[] = "0123456789abcdef";
    char key[2 * CC_SHA256_DIGEST_LENGTH + 1];
    for (unsigned i=0; i<sizeof(digest); ++i) { key[2*i]=hex[digest[i] >> 4]; key[2*i+1]=hex[digest[i] & 15]; }
    key[2 * CC_SHA256_DIGEST_LENGTH]='\0';
    NSString *directory = [store stringByAppendingPathComponent:[NSString stringWithUTF8String:key]];
    return versionDirectory(directory,create,error) ? directory : nil;
}

static NSURL *newVersionDirectory(NSString *parent, NSError **error) {
    NSString *pattern = [parent stringByAppendingPathComponent:@".mine-version-XXXXXX"];
    const char *bytes = pattern.fileSystemRepresentation;
    char *storage = bytes ? strdup(bytes) : NULL;
    if (!storage) { versionError(error,parent,bytes ? ENOMEM : EINVAL); return nil; }
    NSString *path = mkdtemp(storage) ? [NSString stringWithUTF8String:storage] : nil;
    if (!path) versionError(error,parent,errno);
    free(storage);
    return path ? [NSURL fileURLWithPath:path isDirectory:YES] : nil;
}

static NSString *versionMetadataPath(NSURL *directory) {
    return [directory.path stringByAppendingPathComponent:@"Info.plist"];
}

static NSDictionary *readVersionMetadata(NSURL *directory) {
    NSData *data = [NSData dataWithContentsOfFile:versionMetadataPath(directory)];
    NSDictionary *fields = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:NULL error:NULL];
    return [fields isKindOfClass:NSDictionary.class] ? fields : nil;
}

static BOOL writeVersionMetadata(NSDictionary *fields, NSURL *directory, NSError **error) {
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:fields format:NSPropertyListBinaryFormat_v1_0 options:0 error:error];
    return data && [data writeToFile:versionMetadataPath(directory) options:NSDataWritingAtomic error:error];
}

static NSDate *versionModificationDate(struct stat information) {
    return [NSDate dateWithTimeIntervalSince1970:information.st_mtime + information.st_mtimespec.tv_nsec * 1e-9];
}

static NSString *canonicalIdentifier(id identifier) {
    if (![identifier isKindOfClass:NSString.class]) return nil;
    NSUUID *uuid = [[[NSUUID alloc] initWithUUIDString:identifier] autorelease];
    return [uuid.UUIDString isEqual:identifier] ? identifier : nil;
}

@interface NSFileVersion ()
- (instancetype)mineInitWithURL:(NSURL *)url directory:(NSURL *)directory fields:(NSDictionary *)fields;
+ (NSFileVersion *)mineVersionAtDirectory:(NSString *)directory document:(NSString *)document;
@end

@implementation NSFileVersion {
    NSURL *_contents, *_directory;
    NSDictionary *_fields;
}
- (instancetype)mineInitWithURL:(NSURL *)url directory:(NSURL *)directory fields:(NSDictionary *)fields {
    if ((self = [super init])) { _contents = [url copy]; _directory = [directory copy]; _fields = [fields copy]; }
    return self;
}
+ (NSFileVersion *)currentVersionOfItemAtURL:(NSURL *)url {
    NSString *path = versionFilePath(url);
    struct stat information;
    if (!path || stat(path.fileSystemRepresentation,&information) ||
        (!S_ISREG(information.st_mode) && !S_ISDIR(information.st_mode))) return nil;
    NSString *identifier = [NSString stringWithFormat:@"current:%u:%llu:%lld:%ld:%lld",(unsigned)information.st_dev,
        (unsigned long long)information.st_ino,(long long)information.st_ctime,information.st_ctimespec.tv_nsec,
        (long long)information.st_size];
    NSDictionary *fields = @{@"identifier":identifier,@"document":path,@"name":url.lastPathComponent ?: @"",
        @"date":versionModificationDate(information),@"mode":@(information.st_mode & 0777)};
    return [[[self alloc] mineInitWithURL:[NSURL fileURLWithPath:path isDirectory:S_ISDIR(information.st_mode)]
                                directory:nil fields:fields] autorelease];
}
+ (NSFileVersion *)mineVersionAtDirectory:(NSString *)directory document:(NSString *)document {
    if (!versionDirectory(directory,NO,NULL)) return nil;
    NSURL *location = [NSURL fileURLWithPath:directory isDirectory:YES];
    NSDictionary *fields = readVersionMetadata(location);
    if (![fields[@"identifier"] isEqual:location.lastPathComponent] || ![fields[@"document"] isEqual:document]) return nil;
    NSString *path = [directory stringByAppendingPathComponent:@"Contents"];
    struct stat information;
    if (lstat(path.fileSystemRepresentation,&information) || (!S_ISREG(information.st_mode) && !S_ISDIR(information.st_mode)))
        return nil;
    return [[[self alloc] mineInitWithURL:[NSURL fileURLWithPath:path isDirectory:S_ISDIR(information.st_mode)]
                                directory:location fields:fields] autorelease];
}
+ (NSArray *)otherVersionsOfItemAtURL:(NSURL *)url {
    if (![self currentVersionOfItemAtURL:url]) return nil;
    NSString *path = versionFilePath(url), *store = documentStore(path,NO,NULL);
    if (!store) return @[];
    NSMutableArray *versions = [NSMutableArray array];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:store error:NULL]) {
        if (!canonicalIdentifier(name)) continue;
        NSFileVersion *version = [self mineVersionAtDirectory:[store stringByAppendingPathComponent:name] document:path];
        if (version) [versions addObject:version];
    }
    return [versions sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"modificationDate" ascending:NO]]];
}
+ (NSArray *)unresolvedConflictVersionsOfItemAtURL:(NSURL *)url {
    return [self currentVersionOfItemAtURL:url] ? @[] : nil;
}
+ (void)getNonlocalVersionsOfItemAtURL:(NSURL *)url
                    completionHandler:(void (^)(NSArray<NSFileVersion *> *, NSError *))completion {
    if (!completion) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0), ^{
        @autoreleasepool {
            NSError *error = nil;
            BOOL exists = [self currentVersionOfItemAtURL:url] != nil;
            if (!exists) mineFileError(&error,url.path,ENOENT,NO);
            completion(exists ? @[] : nil,error);
        }
    });
}
+ (NSFileVersion *)versionOfItemAtURL:(NSURL *)url forPersistentIdentifier:(id)identifier {
    NSFileVersion *current = [self currentVersionOfItemAtURL:url];
    if (!current) return nil;
    if ([(id)current.persistentIdentifier isEqual:identifier]) return current;
    NSString *name = canonicalIdentifier(identifier), *path = versionFilePath(url);
    NSString *store = name ? documentStore(path,NO,NULL) : nil;
    return store ? [self mineVersionAtDirectory:[store stringByAppendingPathComponent:name] document:path] : nil;
}
+ (NSURL *)temporaryDirectoryURLForNewVersionOfItemAtURL:(NSURL *)url {
    NSString *directory = documentStore(versionFilePath(url),YES,NULL);
    return directory ? newVersionDirectory(directory,NULL) : nil;
}
+ (NSFileVersion *)addVersionOfItemAtURL:(NSURL *)url withContentsOfURL:(NSURL *)source
                                options:(NSFileVersionAddingOptions)options error:(NSError **)error {
    NSString *document = versionFilePath(url), *sourcePath = versionFilePath(source);
    if (!document || !sourcePath || (options & ~NSFileVersionAddingByMoving)) {
        versionError(error,url.path,EINVAL);
        return nil;
    }
    struct stat info;
    if (lstat(sourcePath.fileSystemRepresentation,&info)) { versionError(error,sourcePath,errno); return nil; }
    if (!S_ISREG(info.st_mode) && !S_ISDIR(info.st_mode)) { versionError(error,sourcePath,ENOTSUP); return nil; }
    NSString *store = documentStore(document,YES,error);
    NSURL *stage = store ? newVersionDirectory(store,error) : nil;
    if (!stage) return nil;
    NSString *identifier = NSUUID.UUID.UUIDString;
    NSString *destination = [store stringByAppendingPathComponent:identifier];
    NSString *copy = [stage.path stringByAppendingPathComponent:@"Contents"];
    NSDictionary *fields = @{@"identifier":identifier,@"document":document,@"name":url.lastPathComponent ?: @"",
        @"date":versionModificationDate(info),@"mode":@(info.st_mode & 0777),
        @"computer":NSProcessInfo.processInfo.hostName ?: @""};
    NSFileManager *manager = NSFileManager.defaultManager;
    if (![manager copyItemAtPath:sourcePath toPath:copy error:error] || !writeVersionMetadata(fields,stage,error)) {
        [manager removeItemAtURL:stage error:NULL];
        return nil;
    }
    if (renamex_np(stage.fileSystemRepresentation,destination.fileSystemRepresentation,RENAME_EXCL)) {
        versionError(error,destination,errno);
        [manager removeItemAtURL:stage error:NULL];
        return nil;
    }
    if ((options & NSFileVersionAddingByMoving) && ![sourcePath isEqual:document])
        [manager removeItemAtPath:sourcePath error:NULL];
    NSFileVersion *version = [self mineVersionAtDirectory:destination document:document];
    if (version) mineNotifyFileVersionChange(document, fields, YES);
    return version;
}
+ (BOOL)removeOtherVersionsOfItemAtURL:(NSURL *)url error:(NSError **)error {
    NSArray *versions = [self otherVersionsOfItemAtURL:url];
    if (!versions) return versionError(error,url.path,ENOENT);
    for (NSFileVersion *version in versions) if (![version removeAndReturnError:error]) return NO;
    return YES;
}
- (NSURL *)URL { return self.hasLocalContents ? _contents : nil; }
- (NSString *)localizedName { return _fields[@"name"]; }
- (NSString *)localizedNameOfSavingComputer { return _fields[@"computer"]; }
- (NSDate *)modificationDate { return _fields[@"date"]; }
- (id<NSCoding>)persistentIdentifier { return _fields[@"identifier"]; }
- (NSPersonNameComponents *)originatorNameComponents { return nil; }
- (BOOL)isConflict { return NO; }
- (BOOL)isResolved { return YES; }
- (void)setResolved:(BOOL)resolved {
    if (!resolved) mineRaise(NSInvalidArgumentException,@"A resolved file version cannot become unresolved");
}
- (BOOL)isDiscardable { return _directory && [readVersionMetadata(_directory)[@"discardable"] boolValue]; }
- (void)setDiscardable:(BOOL)discardable {
    if (!_directory || (!discardable && self.isDiscardable))
        mineRaise(NSInvalidArgumentException,@"Cannot change this file version's discardable state");
    if (!discardable) return;
    NSMutableDictionary *fields = [[readVersionMetadata(_directory) mutableCopy] autorelease];
    if (fields) { fields[@"discardable"] = @YES; writeVersionMetadata(fields,_directory,NULL); }
}
- (BOOL)hasLocalContents {
    struct stat information;
    return _contents && !lstat(_contents.fileSystemRepresentation,&information) &&
           (S_ISREG(information.st_mode) || S_ISDIR(information.st_mode));
}
- (BOOL)hasThumbnail { return NO; }
- (NSUInteger)hash { return [_fields[@"document"] hash] ^ [_fields[@"identifier"] hash]; }
- (BOOL)isEqual:(id)object {
    if (self == object) return YES;
    if (![object isKindOfClass:NSFileVersion.class]) return NO;
    NSFileVersion *other = object;
    return [_fields[@"document"] isEqual:other->_fields[@"document"]] &&
           [(id)self.persistentIdentifier isEqual:other.persistentIdentifier];
}
- (NSURL *)replaceItemAtURL:(NSURL *)url options:(NSFileVersionReplacingOptions)options error:(NSError **)error {
    NSString *destination = versionFilePath(url);
    NSURL *source = self.URL;
    BOOL moving = options & NSFileVersionReplacingByMoving;
    if (!destination || !source || (options & ~NSFileVersionReplacingByMoving) || (moving && !_directory)) {
        versionError(error,url.path,source ? EINVAL : ENOENT);
        return nil;
    }
    if ([source.path isEqual:destination]) return url;
    NSURL *stage = newVersionDirectory(destination.stringByDeletingLastPathComponent,error);
    if (!stage) return nil;
    NSString *copy = [stage.path stringByAppendingPathComponent:@"Contents"];
    NSFileManager *manager = NSFileManager.defaultManager;
    BOOL success = [manager copyItemAtPath:source.path toPath:copy error:error];
    if (success) {
        const char *target = destination.fileSystemRepresentation, *staged = copy.fileSystemRepresentation;
        struct stat info;
        int status;
        if (!lstat(target,&info) && S_ISDIR(info.st_mode)) status = renamex_np(staged,target,RENAME_SWAP);
        else status = rename(staged,target);
        if (status) success = versionError(error,destination,errno);
    }
    [manager removeItemAtURL:stage error:NULL];
    if (success && moving) success = [self removeAndReturnError:error];
    return success ? url : nil;
}
- (BOOL)removeAndReturnError:(NSError **)error {
    if (!_directory) {
        // A presenter may receive a historical version whose snapshot is gone.
        if (!_contents) return versionError(error, _fields[@"document"], ENOENT);
        mineRaise(NSInvalidArgumentException,@"The current file version cannot be removed");
    }
    if (![NSFileManager.defaultManager removeItemAtURL:_directory error:error]) return NO;
    mineNotifyFileVersionChange(_fields[@"document"], _fields, NO);
    return YES;
}
- (void)dealloc { [_contents release]; [_directory release]; [_fields release]; [super dealloc]; }
@end

NSFileVersion *mineFileVersionFromPresenterRecord(NSString *document, NSDictionary *metadata, BOOL gained) {
    if (![metadata isKindOfClass:NSDictionary.class] || ![metadata[@"document"] isEqual:document]) return nil;
    NSString *identifier = canonicalIdentifier(metadata[@"identifier"]);
    if (!identifier || ![metadata[@"name"] isKindOfClass:NSString.class] ||
        ![metadata[@"date"] isKindOfClass:NSDate.class]) return nil;
    if (gained) {
        NSString *store = documentStore(document, NO, NULL);
        NSFileVersion *local = store ? [NSFileVersion mineVersionAtDirectory:
            [store stringByAppendingPathComponent:identifier] document:document] : nil;
        if (local) return local;
    }
    // A version can be removed before its observer runs. Retain its identity
    // and display metadata even when its snapshot can no longer be opened.
    NSMutableDictionary *fields = [NSMutableDictionary dictionaryWithDictionary:@{
        @"identifier":identifier, @"document":document, @"name":metadata[@"name"], @"date":metadata[@"date"]}];
    if ([metadata[@"computer"] isKindOfClass:NSString.class]) fields[@"computer"] = metadata[@"computer"];
    return [[[NSFileVersion alloc] mineInitWithURL:nil directory:nil fields:fields] autorelease];
}
