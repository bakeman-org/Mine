/* SPDX-License-Identifier: MIT -- retain a file description for random-access format readers. */
#import <Foundation/Foundation.h>
#import <MediaToolbox/MediaToolbox.h>
#import "ReaderInternal.h"
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <sys/stat.h>
#include <unistd.h>

@interface MineMTByteSource : NSObject {
@public int fd;
    NSString *path;
}
@end
@implementation MineMTByteSource
- (id)init { if ((self = [super init])) fd = -1; return self; }
- (void)dealloc { if (fd >= 0) close(fd); [path release]; [super dealloc]; }
@end
static MineMTByteSource *source(MTPluginByteSourceRef stream) {
    return [(id)stream isKindOfClass:MineMTByteSource.class] ? (MineMTByteSource *)stream : nil;
}
CFTypeID MTPluginByteSourceGetTypeID(void) { return (CFTypeID)MineMTByteSource.class; }
MTPluginByteSourceRef MineMTCreateFileByteSource(NSURL *url, int fd) {
    struct stat st;
    if (!url.isFileURL || fd < 0 || fstat(fd, &st) || !S_ISREG(st.st_mode)) return NULL;
    int copy = fcntl(fd, F_DUPFD_CLOEXEC, 0);
    if (copy < 0) return NULL;
    MineMTByteSource *value = [MineMTByteSource new];
    if (!value) { close(copy); return NULL; }
    value->fd = copy;
    value->path = [[url.path stringByStandardizingPath] copy];
    return (MTPluginByteSourceRef)value;
}
int64_t MTPluginByteSourceGetLength(MTPluginByteSourceRef stream) {
    MineMTByteSource *value = source(stream);
    struct stat st;
    return value && !fstat(value->fd, &st) ? st.st_size : -1;
}
OSStatus MTPluginByteSourceRead(MTPluginByteSourceRef stream, size_t requested, int64_t position, void *buffer, size_t *readOut) {
    if (!readOut) return -50;
    *readOut = 0;
    MineMTByteSource *value = source(stream);
    if (!value || position < 0 || (requested && !buffer) || requested > (uint64_t)(INT64_MAX-position)) return -50;
    while (*readOut < requested) {
        size_t size = requested - *readOut;
        if (size > SSIZE_MAX) size = SSIZE_MAX;
        ssize_t got = pread(value->fd, (unsigned char *)buffer + *readOut, size, position + *readOut);
        if (got < 0 && errno == EINTR) continue;
        if (got < 0) return -36; // ioErr
        if (!got) return kMTPluginByteSourceError_EndOfStream;
        *readOut += (size_t)got;
    }
    return 0;
}
CFStringRef MTPluginByteSourceCopyFileName(MTPluginByteSourceRef stream) {
    MineMTByteSource *value = source(stream);
    return value ? (CFStringRef)[value->path.lastPathComponent copy] : NULL;
}
static NSString *relativePath(MineMTByteSource *value, CFStringRef relative) {
    NSString *name = (NSString *)relative;
    if (!value || ![name isKindOfClass:NSString.class] || !name.length || [name isAbsolutePath]) return nil;
    return [[value->path.stringByDeletingLastPathComponent stringByAppendingPathComponent:name] stringByStandardizingPath];
}
OSStatus MTPluginByteSourceCopyFileNamesInRelativeDirectory(MTPluginByteSourceRef stream, CFStringRef name,
        CFIndex *count, const void *option1, const void *option2, const void *option3, CFArrayRef *out) {
    if (!count || !out) return -50;
    *count = 0; *out = NULL;
    NSString *path = relativePath(source(stream), name);
    if (!path) return -50;
    if (option1 || option2 || option3) return -4;
    NSArray *entries = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:path error:NULL];
    if (!entries) return -43;
    NSMutableArray *files = [NSMutableArray array];
    for (NSString *entry in entries) {
        BOOL dir = NO;
        if ([[NSFileManager defaultManager] fileExistsAtPath:[path stringByAppendingPathComponent:entry] isDirectory:&dir] && !dir)
            [files addObject:entry];
    }
    *out = (CFArrayRef)[[files sortedArrayUsingSelector:@selector(compare:)] copy];
    *count = CFArrayGetCount(*out);
    return 0;
}
OSStatus MTPluginByteSourceCreateAuxiliaryByteSource(MTPluginByteSourceRef stream, CFStringRef name,
                                                   CFDictionaryRef options, MTPluginByteSourceRef *out) {
    if (!out) return -50;
    *out = NULL;
    NSString *path = relativePath(source(stream), name);
    if (!path) return -50;
    if (options && (![(id)options isKindOfClass:NSDictionary.class] || CFDictionaryGetCount(options))) return -4;
    int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    if (fd < 0) return errno == ENOENT ? -43 : -36;
    *out = MineMTCreateFileByteSource([NSURL fileURLWithPath:path], fd);
    close(fd);
    return *out ? 0 : -50;
}
