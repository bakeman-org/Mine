/* SPDX-License-Identifier: MIT */
#import "MetadataCatalog.h"
#include <sqlite3.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <string.h>
#include <unistd.h>

NSString *mine_metadata_catalog_directory(void) {
    NSString *base = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    return [[base stringByAppendingPathComponent:@"org.mine.Spotlight"] stringByStandardizingPath];
}

NSString *mine_metadata_writable_catalog_directory(void) {
    NSString *directory = mine_metadata_catalog_directory();
    if (!directory.length || ![NSFileManager.defaultManager createDirectoryAtPath:directory
                    withIntermediateDirectories:YES attributes:@{NSFilePosixPermissions:@0700} error:NULL]) return nil;
    struct stat info;
    if (lstat(directory.fileSystemRepresentation,&info) || !S_ISDIR(info.st_mode) ||
        info.st_uid != getuid() || (info.st_mode & 0077)) return nil;
    return directory;
}

// This stamp describes a directory's name set, never the contents or
// attributes of the files it lists. All integers have the same guest ABI
// on x86-64 and ARM64.
typedef struct {
    int64_t device, inode, mtime, mtimeNS, ctime, ctimeNS;
} CatalogStamp;

static CatalogStamp catalogStamp(const struct stat *status) {
    return (CatalogStamp){status->st_dev, status->st_ino, status->st_mtimespec.tv_sec,
        status->st_mtimespec.tv_nsec, status->st_ctimespec.tv_sec, status->st_ctimespec.tv_nsec};
}

static NSArray *decodeEntries(NSData *data) {
    if (!data.length) return @[];
    NSMutableArray *entries = [NSMutableArray array];
    const unsigned char *cursor = data.bytes, *end = cursor + data.length;
    while (cursor < end) {
        unsigned char type = *cursor++;
        const unsigned char *next = memchr(cursor, 0, (size_t)(end - cursor));
        if (!next || next == cursor || memchr(cursor, '/', (size_t)(next - cursor)) || *cursor == '.')
            return nil;
        NSString *name = [[NSString alloc] initWithBytes:cursor length:(NSUInteger)(next - cursor)
                                               encoding:NSUTF8StringEncoding];
        if (name) {
            [entries addObject:@[name, @(type)]];
            [name release];
        }
        cursor = next + 1;
    }
    return entries;
}

static NSData *readNames(NSString *path, const CatalogStamp *expected, BOOL *stable) {
    int fd = open(path.fileSystemRepresentation, O_RDONLY|O_CLOEXEC|O_DIRECTORY|O_NOFOLLOW);
    if (fd < 0) return nil;
    DIR *directory = fdopendir(fd);
    if (!directory) { close(fd); return nil; }
    NSMutableData *entries = [NSMutableData data];
    BOOL valid = NO;
    *stable = NO;
    @try {
        struct stat before, after, current;
        if (fstat(fd, &before)) return nil;
        for (;;) {
            errno = 0;
            const struct dirent *entry = readdir(directory);
            if (!entry) { valid = !errno; break; }
            if (entry->d_name[0] == '.') continue;
            unsigned char type = entry->d_type;
            [entries appendBytes:&type length:1];
            [entries appendBytes:entry->d_name length:strlen(entry->d_name) + 1];
        }
        if (valid && !fstat(fd, &after) && !lstat(path.fileSystemRepresentation, &current)) {
            CatalogStamp start = catalogStamp(&before), finish = catalogStamp(&after),
                         named = catalogStamp(&current);
            *stable = !memcmp(expected, &start, sizeof(start)) && !memcmp(&start, &finish, sizeof(start)) &&
                      !memcmp(&finish, &named, sizeof(finish));
        }
    } @finally { closedir(directory); }
    return valid ? entries : nil;
}

static int execute(sqlite3 *db, const char *sql) { return sqlite3_exec(db, sql, NULL, NULL, NULL); }

@implementation MineMetadataCatalog {
    sqlite3 *_db;
    sqlite3_stmt *_getDirectory, *_putDirectory, *_putRoot;
    NSMutableArray *_pending;
    NSUInteger _pendingBytes;
}
- (instancetype)init {
    if (!(self = [super init])) return nil;
    NSString *directory = mine_metadata_writable_catalog_directory();
    if (!directory) return self;
    NSString *path = [directory stringByAppendingPathComponent:@"catalog-v1.sqlite3"];
    if (sqlite3_open_v2(path.fileSystemRepresentation,&_db,SQLITE_OPEN_READWRITE|SQLITE_OPEN_CREATE|SQLITE_OPEN_NOFOLLOW,NULL)
        != SQLITE_OK) { sqlite3_close(_db); _db = NULL; return self; }
    sqlite3_busy_timeout(_db,80);
    if (execute(_db,"PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA max_page_count=16384;"
        "CREATE TABLE IF NOT EXISTS directories (path TEXT PRIMARY KEY, stamp BLOB NOT NULL, names BLOB NOT NULL) WITHOUT ROWID;"
        "CREATE TABLE IF NOT EXISTS roots (path TEXT PRIMARY KEY, local INTEGER NOT NULL) WITHOUT ROWID;") ||
        sqlite3_prepare_v2(_db,"SELECT names FROM directories WHERE path=?1 AND stamp=?2",-1,&_getDirectory,NULL) ||
        sqlite3_prepare_v2(_db,"INSERT OR REPLACE INTO directories VALUES (?1,?2,?3)",-1,&_putDirectory,NULL) ||
        sqlite3_prepare_v2(_db,"INSERT INTO roots VALUES (?1,?2) ON CONFLICT(path) DO UPDATE SET local=?2 "
                               "WHERE local<>?2",-1,&_putRoot,NULL)) {
        sqlite3_finalize(_getDirectory); sqlite3_finalize(_putDirectory); sqlite3_finalize(_putRoot);
        _getDirectory = _putDirectory = _putRoot = NULL;
        sqlite3_close(_db); _db = NULL;
        return self;
    }
    _pending = [NSMutableArray new];
    return self;
}
- (NSArray *)entriesAtPath:(NSString *)path stamp:(const struct stat *)status {
    CatalogStamp stamp = catalogStamp(status);
    const char *file = path.fileSystemRepresentation;
    if (_getDirectory && !access(file,R_OK|X_OK)) {
        sqlite3_bind_text(_getDirectory,1,file,-1,SQLITE_TRANSIENT);
        sqlite3_bind_blob(_getDirectory,2,&stamp,sizeof(stamp),SQLITE_TRANSIENT);
        NSArray *cached = nil;
        if (sqlite3_step(_getDirectory) == SQLITE_ROW) {
            const void *bytes = sqlite3_column_blob(_getDirectory,0);
            int length = sqlite3_column_bytes(_getDirectory,0);
            NSData *record = [NSData dataWithBytes:bytes length:(NSUInteger)length];
            cached = decodeEntries(record);
        }
        sqlite3_reset(_getDirectory);
        sqlite3_clear_bindings(_getDirectory);
        if (cached) return cached;
    }
    BOOL stable = NO;
    NSData *names = readNames(path,&stamp,&stable);
    if (!names) return nil;
    if (_pending && stable && names.length <= 4 * 1024 * 1024) {
        if (_pendingBytes + names.length > 4 * 1024 * 1024) [self flush];
        [_pending addObject:@[path, [NSData dataWithBytes:&stamp length:sizeof(stamp)], names]];
        _pendingBytes += names.length;
        if (_pending.count >= 48) [self flush];
    }
    return decodeEntries(names);
}
- (void)flush {
    if (!_pending.count) return;
    if (execute(_db,"BEGIN IMMEDIATE") == SQLITE_OK) {
        int status = SQLITE_DONE;
        for (NSArray *record in _pending) {
            NSString *path = record[0];
            NSData *stamp = record[1], *names = record[2];
            sqlite3_bind_text(_putDirectory,1,path.fileSystemRepresentation,-1,SQLITE_TRANSIENT);
            sqlite3_bind_blob(_putDirectory,2,stamp.bytes,(int)stamp.length,SQLITE_TRANSIENT);
            if (names.length) sqlite3_bind_blob(_putDirectory,3,names.bytes,(int)names.length,SQLITE_TRANSIENT);
            else sqlite3_bind_zeroblob(_putDirectory,3,0);
            status = sqlite3_step(_putDirectory);
            sqlite3_reset(_putDirectory);
            sqlite3_clear_bindings(_putDirectory);
            if (status != SQLITE_DONE) break;
        }
        if (status != SQLITE_DONE || execute(_db,"COMMIT") != SQLITE_OK) execute(_db,"ROLLBACK");
    }
    [_pending removeAllObjects];
    _pendingBytes = 0;
}
- (void)registerRoot:(NSURL *)root {
    if (!_putRoot) return;
    NSNumber *local = nil;
    if (![root getResourceValue:&local forKey:NSURLVolumeIsLocalKey error:NULL] || !local) return;
    sqlite3_bind_text(_putRoot,1,root.fileSystemRepresentation,-1,SQLITE_TRANSIENT);
    sqlite3_bind_int(_putRoot,2,local.boolValue);
    sqlite3_step(_putRoot);
    sqlite3_reset(_putRoot);
    sqlite3_clear_bindings(_putRoot);
}
- (NSArray *)indexedRootsLocal:(BOOL)local remote:(BOOL)remote {
    NSMutableArray *paths = [NSMutableArray array];
    if (!_db) return paths;
    sqlite3_stmt *read = NULL;
    if (sqlite3_prepare_v2(_db,"SELECT path FROM roots WHERE (local=1 AND ?1) OR (local=0 AND ?2)",
                          -1,&read,NULL) == SQLITE_OK) {
        sqlite3_bind_int(read,1,local);
        sqlite3_bind_int(read,2,remote);
        while (sqlite3_step(read) == SQLITE_ROW) {
            const unsigned char *text = sqlite3_column_text(read,0);
            NSString *path = text ? [NSString stringWithUTF8String:(const char *)text] : nil;
            if (path.isAbsolutePath) [paths addObject:path];
        }
    }
    sqlite3_finalize(read);
    return paths;
}
- (void)dealloc {
    [_pending release];
    sqlite3_finalize(_getDirectory); sqlite3_finalize(_putDirectory); sqlite3_finalize(_putRoot);
    sqlite3_close(_db);
    [super dealloc];
}
@end
