/* SPDX-License-Identifier: MIT */
#import "MineBackgroundAssets.h"
#include <dispatch/dispatch.h>
#include <errno.h>
#include <fcntl.h>
#include <mine/http_abi.h>
#include <stdio.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

typedef void (^CatalogAction)(void);

static int lockFile(NSString *path, NSDate *deadline) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return -1;
    int status;
    do {
        status = flock(fd, LOCK_EX | (deadline ? LOCK_NB : 0));
        if (!status) return fd;
        if (errno == EINTR) continue;
        if (errno != EWOULDBLOCK || !deadline || [deadline timeIntervalSinceNow] <= 0) break;
        usleep(10000);
    } while (YES);
    int failure = errno;
    close(fd);
    errno = failure;
    return -1;
}

static NSString *catalogRoot(void) {
    NSDictionary *environment = NSProcessInfo.processInfo.environment;
    NSString *base = environment[@"XDG_STATE_HOME"];
    if (![base hasPrefix:@"/"]) base = [NSHomeDirectory() stringByAppendingPathComponent:@".local/state"];
    NSString *application = NSBundle.mainBundle.bundleIdentifier;
    if (!application.length) application = [NSProcessInfo.processInfo.arguments.firstObject lastPathComponent];
    NSString *key = mineAssetPathKey(application);
    return key ? [[base stringByAppendingPathComponent:@"mine/background-assets"]
        stringByAppendingPathComponent:key] : nil;
}

static BOOL makePrivateDirectory(NSString *path, NSError **error) {
    if (![NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES
        attributes:@{NSFilePosixPermissions: @0700} error:error]) return NO;
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info)) {
        if (error) *error = mineAssetFilesystemError();
        return NO;
    }
    if (S_ISDIR(info.st_mode) && info.st_uid == geteuid() && !(info.st_mode & 077)) return YES;
    if (error) *error = mineAssetError(BAErrorCodeCallerConnectionInvalid,
        @"The asset storage directory must be private and owned by the current user.", nil);
    return NO;
}

static BOOL isFile(NSString *path) {
    return access(path.fileSystemRepresentation, F_OK) == 0;
}

static NSError *cancelledError(void) {
    return [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorCancelled userInfo:nil];
}

@interface BADownloadManager ()
- (void)mineStartWorker;
@end

@implementation BADownloadManager {
    NSString *_root;
    BOOL _ownsCatalog, _workerScheduled;
    NSMutableDictionary *_submitted;
    NSMutableSet *_paused;
    __weak id<BADownloadManagerDelegate> _delegate;
    NSString *_activeKey;
    uintptr_t _activeHandle;
}
+ (BADownloadManager *)sharedManager {
    static BADownloadManager *manager;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ manager = [[self alloc] init]; });
    return manager;
}
- (instancetype)init {
    if ((self = [super init])) {
        _root = [catalogRoot() copy];
        _submitted = [NSMutableDictionary new];
        _paused = [NSMutableSet new];
    }
    return self;
}
- (NSString *)fileForKey:(NSString *)key suffix:(NSString *)suffix {
    return [[_root stringByAppendingPathComponent:key] stringByAppendingPathExtension:suffix];
}
- (BOOL)withCatalogBefore:(NSDate *)date error:(NSError **)error perform:(CatalogAction)action {
    if (error) *error = nil;
    @synchronized(self) {
        if (_ownsCatalog) { action(); return YES; }
        if (!_root || !makePrivateDirectory(_root, error)) return NO;
        int fd = lockFile([_root stringByAppendingPathComponent:@"catalog.lock"], date);
        if (fd < 0) {
            if (error) *error = mineAssetError(BAErrorCodeCallerConnectionInvalid,
                @"Could not acquire exclusive access to the asset registry.", mineAssetFilesystemError());
            return NO;
        }
        _ownsCatalog = YES;
        @try { action(); }
        @finally { _ownsCatalog = NO; close(fd); }
    }
    return YES;
}
- (id<BADownloadManagerDelegate>)delegate {
    @synchronized(self) { return [[_delegate retain] autorelease]; }
}
- (void)setDelegate:(id<BADownloadManagerDelegate>)delegate {
    @synchronized(self) {
        _delegate = delegate;
        if (delegate) [self mineStartWorker];
    }
}
- (NSDictionary *)recordForKey:(NSString *)key {
    return mineAssetReadPlist([self fileForKey:key suffix:@"plist"]);
}
- (NSArray<NSString *> *)recordKeys:(NSError **)error {
    NSArray *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:_root error:error];
    if (!names) return nil;
    NSMutableArray *keys = [NSMutableArray array];
    for (NSString *name in names)
        if ([name.pathExtension isEqualToString:@"plist"] && name.length == 70)
            [keys addObject:name.stringByDeletingPathExtension];
    return keys;
}

- (BOOL)submitDownload:(BADownload *)download foreground:(BOOL)foreground error:(NSError **)error {
    BAURLDownload *asset = (BAURLDownload *)download;
    if (![asset isKindOfClass:BAURLDownload.class] || !mineAssetIsHTTPS(asset.mineRequest.URL) ||
        !asset.identifier.length || !asset.mineApplicationGroup.length || asset.mineFileSize > INT64_MAX ||
        [asset.mineRequest valueForHTTPHeaderField:@"Range"] ||
        [asset.mineRequest valueForHTTPHeaderField:@"If-Range"]) {
        if (error) *error = mineAssetError(BAErrorCodeDownloadInvalid,
            @"An asset needs an identifier, an HTTPS request and an application group.", nil);
        return NO;
    }
    NSString *key = mineAssetPathKey(asset.identifier);
    if (!key) {
        if (error) *error = mineAssetError(BAErrorCodeDownloadInvalid, @"The asset identifier is invalid.", nil);
        return NO;
    }
    __block NSError *failure = nil;
    BOOL locked = [self withCatalogBefore:nil error:error perform:^{
        NSDictionary *prior = [self recordForKey:key];
        if (prior && (!foreground || ![prior[@"unique"] isEqual:asset.uniqueIdentifier] ||
            [prior[@"state"] integerValue] != BADownloadStateWaiting ||
            isFile([self fileForKey:key suffix:@"cancel"]))) {
            failure = mineAssetError(BAErrorCodeDownloadAlreadyScheduled,
                @"This asset identifier is already in the download queue.", nil);
            return;
        }
        NSMutableDictionary *record = [[(prior ?: asset.mineRecord) mutableCopy] autorelease];
        record[@"state"] = @(BADownloadStateWaiting);
        record[@"foreground"] = @(foreground);
        if (!mineAssetWritePlist(record, [self fileForKey:key suffix:@"plist"], &failure)) return;
        _submitted[key] = asset;
        [_paused removeObject:key];
        // Another process may hold the same asset's lease already.
        if (!prior) [asset mineSetState:BADownloadStateWaiting];
        [self mineStartWorker];
    }];
    if (locked && error) *error = failure;
    return locked && !failure;
}
- (BOOL)scheduleDownload:(BADownload *)download error:(NSError **)error {
    return [self submitDownload:download foreground:NO error:error];
}
- (BOOL)startForegroundDownload:(BADownload *)download error:(NSError **)error {
    return [self submitDownload:download foreground:YES error:error];
}
- (BOOL)cancelDownload:(BADownload *)download error:(NSError **)error {
    NSString *key = mineAssetPathKey(download.identifier);
    if (!key) {
        if (error) *error = mineAssetError(BAErrorCodeDownloadNotScheduled, @"The download has no scheduled identifier.", nil);
        return NO;
    }
    __block NSError *failure = nil;
    BOOL locked = [self withCatalogBefore:nil error:error perform:^{
        NSDictionary *record = [self recordForKey:key];
        if (!record || ![record[@"unique"] isEqual:download.uniqueIdentifier] ||
            [record[@"state"] integerValue] != BADownloadStateWaiting) {
            failure = mineAssetError(BAErrorCodeDownloadNotScheduled, @"The download is not queued.", nil);
            return;
        }
        NSString *marker = [self fileForKey:key suffix:@"cancel"];
        int fd = open(marker.fileSystemRepresentation, O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
        if (fd < 0) { failure = mineAssetFilesystemError(); return; }
        close(fd);
        if ([_activeKey isEqual:key] && _activeHandle) mine_http_cancel(_activeHandle);
        [_paused removeObject:key];
        [self mineStartWorker];
    }];
    if (locked && error) *error = failure;
    return locked && !failure;
}

- (NSArray<BADownload *> *)fetchCurrentDownloads:(NSError **)error {
    __block NSError *failure = nil;
    __block NSMutableArray *downloads = nil;
    BOOL locked = [self withCatalogBefore:nil error:error perform:^{
        NSArray *keys = [self recordKeys:&failure];
        if (!keys) return;
        downloads = [NSMutableArray array];
        for (NSString *key in keys) {
            BAURLDownload *item = [BAURLDownload mineDownloadWithRecord:[self recordForKey:key]];
            if (item.state != BADownloadStateWaiting || isFile([self fileForKey:key suffix:@"cancel"]))
                continue;
            int lease = lockFile([self fileForKey:key suffix:@"lock"], NSDate.distantPast);
            if (lease >= 0) close(lease);
            else if (errno == EWOULDBLOCK) [item mineSetState:BADownloadStateDownloading];
            [downloads addObject:item];
        }
    }];
    if (locked && error) *error = failure;
    return downloads;
}
- (void)fetchCurrentDownloadsWithCompletionHandler:(void (^)(NSArray<BADownload *> *, NSError *))reply {
    if (!reply) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            NSArray *downloads = [self fetchCurrentDownloads:&error];
            reply(downloads ?: @[], error);
        }
    });
}
- (void)performWithExclusiveControl:(void (^)(BOOL, NSError *))handler {
    [self performWithExclusiveControlBeforeDate:NSDate.distantPast performHandler:handler];
}
- (void)performWithExclusiveControlBeforeDate:(NSDate *)date
    performHandler:(void (^)(BOOL, NSError *))handler {
    if (!handler) return;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            if (![self withCatalogBefore:date error:&error perform:^{ handler(YES, nil); }]) handler(NO, error);
        }
    });
}

- (NSString *)completedPathForDownload:(BAURLDownload *)asset error:(NSError **)error {
    NSString *group = mineAssetPathKey(asset.mineApplicationGroup);
    if (!group.length) return nil;
    NSString *directory = [[_root stringByAppendingPathComponent:@"completed"] stringByAppendingPathComponent:group];
    if (!makePrivateDirectory(directory, error)) return nil;
    return [[directory stringByAppendingPathComponent:asset.uniqueIdentifier] stringByAppendingPathExtension:@"asset"];
}

- (void)performDownload:(BAURLDownload *)asset key:(NSString *)key {
    NSString *recordPath = [self fileForKey:key suffix:@"plist"];
    NSString *partialPath = [self fileForKey:key suffix:@"part"];
    NSString *resumePath = [self fileForKey:key suffix:@"resume"];
    NSString *cancelPath = [self fileForKey:key suffix:@"cancel"];
    NSDictionary *record = [self recordForKey:key];
    NSError *failure = nil;
    NSString *completed = [self completedPathForDownload:asset error:&failure];
    if ([record[@"state"] integerValue] == BADownloadStateFailed) {
        failure = [NSError errorWithDomain:record[@"errorDomain"] code:[record[@"errorCode"] integerValue]
                                userInfo:@{NSLocalizedDescriptionKey:record[@"errorReason"]}];
    } else if (isFile(cancelPath)) {
        failure = cancelledError();
    } else if (!failure && [record[@"state"] integerValue] == BADownloadStateFinished && !isFile(completed)) {
        failure = mineAssetError(BAErrorCodeDownloadDoesNotExist,
            @"The completed asset file is no longer available.", nil);
    } else if (!failure && !isFile(completed)) {
        uintptr_t handle = mine_http_create();
        if (!handle) {
            failure = mineAssetError(BAErrorCodeDownloadFailedToStart, @"The HTTP transport is unavailable.", nil);
        } else {
            BOOL paused = NO;
            @synchronized(self) { _activeKey = key; _activeHandle = handle; }
            @try {
                [asset mineSetState:BADownloadStateDownloading];
                id<BADownloadManagerDelegate> delegate = self.delegate;
                if ([delegate respondsToSelector:@selector(downloadDidBegin:)])
                    [delegate downloadDidBegin:asset];
                failure = mineTransferAsset(asset, handle, partialPath, resumePath, cancelPath,
                    ^(int64_t bytes, int64_t total, int64_t expected) {
                        id<BADownloadManagerDelegate> progressDelegate = self.delegate;
                        if ([progressDelegate respondsToSelector:@selector(download:didWriteBytes:totalBytesWritten:totalBytesExpectedToWrite:)])
                            [progressDelegate download:asset didWriteBytes:bytes
                                totalBytesWritten:total totalBytesExpectedToWrite:expected];
                    }, &paused);
            } @finally {
                @synchronized(self) { _activeKey = nil; _activeHandle = 0; }
                mine_http_destroy(handle);
            }
            if (paused && !isFile(cancelPath)) {
                @synchronized(self) { [_paused addObject:key]; }
                [asset mineSetState:BADownloadStateWaiting];
                id<BADownloadManagerDelegate> delegate = self.delegate;
                if ([delegate respondsToSelector:@selector(downloadDidPause:)])
                    [delegate downloadDidPause:asset];
                return;
            }
        }
    }

    __block NSError *terminal = failure;
    __block BOOL recorded = NO;
    BOOL finalized = [self withCatalogBefore:nil error:NULL perform:^{
        if (isFile(cancelPath)) terminal = cancelledError();
        if (!terminal && !isFile(completed) &&
            rename(partialPath.fileSystemRepresentation, completed.fileSystemRepresentation))
            terminal = mineAssetFilesystemError();
        [asset mineSetState:terminal ? BADownloadStateFailed : BADownloadStateFinished];
        NSMutableDictionary *result = [[asset.mineRecord mutableCopy] autorelease];
        if (terminal) {
            result[@"errorDomain"] = terminal.domain;
            result[@"errorCode"] = @(terminal.code);
            result[@"errorReason"] = terminal.localizedDescription;
        }
        // Failed or completed transfers no longer need resumable bytes. Free
        // those bytes before publishing the terminal record on a full volume.
        unlink(partialPath.fileSystemRepresentation);
        unlink(resumePath.fileSystemRepresentation);
        recorded = mineAssetWritePlist(result, recordPath, NULL);
        if (recorded) unlink(cancelPath.fileSystemRepresentation);
    }];
    if (!recorded) {
        @synchronized(self) { [_paused addObject:key]; }
        if (!finalized) return;
    }
    id<BADownloadManagerDelegate> delegate = self.delegate;
    if (!delegate) return;
    if (terminal) {
        if ([delegate respondsToSelector:@selector(download:failedWithError:)])
            [delegate download:asset failedWithError:terminal];
    } else if ([delegate respondsToSelector:@selector(download:finishedWithFileURL:)]) {
        [delegate download:asset finishedWithFileURL:[NSURL fileURLWithPath:completed isDirectory:NO]];
    }
    [self withCatalogBefore:nil error:NULL perform:^{
        unlink(recordPath.fileSystemRepresentation);
        unlink(cancelPath.fileSystemRepresentation);
        [_submitted removeObjectForKey:key];
        [_paused removeObject:key];
    }];
}

- (BOOL)mineRunNext {
    __block NSString *chosen = nil;
    __block BAURLDownload *asset = nil;
    __block int lease = -1;
    __block BOOL remotePending = NO;
    BOOL locked = [self withCatalogBefore:nil error:NULL perform:^{
        BOOL hasDelegate = _delegate != nil;
        NSMutableDictionary *records = [NSMutableDictionary dictionary];
        for (NSString *key in [self recordKeys:NULL]) {
            if ([_paused containsObject:key] && !isFile([self fileForKey:key suffix:@"cancel"])) continue;
            NSDictionary *record = [self recordForKey:key];
            if (record && (hasDelegate || [record[@"state"] integerValue] == BADownloadStateWaiting))
                records[key] = record;
        }
        NSArray *keys = [records.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *left, NSString *right) {
            NSDictionary *a = records[left], *b = records[right];
            BOOL foregroundA = [a[@"foreground"] boolValue], foregroundB = [b[@"foreground"] boolValue];
            if (foregroundA != foregroundB) return foregroundA ? NSOrderedAscending : NSOrderedDescending;
            NSInteger priorityA = [a[@"priority"] integerValue], priorityB = [b[@"priority"] integerValue];
            if (priorityA != priorityB) return priorityA > priorityB ? NSOrderedAscending : NSOrderedDescending;
            return [left compare:right];
        }];
        for (NSString *key in keys) {
            asset = _submitted[key] ?: [BAURLDownload mineDownloadWithRecord:records[key]];
            if (!asset) continue;
            lease = lockFile([self fileForKey:key suffix:@"lock"], NSDate.distantPast);
            if (lease >= 0) { chosen = key; [asset retain]; break; }
            if (errno == EWOULDBLOCK && hasDelegate) remotePending = YES;
        }
        if (!chosen) {
            _workerScheduled = NO;
            if (remotePending) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500000000),
                dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    @synchronized(self) { [self mineStartWorker]; }
                });
        }
    }];
    if (!chosen) {
        if (!locked) @synchronized(self) { _workerScheduled = NO; }
        return NO;
    }
    @try { [self performDownload:asset key:chosen]; }
    @catch (NSException *exception) {
        // An application delegate may throw. Preserve the registry for a later
        // process rather than spinning or losing the remaining downloads.
        @synchronized(self) { [_paused addObject:chosen]; }
    } @finally {
        close(lease);
        [asset release];
    }
    return YES;
}

- (void)mineStartWorker {
    // Called with the manager monitor held. The worker never runs callbacks
    // while holding the catalog lease.
    if (_workerScheduled) return;
    _workerScheduled = YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        for (;;) {
            @autoreleasepool {
                if (![self mineRunNext]) break;
            }
        }
    });
}
- (void)dealloc {
    [_root release];
    [_submitted release];
    [_paused release];
    [super dealloc];
}
@end
