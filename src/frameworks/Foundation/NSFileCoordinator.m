/* SPDX-License-Identifier: MIT -- original POSIX file coordination and presenter delivery. */
#import <Foundation/Foundation.h>
#import <Foundation/NSFileCoordinator.h>
#import <Foundation/NSFileAccessIntent.h>
#import "FoundationPrivate.h"
#import "MineFileVersionPresenter.h"
#include <Block.h>
#include <pthread.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <dirent.h>
#include <signal.h>
#include <errno.h>
#include <unistd.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <limits.h>
#include <dlfcn.h>
#include <dispatch/dispatch.h>
#include <mine/xpc_transport.h>
#include <mine/file_abi.h>
#include <poll.h>

@interface NSFileAccessIntent () {
@public
    NSURL *_URL;
    NSURL *_uploadURL;
    BOOL _uploadInProgress;
    BOOL _writing;
    NSUInteger _options;
}
- (instancetype)mineInitWithURL:(NSURL *)url writing:(BOOL)writing options:(NSUInteger)options;
@end
@implementation NSFileAccessIntent
- (instancetype)mineInitWithURL:(NSURL *)url writing:(BOOL)writing options:(NSUInteger)options {
    if (!url || ![url isKindOfClass:NSURL.class]) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"A file access intent requires a URL");
    }
    if ((self = [super init])) { _URL = [url copy]; _writing = writing; _options = options; }
    return self;
}
+ (instancetype)readingIntentWithURL:(NSURL *)url options:(NSUInteger)options {
    return [[[self alloc] mineInitWithURL:url writing:NO options:options] autorelease];
}
+ (instancetype)writingIntentWithURL:(NSURL *)url options:(NSUInteger)options {
    return [[[self alloc] mineInitWithURL:url writing:YES options:options] autorelease];
}
- (NSURL *)URL { @synchronized(self) { return [[(_uploadURL ?: _URL) retain] autorelease]; } }
- (void)dealloc { [_uploadURL release]; [_URL release]; [super dealloc]; }
@end

static NSError *coordError(int code, NSString *path, NSString *reason) {
    NSMutableDictionary *info = [NSMutableDictionary dictionary];
    if (path) info[NSFilePathErrorKey] = path;
    info[NSLocalizedDescriptionKey] = reason ?: [NSString stringWithUTF8String:strerror(code)];
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:info];
}
static NSError *cancelError(void) {
    return [NSError errorWithDomain:NSCocoaErrorDomain code:3072
                          userInfo:@{NSLocalizedDescriptionKey:@"File coordination was cancelled"}];
}
static NSString *canonicalPath(NSURL *url, BOOL resolveLeaf, NSError **error) {
    if (!url.isFileURL || !url.path.length) {
        if (error) *error = coordError(ENOTSUP, url.path, @"Only local file URLs can be coordinated");
        return nil;
    }
    NSString *path = url.path.stringByStandardizingPath;
    NSString *prefix = resolveLeaf ? path : path.stringByDeletingLastPathComponent;
    NSMutableArray *tail = [NSMutableArray array];
    if (!resolveLeaf && ![path isEqual:@"/"]) [tail addObject:path.lastPathComponent];
    char *resolved = NULL;
    for (;;) {
        resolved = realpath(prefix.fileSystemRepresentation, NULL);
        if (resolved) break;
        int failure = errno;
        if (failure != ENOENT && failure != ENOTDIR) {
            if (error) *error = coordError(failure, path, nil);
            return nil;
        }
        if (!prefix.length || [prefix isEqual:@"/"]) {
            if (error) *error = coordError(failure, path, nil);
            return nil;
        }
        [tail addObject:prefix.lastPathComponent];
        prefix = prefix.stringByDeletingLastPathComponent;
    }
    NSString *answer = [NSString stringWithUTF8String:resolved];
    free(resolved);
    for (NSString *component in tail.reverseObjectEnumerator)
        answer = [answer stringByAppendingPathComponent:component];
    return answer;
}
static BOOL childOf(NSString *path, NSString *parent) {
    return [path isEqual:parent] || [path hasPrefix:[parent isEqual:@"/"] ? @"/" : [parent stringByAppendingString:@"/"]];
}
static BOOL isUpload(NSFileAccessIntent *intent) {
    return !intent->_writing && (intent->_options & NSFileCoordinatorReadingForUploading);
}
#include "NSFileUploadSnapshot.inc"
static NSString *coordDirectory(void) {
    return [NSString stringWithFormat:@"/tmp/mine-filecoord-%u", (unsigned)getuid()];
}
static BOOL ensureDirectory(NSError **error) {
    NSString *path = coordDirectory();
    if (mkdir(path.fileSystemRepresentation, 0700) && errno != EEXIST) {
        if (error) *error = coordError(errno, path, nil);
        return NO;
    }
    struct stat info;
    if (lstat(path.fileSystemRepresentation, &info)) {
        if (error) *error = coordError(errno, path, nil);
        return NO;
    }
    if (!S_ISDIR(info.st_mode) || info.st_uid != getuid() || (info.st_mode & 0077)) {
        if (error) *error = coordError(EACCES, path, @"The file coordination directory is not private to this user");
        return NO;
    }
    return YES;
}
static NSHashTable *presenters;
static pthread_mutex_t registryMutex = PTHREAD_MUTEX_INITIALIZER;
static NSString *markerPath(id presenter) {
    return [coordDirectory() stringByAppendingPathComponent:
            [NSString stringWithFormat:@"p-%d-%llx", getpid(), (unsigned long long)(uintptr_t)presenter]];
}
static BOOL writeMarker(id<NSFilePresenter> presenter, NSError **error) {
    NSURL *url = presenter.presentedItemURL;
    NSString *path = url ? canonicalPath(url, NO, error) : @"";
    if (!path) return NO;
    NSData *data = [path dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length >= PATH_MAX) {
        if (error) *error = coordError(ENAMETOOLONG, path, nil);
        return NO;
    }
    char *temporary = strdup([[coordDirectory() stringByAppendingPathComponent:@"presenter-XXXXXX"] fileSystemRepresentation]);
    if (!temporary) { if (error) *error = coordError(ENOMEM, path, nil); return NO; }
    int fd = mkstemp(temporary);
    if (fd < 0) { int failure = errno; free(temporary); if (error) *error = coordError(failure, path, nil); return NO; }
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    const char *bytes = data.bytes; NSUInteger written = 0;
    while (written < data.length) {
        ssize_t count = write(fd, bytes + written, data.length - written);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { int failure = count ? errno : EIO; close(fd); unlink(temporary); free(temporary); if (error) *error = coordError(failure, path, nil); return NO; }
        written += count;
    }
    int failure = close(fd) ? errno : 0;
    if (!failure && rename(temporary, markerPath(presenter).fileSystemRepresentation)) failure = errno;
    unlink(temporary); free(temporary);
    if (failure) { if (error) *error = coordError(failure, path, nil); return NO; }
    return YES;
}
static NSArray *registeredPresenters(void) {
    pthread_mutex_lock(&registryMutex);
    NSArray *copy = [presenters.allObjects retain];
    pthread_mutex_unlock(&registryMutex);
    return [(copy ?: [@[] retain]) autorelease];
}
static NSArray *remotePresenterProcesses(NSArray *paths, NSError **error) {
    DIR *directory = opendir(coordDirectory().fileSystemRepresentation);
    if (!directory) {
        if (error) *error = coordError(errno, coordDirectory(), nil);
        return nil;
    }
    NSMutableSet *processes = [NSMutableSet set];
    struct dirent *entry;
    while ((entry = readdir(directory))) {
        int pid = 0, end = 0;
        unsigned long long registration = 0;
        if (sscanf(entry->d_name, "p-%d-%llx%n", &pid, &registration, &end) != 2 ||
            entry->d_name[end] || pid == getpid() || pid <= 0 || [processes containsObject:@(pid)]) continue;
        NSString *file = [coordDirectory() stringByAppendingPathComponent:[NSString stringWithUTF8String:entry->d_name]];
        if (kill(pid, 0) && errno == ESRCH) { unlink(file.fileSystemRepresentation); continue; }
        int fd = open(file.fileSystemRepresentation, O_RDONLY|O_CLOEXEC|O_NOFOLLOW);
        if (fd < 0) {
            if (errno == ENOENT) continue;
            if (error) *error = coordError(errno, file, nil);
            closedir(directory);
            return nil;
        }
        char bytes[PATH_MAX];
        ssize_t length;
        do { length = read(fd, bytes, sizeof(bytes)); } while (length < 0 && errno == EINTR);
        int failure = length < 0 ? errno : EOVERFLOW;
        close(fd);
        if (!length) continue;
        if (length < 0 || length == sizeof(bytes)) {
            if (error) *error = coordError(failure, file, nil);
            closedir(directory);
            return nil;
        }
        NSString *remote = [[[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding] autorelease];
        if (!remote) {
            if (error) *error = coordError(EILSEQ, file, nil);
            closedir(directory);
            return nil;
        }
        for (NSString *path in paths) if (childOf(path, remote) || childOf(remote, path)) {
            [processes addObject:@(pid)];
            break;
        }
    }
    closedir(directory);
    return [processes.allObjects sortedArrayUsingSelector:@selector(compare:)];
}

@interface MineCoordReply : NSObject {
@public
    pthread_mutex_t mutex;
    pthread_cond_t condition;
    BOOL done, abandoned;
    NSError *error;
    NSException *exception;
    void (^reacquirer)(void);
}
- (void)completeWithError:(NSError *)failure exception:(NSException *)raised reacquirer:(void (^)(void))block;
@end
@implementation MineCoordReply
- (instancetype)init {
    if ((self = [super init])) { pthread_mutex_init(&mutex, NULL); pthread_cond_init(&condition, NULL); }
    return self;
}
- (void)completeWithError:(NSError *)failure exception:(NSException *)raised reacquirer:(void (^)(void))block {
    void (^late)(void) = NULL;
    pthread_mutex_lock(&mutex);
    if (!done) {
        error = [failure retain]; exception = [raised retain];
        if (block) { if (abandoned) late = Block_copy(block); else reacquirer = Block_copy(block); }
        done = YES; pthread_cond_broadcast(&condition);
    }
    pthread_mutex_unlock(&mutex);
    if (late) { late(); Block_release(late); }
}
- (void)dealloc {
    [error release]; [exception release]; if (reacquirer) Block_release(reacquirer);
    pthread_cond_destroy(&condition); pthread_mutex_destroy(&mutex); [super dealloc];
}
@end

@interface MineCoordLock : NSObject {
@public
    NSString *key;
    int fd;
    BOOL exclusive, borrowed;
    MineCoordLock *reservation;
    NSUInteger depth;
}
@end
@implementation MineCoordLock
- (instancetype)init { if ((self = [super init])) fd = -1; return self; }
- (void)dealloc { if (fd >= 0) close(fd); [key release]; [reservation release]; [super dealloc]; }
@end
static NSString *const heldLocksKey = @"org.mine.Foundation.fileCoordinationLocks";
static NSMutableDictionary *heldLocks(void) {
    NSMutableDictionary *thread = NSThread.currentThread.threadDictionary;
    NSMutableDictionary *locks = thread[heldLocksKey];
    if (!locks) { locks = [NSMutableDictionary dictionary]; thread[heldLocksKey] = locks; }
    return locks;
}
static NSString *lockFile(NSString *key) {
    uint64_t hash = UINT64_C(14695981039346656037);
    NSData *data = [key dataUsingEncoding:NSUTF8StringEncoding];
    for (NSUInteger i = 0; i < data.length; ++i) { hash ^= ((const unsigned char *)data.bytes)[i]; hash *= UINT64_C(1099511628211); }
    return [coordDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"l-%016llx", (unsigned long long)hash]];
}
static void addLock(NSMutableDictionary *specification, NSString *kind, NSString *path, BOOL exclusive) {
    NSString *key = [kind stringByAppendingString:path];
    if (!specification[key] || exclusive) specification[key] = @(exclusive);
}
/* Reuse the shared UTI registry, including the application's exported/imported
   document declarations. The optional dynamic edge avoids a Foundation/CoreServices
   link cycle and applies one package lock to every item in a declared package. */
static NSArray *packageAncestors(NSString *path, NSError **error) {
    static void *services;
    static id (*preferred)(id, id, id);
    static unsigned char (*conforms)(id, id);
    static dispatch_once_t once;
    NSMutableArray *packages = [NSMutableArray array];
    NSString *candidate = path;
    for (;;) {
        struct stat info;
        if (candidate.pathExtension.length && !lstat(candidate.fileSystemRepresentation, &info) && S_ISDIR(info.st_mode)) {
            dispatch_once(&once, ^{
                services = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW|RTLD_LOCAL);
                if (services) {
                    preferred = (id(*)(id,id,id))dlsym(services,"UTTypeCreatePreferredIdentifierForTag");
                    conforms = (unsigned char(*)(id,id))dlsym(services,"UTTypeConformsTo");
                }
            });
            if (!preferred || !conforms) {
                if (error) *error = coordError(ENOTSUP, candidate, @"The uniform-type registry is unavailable for package coordination");
                return nil;
            }
            id type = preferred(@"public.filename-extension", candidate.pathExtension, nil);
            BOOL package = type && conforms(type,@"com.apple.package");
            [type release];
            if (package) [packages addObject:candidate];
        }
        if ([candidate isEqual:@"/"]) break;
        candidate = candidate.stringByDeletingLastPathComponent;
    }
    return packages;
}
static NSDictionary *lockSpecification(NSArray *paths, NSArray *intents, NSError **error) {
    NSMutableDictionary *specification = [NSMutableDictionary dictionary];
    for (NSUInteger index = 0; index < paths.count; ++index) {
        NSString *path = paths[index]; NSFileAccessIntent *intent = intents[index];
        BOOL destructive = intent->_writing && (intent->_options & (NSFileCoordinatorWritingForDeleting|NSFileCoordinatorWritingForMoving|NSFileCoordinatorWritingForReplacing));
        struct stat status;
        BOOL treeSnapshot = isUpload(intent) && !lstat(path.fileSystemRepresentation, &status) && S_ISDIR(status.st_mode);
        addLock(specification, @"G", path, destructive || treeSnapshot);
        addLock(specification, @"I", path, intent->_writing);
        NSArray *packages = packageAncestors(path, error);
        if (!packages) return nil;
        for (NSString *package in packages) addLock(specification, @"I", package, intent->_writing);
        NSString *parent = path;
        while (![parent isEqual:@"/"]) {
            parent = parent.stringByDeletingLastPathComponent;
            addLock(specification, @"G", parent, NO);
        }
    }
    return specification;
}

@interface MineCoordGroup : NSObject {
@public
    NSMutableArray *paths, *intents, *replies, *notifications, *leases;
    NSMutableArray *versionChanges;
}
@end
@implementation MineCoordGroup
- (instancetype)init {
    if ((self = [super init])) {
        paths = [NSMutableArray new]; intents = [NSMutableArray new];
        replies = [NSMutableArray new]; notifications = [NSMutableArray new]; leases = [NSMutableArray new];
    }
    return self;
}
- (void)dealloc {
    [paths release]; [intents release]; [replies release]; [notifications release]; [leases release];
    [versionChanges release];
    [super dealloc];
}
@end

@interface NSFileCoordinator () {
    id<NSFilePresenter> _presenter;
    uint64_t _cancelGeneration;
    NSDictionary *_batchLocks;
    int _presenterPeerFD;
}
- (BOOL)mineCancelled:(uint64_t)generation;
- (BOOL)mineWait:(MineCoordReply *)reply generation:(uint64_t)generation error:(NSError **)error;
- (BOOL)mineCoordinate:(NSArray *)intents generation:(uint64_t)generation error:(NSError **)error accessor:(void (^)(void))accessor;
- (BOOL)minePreparePresenters:(NSArray *)intents paths:(NSArray *)paths generation:(uint64_t)generation
                      replies:(NSMutableArray *)replies notifications:(NSMutableArray *)notifications error:(NSError **)error;
- (void)mineMovePresentersAtPath:(NSString *)path fromURL:(NSURL *)url toURL:(NSURL *)newURL;
- (void)mineReceivePresenterMove:(NSDictionary *)message;
- (void)mineServePresenterPeer:(int)fd;
- (BOOL)minePrepareRemote:(NSArray *)intents paths:(NSArray *)paths generation:(uint64_t)generation
                   leases:(NSMutableArray *)leases error:(NSError **)error;
- (void)mineFinishRemote:(MineCoordGroup *)group accessed:(BOOL)accessed;
- (void)mineMoveRemoteAtPath:(NSString *)path fromURL:(NSURL *)url toURL:(NSURL *)newURL;
@end
static void queuePresenter(id<NSFilePresenter> presenter, void (^work)(void)) {
    NSOperationQueue *queue = presenter.presentedItemOperationQueue;
    if (!queue) mineRaise(NSInvalidArgumentException, @"A file presenter requires an operation queue");
    if (queue == NSOperationQueue.currentQueue || (NSThread.isMainThread && queue == NSOperationQueue.mainQueue)) work();
    else [queue addOperationWithBlock:work];
}
#include "NSFilePresenterTransport.inc"

struct MineCoordAccessor {
    NSFileCoordinator *coordinator;
    MineCoordGroup *group;
    struct MineCoordAccessor *previous;
};
static __thread struct MineCoordAccessor *activeAccessor;

static void notifyVersionPresenters(NSDictionary *change) {
    id path = change[@"path"], added = change[@"gained"];
    if (![path isKindOfClass:NSString.class] || ![path isAbsolutePath] ||
        (![added isEqual:@YES] && ![added isEqual:@NO])) return;
    BOOL gained = [added boolValue];
    NSFileVersion *version = mineFileVersionFromPresenterRecord(path, change[@"version"], gained);
    if (!version) return;
    NSURL *url = [NSURL fileURLWithPath:path];
    for (id<NSFilePresenter> presenter in registeredPresenters()) {
        NSString *presented = canonicalPath(presenter.presentedItemURL, NO, NULL);
        if (!presented || !childOf(path, presented)) continue;
        BOOL exact = [path isEqual:presented];
        SEL callback = exact ? (gained ? @selector(presentedItemDidGainVersion:)
                                       : @selector(presentedItemDidLoseVersion:))
                             : (gained ? @selector(presentedSubitemAtURL:didGainVersion:)
                                       : @selector(presentedSubitemAtURL:didLoseVersion:));
        if (![presenter respondsToSelector:callback]) continue;
        queuePresenter(presenter, ^{
            if (exact) {
                if (gained) [presenter presentedItemDidGainVersion:version];
                else [presenter presentedItemDidLoseVersion:version];
            } else if (gained) {
                [presenter presentedSubitemAtURL:url didGainVersion:version];
            } else {
                [presenter presentedSubitemAtURL:url didLoseVersion:version];
            }
        });
    }
}

static void notifyRemoteVersionPresenters(NSDictionary *change) {
    NSError *error = nil;
    NSArray *processes = remotePresenterProcesses(@[change[@"path"]], &error);
    for (NSNumber *process in processes) {
        int fd = connectPresenter(process.intValue);
        if (fd < 0) continue;
        @try {
            int failure = sendPresenterMessage(fd, change);
            if (failure) NSLog(@"File presenter version notification failed: %d", failure);
        } @finally { close(fd); }
    }
    if (error && error.code != ENOENT) NSLog(@"File presenter version notification: %@", error.localizedDescription);
}

void mineNotifyFileVersionChange(NSString *document, NSDictionary *metadata, BOOL gained) {
    NSDictionary *change = @{@"op":@"version", @"path":document, @"version":metadata, @"gained":@(gained)};
    if (activeAccessor) {
        struct MineCoordAccessor *outer = activeAccessor;
        while (outer->previous) outer = outer->previous;
        // Nested accessors can share locks with the outer accessor. Flush the
        // committed version changes once that outer registration unwinds.
        if (!outer->group->versionChanges) outer->group->versionChanges = [NSMutableArray new];
        [outer->group->versionChanges addObject:change];
        return;
    }
    notifyRemoteVersionPresenters(change);
    notifyVersionPresenters(change);
}

@implementation NSFileCoordinator
- (instancetype)init { return [self initWithFilePresenter:nil]; }
- (instancetype)initWithFilePresenter:(id<NSFilePresenter>)presenter {
    if ((self = [super init])) { _presenter = [presenter retain]; _purposeIdentifier = [@"" copy]; _presenterPeerFD = -1; }
    return self;
}
+ (void)addFilePresenter:(id<NSFilePresenter>)presenter {
    if (!presenter || ![presenter respondsToSelector:@selector(presentedItemURL)] || !presenter.presentedItemOperationQueue)
        mineRaise(NSInvalidArgumentException, @"Invalid file presenter");
    NSError *error = nil;
    if (!ensureDirectory(&error) || !startPresenterListener(&error))
        mineRaise(NSInternalInconsistencyException, error.localizedDescription);
    pthread_mutex_lock(&registryMutex);
    if (!presenters) presenters = [[NSHashTable alloc] initWithOptions:NSHashTableWeakMemory|NSHashTableObjectPointerPersonality capacity:0];
    [presenters addObject:presenter];
    pthread_mutex_unlock(&registryMutex);
    if (!writeMarker(presenter, &error)) {
        [self removeFilePresenter:presenter];
        mineRaise(NSInternalInconsistencyException, error.localizedDescription);
    }
}
+ (void)removeFilePresenter:(id<NSFilePresenter>)presenter {
    if (!presenter) return;
    pthread_mutex_lock(&registryMutex); [presenters removeObject:presenter]; pthread_mutex_unlock(&registryMutex);
    unlink(markerPath(presenter).fileSystemRepresentation);
}
+ (NSArray *)filePresenters { return registeredPresenters(); }
- (void)cancel { __atomic_add_fetch(&_cancelGeneration, 1, __ATOMIC_RELAXED); }
- (BOOL)mineCancelled:(uint64_t)generation {
    if (__atomic_load_n(&_cancelGeneration, __ATOMIC_RELAXED) != generation) return YES;
    if (_presenterPeerFD < 0) return NO;
    struct pollfd peer = {_presenterPeerFD, 0, 0};
    return poll(&peer, 1, 0) > 0 && (peer.revents & (POLLHUP|POLLERR|POLLNVAL));
}
- (BOOL)mineWait:(MineCoordReply *)reply generation:(uint64_t)generation error:(NSError **)outError {
    pthread_mutex_lock(&reply->mutex);
    while (!reply->done && ![self mineCancelled:generation]) {
        struct timespec deadline; clock_gettime(CLOCK_REALTIME, &deadline);
        deadline.tv_nsec += 20000000;
        if (deadline.tv_nsec >= 1000000000) { deadline.tv_nsec -= 1000000000; ++deadline.tv_sec; }
        pthread_cond_timedwait(&reply->condition, &reply->mutex, &deadline);
    }
    BOOL cancelled = [self mineCancelled:generation];
    if (cancelled && !reply->done) reply->abandoned = YES;
    NSException *exception = [[reply->exception retain] autorelease];
    NSError *failure = [[reply->error retain] autorelease];
    pthread_mutex_unlock(&reply->mutex);
    if (exception) @throw exception;
    if (cancelled) failure = cancelError();
    if (failure && outError) *outError = failure;
    return !failure;
}
- (BOOL)minePresenter:(id<NSFilePresenter>)presenter generation:(uint64_t)generation error:(NSError **)error block:(void (^)(MineCoordReply *reply))block reply:(MineCoordReply **)outReply {
    MineCoordReply *reply = [[[MineCoordReply alloc] init] autorelease];
    queuePresenter(presenter, ^{
        @try { block(reply); }
        @catch (NSException *exception) { [reply completeWithError:nil exception:exception reacquirer:NULL]; }
    });
    BOOL ready = [self mineWait:reply generation:generation error:error];
    if (outReply) *outReply = reply;
    return ready;
}
- (NSArray *)mineAcquire:(NSDictionary *)specification generation:(uint64_t)generation error:(NSError **)error {
    NSMutableDictionary *held = heldLocks(); NSMutableArray *acquired = [NSMutableArray array];
    @try {
        for (NSString *key in [[specification allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            BOOL exclusive = [specification[key] boolValue];
            MineCoordLock *lock = held[key];
            if (!lock) {
                @synchronized(self) {
                    MineCoordLock *reserved = _batchLocks[key];
                    if (reserved && (!exclusive || reserved->exclusive)) {
                        MineCoordLock *lease = [[[MineCoordLock alloc] init] autorelease];
                        lease->borrowed = YES; lease->reservation = [reserved retain];
                        lease->key = [key copy]; lease->exclusive = reserved->exclusive;
                        [acquired addObject:lease];
                    } else if (reserved && error) {
                        *error = coordError(EDEADLK, key, @"A batch reader cannot be upgraded to a writer");
                    }
                }
                if (acquired.count && ((MineCoordLock *)acquired.lastObject)->borrowed && [((MineCoordLock *)acquired.lastObject)->key isEqual:key]) continue;
                @synchronized(self) { if (_batchLocks[key]) break; }
            }
            if (lock) {
                if (exclusive && !lock->exclusive) { if (error) *error = coordError(EDEADLK, key, @"A nested writer cannot upgrade an active coordinated read"); break; }
                ++lock->depth; [acquired addObject:lock]; continue;
            }
            NSString *highest = [[held allKeys] sortedArrayUsingSelector:@selector(compare:)].lastObject;
            if (highest && [key compare:highest] == NSOrderedAscending) {
                if (error) *error = coordError(EDEADLK, key, @"Nested coordination would reverse the lock order; use a batch operation");
                break;
            }
            lock = [[[MineCoordLock alloc] init] autorelease]; lock->key = [key copy]; lock->exclusive = exclusive;
            lock->fd = open(lockFile(key).fileSystemRepresentation, O_RDWR|O_CREAT|O_CLOEXEC, 0600);
            if (lock->fd < 0) { if (error) *error = coordError(errno, key, nil); break; }
            BOOL locked = NO;
            while (![self mineCancelled:generation]) {
                if (!flock(lock->fd, (exclusive ? LOCK_EX : LOCK_SH)|LOCK_NB)) { locked = YES; break; }
                if (errno != EWOULDBLOCK && errno != EAGAIN && errno != EINTR) break;
                usleep(10000);
            }
            if (!locked) { if (error) *error = [self mineCancelled:generation] ? cancelError() : coordError(errno, key, nil); break; }
            lock->depth = 1; held[key] = lock; [acquired addObject:lock];
        }
        if (acquired.count == specification.count) return acquired;
    } @catch (id exception) {
        for (MineCoordLock *lock in acquired.reverseObjectEnumerator) if (!lock->borrowed && !--lock->depth) { flock(lock->fd, LOCK_UN); [held removeObjectForKey:lock->key]; }
        @throw exception;
    }
    for (MineCoordLock *lock in acquired.reverseObjectEnumerator) if (!lock->borrowed && !--lock->depth) { flock(lock->fd, LOCK_UN); [held removeObjectForKey:lock->key]; }
    return nil;
}
- (void)mineRelease:(NSArray *)locks {
    NSMutableDictionary *held = heldLocks();
    for (MineCoordLock *lock in locks.reverseObjectEnumerator) if (!lock->borrowed && !--lock->depth) { flock(lock->fd, LOCK_UN); [held removeObjectForKey:lock->key]; }
}
- (BOOL)minePreparePresenters:(NSArray *)intents paths:(NSArray *)paths generation:(uint64_t)generation
                      replies:(NSMutableArray *)replies notifications:(NSMutableArray *)notifications error:(NSError **)error {
    if ([self mineCancelled:generation]) { *error = cancelError(); return NO; }
    NSArray *registered = registeredPresenters();
    for (NSUInteger index = 0; !*error && index < intents.count; ++index) {
        NSFileAccessIntent *intent = intents[index]; NSString *path = paths[index];
        for (id<NSFilePresenter> presenter in registered) {
            if (presenter == _presenter || !presenter.presentedItemURL) continue;
            NSString *presented = canonicalPath(presenter.presentedItemURL, NO, error);
            if (!presented) break;
            BOOL exact = [path isEqual:presented];
            BOOL descendant = childOf(path, presented);
            BOOL destructive = intent->_writing && (intent->_options & (NSFileCoordinatorWritingForDeleting|NSFileCoordinatorWritingForMoving|NSFileCoordinatorWritingForReplacing));
            BOOL affected = exact || descendant || ((destructive || isUpload(intent)) && childOf(presented, path));
            if (!affected) continue;
            BOOL save = (!intent->_writing && !(intent->_options & NSFileCoordinatorReadingWithoutChanges)) || (intent->_writing && (intent->_options & NSFileCoordinatorWritingForMerging));
            if (save && [presenter respondsToSelector:@selector(savePresentedItemChangesWithCompletionHandler:)]) {
                if (![self minePresenter:presenter generation:generation error:error block:^(MineCoordReply *reply) {
                    [presenter savePresentedItemChangesWithCompletionHandler:^(NSError *failure) { [reply completeWithError:failure exception:nil reacquirer:NULL]; }];
                } reply:NULL]) break;
            }
            if (intent->_writing && (intent->_options & (NSFileCoordinatorWritingForDeleting|NSFileCoordinatorWritingForReplacing))) {
                BOOL subitem = descendant && !exact;
                if (subitem && [presenter respondsToSelector:@selector(accommodatePresentedSubitemDeletionAtURL:completionHandler:)]) {
                    if (![self minePresenter:presenter generation:generation error:error block:^(MineCoordReply *reply) {
                        [presenter accommodatePresentedSubitemDeletionAtURL:intent.URL completionHandler:^(NSError *failure) { [reply completeWithError:failure exception:nil reacquirer:NULL]; }];
                    } reply:NULL]) break;
                } else if (!subitem && [presenter respondsToSelector:@selector(accommodatePresentedItemDeletionWithCompletionHandler:)]) {
                    if (![self minePresenter:presenter generation:generation error:error block:^(MineCoordReply *reply) {
                        [presenter accommodatePresentedItemDeletionWithCompletionHandler:^(NSError *failure) { [reply completeWithError:failure exception:nil reacquirer:NULL]; }];
                    } reply:NULL]) break;
                }
            }
            SEL relinquish = intent->_writing ? @selector(relinquishPresentedItemToWriter:) : @selector(relinquishPresentedItemToReader:);
            if ([presenter respondsToSelector:relinquish]) {
                MineCoordReply *reply = nil;
                BOOL ready = [self minePresenter:presenter generation:generation error:error block:^(MineCoordReply *response) {
                    void (^granted)(void (^)(void)) = ^(void (^reacquirer)(void)) { [response completeWithError:nil exception:nil reacquirer:reacquirer]; };
                    if (intent->_writing) [presenter relinquishPresentedItemToWriter:granted];
                    else [presenter relinquishPresentedItemToReader:granted];
                } reply:&reply];
                if (reply) [replies addObject:reply];
                if (!ready) break;
            }
            if (intent->_writing && !(intent->_options & (NSFileCoordinatorWritingForDeleting|NSFileCoordinatorWritingForMoving)))
                [notifications addObject:@[presenter, intent.URL, @(exact)]];
        }
    }
    return !*error;
}
- (BOOL)minePrepareGroup:(MineCoordGroup *)group generation:(uint64_t)generation error:(NSError **)error {
    if (!group || !group->paths.count) return YES;
    return [self minePreparePresenters:group->intents paths:group->paths generation:generation replies:group->replies
                         notifications:group->notifications error:error] &&
           [self minePrepareRemote:group->intents paths:group->paths generation:generation leases:group->leases error:error];
}
- (void)mineFinishGroup:(MineCoordGroup *)group locks:(NSArray *)locks accessed:(BOOL)accessed {
    @try {
        @try { if (group) reacquirePresenters(group->replies); }
        @finally { if (locks) [self mineRelease:locks]; }
    } @finally {
        if (group) {
            [group->replies removeAllObjects];
            [self mineFinishRemote:group accessed:accessed];
            [group->leases removeAllObjects];
        }
    }
    if (group && accessed) notifyPresenters(group->notifications);
    if (group) for (NSDictionary *change in group->versionChanges) {
        if (![group->paths containsObject:change[@"path"]]) notifyRemoteVersionPresenters(change);
        // Version changes are also sent to the presenter that initiated the
        // write. Ordinary file-change notifications exclude that presenter.
        notifyVersionPresenters(change);
    }
}
- (BOOL)mineCoordinate:(NSArray *)intents generation:(uint64_t)generation error:(NSError **)outError accessor:(void (^)(void))accessor {
    if (outError) *outError = nil;
    if (!accessor) mineRaise(NSInvalidArgumentException, @"A file coordination accessor is required");
    NSError *error = nil;
    if ([self mineCancelled:generation]) error = cancelError();
    if (!error && !ensureDirectory(&error)) { if (outError) *outError = error; return NO; }
    MineCoordGroup *live = [[[MineCoordGroup alloc] init] autorelease], *upload = nil;
    NSMutableDictionary *snapshots = nil;
    NSArray *locks = nil;
    BOOL accessed = NO;
    @try {
        for (NSFileAccessIntent *intent in intents) {
            if (error) break;
            if (![intent isKindOfClass:NSFileAccessIntent.class]) mineRaise(NSInvalidArgumentException, @"Invalid file access intent");
            if (intent->_options & ~(intent->_writing ? 31UL : 15UL)) mineRaise(NSInvalidArgumentException, @"Invalid file coordination options");
            BOOL resolve = !intent->_writing && (intent->_options & NSFileCoordinatorReadingResolvesSymbolicLink);
            NSURL *original;
            @synchronized(intent) { original = [[intent->_URL retain] autorelease]; }
            NSString *path = canonicalPath(original, resolve, &error);
            if (!path) break;
            MineCoordGroup *group = live;
            if (isUpload(intent)) {
                if (!upload) upload = [[[MineCoordGroup alloc] init] autorelease];
                if ([upload->intents indexOfObjectIdenticalTo:intent] != NSNotFound) continue;
                @synchronized(intent) {
                    if (intent->_uploadInProgress) {
                        error = coordError(EBUSY, path, @"This upload intent already has an active accessor");
                        break;
                    }
                    intent->_uploadInProgress = YES;
                }
                group = upload;
            }
            [group->intents addObject:intent];
            [group->paths addObject:path];
            if (resolve) @synchronized(intent) {
                [intent->_URL release];
                intent->_URL = [[NSURL fileURLWithPath:path] copy];
            }
        }

        // Reserve the complete read/write set together. The subset used only
        // to make snapshots can be relinquished before invoking the accessor.
        NSDictionary *liveSpec = nil, *uploadSpec = nil;
        if (!error && [self minePrepareGroup:upload generation:generation error:&error] &&
                      [self minePrepareGroup:live generation:generation error:&error]) {
            liveSpec = lockSpecification(live->paths, live->intents, &error);
            if (liveSpec && upload) uploadSpec = lockSpecification(upload->paths, upload->intents, &error);
            if (liveSpec && (!upload || uploadSpec)) {
                NSDictionary *spec = liveSpec;
                if (upload) {
                    NSMutableDictionary *combined = [NSMutableDictionary dictionaryWithDictionary:liveSpec];
                    for (NSString *key in uploadSpec)
                        if (!combined[key] || [uploadSpec[key] boolValue]) combined[key] = uploadSpec[key];
                    spec = combined;
                }
                locks = [self mineAcquire:spec generation:generation error:&error];
            }
        }
        if (!error && [self mineCancelled:generation]) error = cancelError();
        if (!error && locks && upload) {
            snapshots = [NSMutableDictionary dictionaryWithCapacity:upload->paths.count];
            for (NSString *path in upload->paths) {
                if (snapshots[path]) continue;
                BOOL treeLocked = [uploadSpec[[@"G" stringByAppendingString:path]] boolValue];
                MineUploadSnapshot *snapshot = [[MineUploadSnapshot alloc] initWithPath:path treeLocked:treeLocked
                                         cancelled:&_cancelGeneration generation:generation error:&error];
                if (!snapshot) break;
                snapshots[path] = snapshot;
                [snapshot release];
            }
            if (!error) {
                NSMutableArray *keep = [NSMutableArray array], *detach = [NSMutableArray array];
                for (MineCoordLock *lock in locks) [(liveSpec[lock->key] ? keep : detach) addObject:lock];
                locks = keep;
                [self mineFinishGroup:upload locks:detach accessed:YES];
                for (NSUInteger i = 0; i < upload->intents.count; ++i) {
                    NSFileAccessIntent *intent = upload->intents[i];
                    MineUploadSnapshot *snapshot = snapshots[upload->paths[i]];
                    @synchronized(intent) { intent->_uploadURL = [snapshot.URL retain]; }
                }
            }
        }
        if (!error && [self mineCancelled:generation]) error = cancelError();
        if (!error && locks) {
            accessed = YES;
            struct MineCoordAccessor scope = {self, live, activeAccessor};
            activeAccessor = &scope;
            @try { accessor(); }
            @finally { activeAccessor = scope.previous; }
        }
    } @finally {
        @try {
            @try { [self mineFinishGroup:live locks:locks accessed:accessed]; }
            @finally { [self mineFinishGroup:upload locks:nil accessed:NO]; }
            if (_presenter && [NSFileCoordinator.filePresenters containsObject:_presenter]) {
                NSError *failure = nil;
                if (!writeMarker(_presenter, &failure) && !error) error = failure;
            }
        } @finally {
            if (upload) for (NSFileAccessIntent *intent in upload->intents) @synchronized(intent) {
                [intent->_uploadURL release]; intent->_uploadURL = nil; intent->_uploadInProgress = NO;
            }
            for (MineUploadSnapshot *snapshot in snapshots.allValues) [snapshot discard];
        }
    }
    if (error && outError) *outError = error;
    return accessed;
}
- (void)coordinateReadingItemAtURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error byAccessor:(void (^)(NSURL *))accessor {
    if (!accessor) mineRaise(NSInvalidArgumentException, @"A file coordination accessor is required");
    NSFileAccessIntent *intent = [NSFileAccessIntent readingIntentWithURL:url options:options];
    [self mineCoordinate:@[intent] generation:__atomic_load_n(&_cancelGeneration, __ATOMIC_RELAXED) error:error accessor:^{ accessor(intent.URL); }];
}
- (void)coordinateWritingItemAtURL:(NSURL *)url options:(NSUInteger)options error:(NSError **)error byAccessor:(void (^)(NSURL *))accessor {
    if (!accessor) mineRaise(NSInvalidArgumentException, @"A file coordination accessor is required");
    NSFileAccessIntent *intent = [NSFileAccessIntent writingIntentWithURL:url options:options];
    [self mineCoordinate:@[intent] generation:__atomic_load_n(&_cancelGeneration, __ATOMIC_RELAXED) error:error accessor:^{ accessor(intent.URL); }];
}
- (void)coordinateReadingItemAtURL:(NSURL *)readingURL options:(NSUInteger)readingOptions writingItemAtURL:(NSURL *)writingURL options:(NSUInteger)writingOptions error:(NSError **)error byAccessor:(void (^)(NSURL *,NSURL *))accessor {
    if (!accessor) mineRaise(NSInvalidArgumentException, @"A file coordination accessor is required");
    NSFileAccessIntent *read = [NSFileAccessIntent readingIntentWithURL:readingURL options:readingOptions];
    NSFileAccessIntent *write = [NSFileAccessIntent writingIntentWithURL:writingURL options:writingOptions];
    [self mineCoordinate:@[read,write] generation:__atomic_load_n(&_cancelGeneration, __ATOMIC_RELAXED) error:error accessor:^{ accessor(read.URL,write.URL); }];
}
- (void)coordinateWritingItemAtURL:(NSURL *)url options:(NSUInteger)options writingItemAtURL:(NSURL *)otherURL options:(NSUInteger)otherOptions error:(NSError **)error byAccessor:(void (^)(NSURL *,NSURL *))accessor {
    if (!accessor) mineRaise(NSInvalidArgumentException, @"A file coordination accessor is required");
    NSFileAccessIntent *first = [NSFileAccessIntent writingIntentWithURL:url options:options];
    NSFileAccessIntent *second = [NSFileAccessIntent writingIntentWithURL:otherURL options:otherOptions];
    [self mineCoordinate:@[first,second] generation:__atomic_load_n(&_cancelGeneration, __ATOMIC_RELAXED) error:error accessor:^{ accessor(first.URL,second.URL); }];
}
- (void)prepareForReadingItemsAtURLs:(NSArray *)readingURLs options:(NSUInteger)readingOptions writingItemsAtURLs:(NSArray *)writingURLs options:(NSUInteger)writingOptions error:(NSError **)error byAccessor:(void (^)(void (^)(void)))accessor {
    if (!accessor) mineRaise(NSInvalidArgumentException, @"A file coordination accessor is required");
    if (readingOptions & NSFileCoordinatorReadingResolvesSymbolicLink) mineRaise(NSInvalidArgumentException,@"Batch coordination does not accept resolvesSymbolicLink");
    NSMutableArray *intents = [NSMutableArray array];
    for (NSURL *url in readingURLs) [intents addObject:[NSFileAccessIntent readingIntentWithURL:url
        options:readingOptions & ~NSFileCoordinatorReadingForUploading]];
    for (NSURL *url in writingURLs) [intents addObject:[NSFileAccessIntent writingIntentWithURL:url options:writingOptions]];
    for (NSFileAccessIntent *intent in intents) {
        struct stat info;
        if (!lstat(intent.URL.fileSystemRepresentation, &info) && S_ISDIR(info.st_mode)) {
            if (error) *error = coordError(ENOTSUP, intent.URL.path, @"Recursive directory batch reservations are not implemented");
            return;
        }
    }
    @synchronized(self) { if (_batchLocks) mineRaise(NSInvalidArgumentException,@"A prepared batch is already active on this coordinator"); }
    uint64_t generation = __atomic_load_n(&_cancelGeneration, __ATOMIC_RELAXED);
    [self mineCoordinate:intents generation:generation error:error accessor:^{
        MineCoordReply *done = [[[MineCoordReply alloc] init] autorelease];
        @synchronized(self) { _batchLocks = [heldLocks() copy]; }
        @try {
            accessor(^{ [done completeWithError:nil exception:nil reacquirer:NULL]; });
            /* Cancellation cannot release an already granted lease while its caller is
               still accessing files. The completion block ends the prepared batch. */
            pthread_mutex_lock(&done->mutex);
            while (!done->done) pthread_cond_wait(&done->condition, &done->mutex);
            pthread_mutex_unlock(&done->mutex);
        } @finally {
            @synchronized(self) { [_batchLocks release]; _batchLocks = nil; }
        }
    }];
}
- (void)coordinateAccessWithIntents:(NSArray *)intents queue:(NSOperationQueue *)queue byAccessor:(void (^)(NSError *))accessor {
    if (!queue || !accessor) mineRaise(NSInvalidArgumentException,@"Asynchronous coordination needs a queue and accessor");
    NSArray *owned = [[intents copy] autorelease];
    uint64_t generation = __atomic_load_n(&_cancelGeneration, __ATOMIC_RELAXED);
    [queue addOperationWithBlock:^{
        NSError *error = nil;
        BOOL ran = [self mineCoordinate:owned generation:generation error:&error accessor:^{ accessor(nil); }];
        if (!ran) accessor(error);
    }];
}
- (void)itemAtURL:(NSURL *)url willMoveToURL:(NSURL *)newURL {
    /* Mine currently has no macOS App Sandbox extension issuer. For ordinary local
       access this announcement has no external effect, as on unsandboxed macOS. */
    NSError *error = nil;
    if (!canonicalPath(url, NO, &error) || !canonicalPath(newURL, NO, &error))
        mineRaise(NSInvalidArgumentException, error.localizedDescription);
}
- (void)itemAtURL:(NSURL *)url didMoveToURL:(NSURL *)newURL {
    NSError *error = nil; NSString *path = canonicalPath(url, NO, &error);
    if (!path || !canonicalPath(newURL, NO, &error)) mineRaise(NSInvalidArgumentException, error.localizedDescription);
    [self mineMovePresentersAtPath:path fromURL:url toURL:newURL];
    [self mineMoveRemoteAtPath:path fromURL:url toURL:newURL];
}
- (void)mineMovePresentersAtPath:(NSString *)path fromURL:(NSURL *)url toURL:(NSURL *)newURL {
    NSError *error = nil;
    for (id<NSFilePresenter> presenter in registeredPresenters()) {
        if (presenter == _presenter || !presenter.presentedItemURL) continue;
        NSString *presented = canonicalPath(presenter.presentedItemURL, NO, &error);
        if (!presented) continue;
        BOOL exact = [path isEqual:presented];
        BOOL contained = childOf(presented, path);
        if (!exact && !contained && !childOf(path,presented)) continue;
        NSURL *destination = newURL;
        if (contained && !exact) destination = [NSURL fileURLWithPath:[newURL.path stringByAppendingString:[presented substringFromIndex:path.length]]];
        queuePresenter(presenter, ^{
            if ((exact || contained) && [presenter respondsToSelector:@selector(presentedItemDidMoveToURL:)]) [presenter presentedItemDidMoveToURL:destination];
            else if (!exact && [presenter respondsToSelector:@selector(presentedSubitemAtURL:didMoveToURL:)]) [presenter presentedSubitemAtURL:url didMoveToURL:newURL];
            NSError *failure = nil;
            if (!writeMarker(presenter, &failure)) mineRaise(NSInternalInconsistencyException, failure.localizedDescription);
        });
    }
}
- (void)itemAtURL:(NSURL *)url didChangeUbiquityAttributes:(NSSet *)attributes {
    (void)url; (void)attributes;
    mineRaise(NSInvalidArgumentException,@"Ubiquitous file provider notifications require a provider service");
}
- (NSDictionary *)mineReadRemote:(int)fd generation:(uint64_t)generation error:(NSError **)error {
    while (![self mineCancelled:generation]) {
        struct pollfd read = {fd, POLLIN, 0};
        int ready = poll(&read, 1, 20);
        if (!ready || (ready < 0 && errno == EINTR)) continue;
        if (ready > 0) {
            NSDictionary *message = receivePresenterMessage(fd);
            if (message) return message;
        }
        *error = coordError(errno, nil, nil);
        return nil;
    }
    *error = cancelError();
    return nil;
}

- (BOOL)minePrepareRemote:(NSArray *)intents paths:(NSArray *)paths generation:(uint64_t)generation
                   leases:(NSMutableArray *)leases error:(NSError **)error {
    if (!paths.count) return YES;
    NSArray *processes = remotePresenterProcesses(paths, error);
    if (!processes) return NO;
    if (!processes.count) return YES;
    NSMutableArray *entries = [NSMutableArray arrayWithCapacity:intents.count];
    for (NSUInteger index = 0; index < intents.count; ++index) {
        NSFileAccessIntent *intent = intents[index];
        [entries addObject:@[paths[index], intent.URL.path, @(intent->_writing), @(intent->_options)]];
    }
    NSDictionary *request = @{@"op":@"prepare", @"intents":entries};
    for (NSNumber *process in processes) {
        if ([self mineCancelled:generation]) { *error = cancelError(); return NO; }
        pid_t pid = process.intValue;
        int fd = connectPresenter(pid);
        if (fd < 0) {
            int failure = errno;
            if (kill(pid, 0) && errno == ESRCH) continue;
            *error = coordError(failure, paths.firstObject, @"Cannot reach a registered file presenter");
            return NO;
        }
        BOOL granted = NO;
        @try {
            int failure = sendPresenterMessage(fd, request);
            if (failure) { *error = coordError(failure, paths.firstObject, nil); return NO; }
            NSDictionary *result = [self mineReadRemote:fd generation:generation error:error];
            if (!result) return NO;
            *error = presenterResultError(result);
            if (*error) return NO;
            [leases addObject:@(fd)];
            granted = YES;
        } @finally { if (!granted) close(fd); }
    }
    return YES;
}

- (void)mineFinishRemote:(MineCoordGroup *)group accessed:(BOOL)accessed {
    for (NSNumber *lease in group->leases.reverseObjectEnumerator) {
        int fd = lease.intValue;
        @try {
            for (NSDictionary *change in group->versionChanges) {
                if (![group->paths containsObject:change[@"path"]]) continue;
                int failure = sendPresenterMessage(fd, change);
                if (failure) NSLog(@"File presenter version notification failed: %d", failure);
            }
            sendPresenterMessage(fd, @{@"op":@"finish", @"accessed":@(accessed)});
        }
        @finally { close(fd); }
    }
}

- (void)mineMoveRemoteAtPath:(NSString *)path fromURL:(NSURL *)url toURL:(NSURL *)newURL {
    NSDictionary *request = @{@"op":@"move", @"path":path, @"from":url.path, @"to":newURL.path};
    for (struct MineCoordAccessor *scope = activeAccessor; scope; scope = scope->previous) {
        if (scope->coordinator != self || ![scope->group->paths containsObject:path]) continue;
        for (NSNumber *lease in scope->group->leases) {
            int failure = sendPresenterMessage(lease.intValue, request);
            if (failure) NSLog(@"File presenter move failed: %d", failure);
        }
        return;
    }
    NSError *error = nil;
    for (NSNumber *process in remotePresenterProcesses(@[path], &error)) {
        pid_t pid = process.intValue;
        int fd = connectPresenter(pid);
        if (fd < 0) {
            if (!kill(pid, 0) || errno != ESRCH) NSLog(@"File presenter move could not reach process %d", pid);
            continue;
        }
        @try {
            int failure = sendPresenterMessage(fd, request);
            if (failure) NSLog(@"File presenter move for process %d failed: %d", pid, failure);
        } @finally { close(fd); }
    }
    if (error) NSLog(@"File presenter move: %@", error.localizedDescription);
}

- (void)mineReceivePresenterMove:(NSDictionary *)message {
    id path = message[@"path"], from = message[@"from"], to = message[@"to"];
    if ([path isKindOfClass:NSString.class] && [path isAbsolutePath] &&
        [from isKindOfClass:NSString.class] && [from isAbsolutePath] &&
        [to isKindOfClass:NSString.class] && [to isAbsolutePath])
        [self mineMovePresentersAtPath:path fromURL:[NSURL fileURLWithPath:from]
                               toURL:[NSURL fileURLWithPath:to]];
}

- (void)mineServePresenterPeer:(int)fd {
    _presenterPeerFD = fd;
    NSDictionary *request = receivePresenterMessage(fd);
    id kind = request[@"op"];
    if ([kind isEqual:@"move"]) {
        [self mineReceivePresenterMove:request];
        return;
    }
    if ([kind isEqual:@"version"]) {
        notifyVersionPresenters(request);
        return;
    }
    NSMutableArray *intents = [NSMutableArray array], *paths = [NSMutableArray array];
    if (![kind isEqual:@"prepare"] || !decodePresenterIntents(request[@"intents"], intents, paths)) {
        if (request) sendPresenterResult(fd, coordError(EPROTO, nil, nil));
        return;
    }
    NSMutableArray *replies = [NSMutableArray array], *notifications = [NSMutableArray array];
    NSMutableArray *changes = [NSMutableArray array];
    NSError *error = nil;
    BOOL accessed = NO;
    @try {
        @try {
            [self minePreparePresenters:intents paths:paths generation:0 replies:replies
                           notifications:notifications error:&error];
        } @catch (NSException *exception) {
            error = coordError(EIO, paths.firstObject, exception.reason);
        }
        if (!error && !sendPresenterResult(fd, nil)) {
            NSDictionary *message;
            while ((message = receivePresenterMessage(fd))) {
                id operation = message[@"op"];
                if ([operation isEqual:@"move"] || [operation isEqual:@"version"]) {
                    [changes addObject:message];
                    continue;
                }
                accessed = [message[@"op"] isEqual:@"finish"] && [message[@"accessed"] isEqual:@YES];
                break;
            }
        }
    } @finally { reacquirePresenters(replies); }
    if (error) sendPresenterResult(fd, error);
    for (NSDictionary *change in changes) {
        if ([change[@"op"] isEqual:@"move"]) [self mineReceivePresenterMove:change];
        else notifyVersionPresenters(change);
    }
    if (accessed) notifyPresenters(notifications);
}
- (void)dealloc { [_presenter release]; [_purposeIdentifier release]; [_batchLocks release]; [super dealloc]; }
@end
