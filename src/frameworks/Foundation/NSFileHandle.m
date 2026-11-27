/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSFileHandle.h>
#import <Foundation/NSPathUtilities.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
NSExceptionName const NSFileHandleOperationException = @"NSFileHandleOperationException";
static void fileException(int status) {
    NSError *e = nil;
    mineFileError(&e, nil, status, NO);
    @throw [NSException exceptionWithName:NSFileHandleOperationException
                                   reason:e.localizedDescription
                                 userInfo:@{NSUnderlyingErrorKey : e}];
}
@implementation NSFileHandle {
    int _descriptor;
    BOOL _closed, _owns;
}
+ (instancetype)mineOpen:(NSString *)path mode:(int)flags error:(NSError **)error {
    const char *p = path.fileSystemRepresentation;
    int fd = p ? open(p, flags | O_CLOEXEC) : -1;
    if (fd < 0) {
        mineFileError(error, path, p ? errno : EINVAL, flags != O_RDONLY);
        return nil;
    }
    return [[[self alloc] initWithFileDescriptor:fd closeOnDealloc:YES] autorelease];
}
+ (instancetype)fileHandleForReadingAtPath:(NSString *)path {
    return [self mineOpen:path mode:O_RDONLY error:NULL];
}
+ (instancetype)fileHandleForWritingAtPath:(NSString *)path {
    return [self mineOpen:path mode:O_WRONLY error:NULL];
}
+ (instancetype)fileHandleForUpdatingAtPath:(NSString *)path {
    return [self mineOpen:path mode:O_RDWR error:NULL];
}
+ (instancetype)fileHandleForReadingFromURL:(NSURL *)url error:(NSError **)error {
    return [self mineOpen:url.fileSystemRepresentation ? url.path : nil mode:O_RDONLY error:error];
}
+ (instancetype)fileHandleForWritingToURL:(NSURL *)url error:(NSError **)error {
    return [self mineOpen:url.fileSystemRepresentation ? url.path : nil mode:O_WRONLY error:error];
}
+ (instancetype)fileHandleForUpdatingURL:(NSURL *)url error:(NSError **)error {
    return [self mineOpen:url.fileSystemRepresentation ? url.path : nil mode:O_RDWR error:error];
}
+ (NSFileHandle *)mineStandard:(int)which {
    static NSFileHandle *handles[4];
    @synchronized([NSFileHandle class]) {
        if (!handles[which]) {
            int fd = which == 3 ? open("/dev/null", O_RDWR | O_CLOEXEC) : which;
            if (fd < 0)
                return nil;
            handles[which] = [[NSFileHandle alloc] initWithFileDescriptor:fd
                                                           closeOnDealloc:which == 3];
        }
        return handles[which];
    }
}
+ (NSFileHandle *)fileHandleWithStandardInput {
    return [self mineStandard:0];
}
+ (NSFileHandle *)fileHandleWithStandardOutput {
    return [self mineStandard:1];
}
+ (NSFileHandle *)fileHandleWithStandardError {
    return [self mineStandard:2];
}
+ (NSFileHandle *)fileHandleWithNullDevice {
    return [self mineStandard:3];
}
- (instancetype)initWithFileDescriptor:(int)fd {
    return [self initWithFileDescriptor:fd closeOnDealloc:NO];
}
- (instancetype)initWithFileDescriptor:(int)fd closeOnDealloc:(BOOL)owns {
    if (fd < 0) {
        [self release];
        return nil;
    }
    if ((self = [super init])) {
        _descriptor = fd;
        _owns = owns;
    }
    return self;
}
- (int)fileDescriptor {
    if (_closed)
        fileException(EBADF);
    return _descriptor;
}
- (NSData *)mineRead:(NSUInteger)limit once:(BOOL)once {
    int fd = self.fileDescriptor;
    NSMutableData *result = [NSMutableData data];
    uint8_t buf[16384];
    while (result.length < limit) {
        NSUInteger n = limit - result.length;
        if (n > sizeof(buf))
            n = sizeof(buf);
        ssize_t got = read(fd, buf, n);
        if (got < 0) {
            if (errno == EINTR)
                continue;
            fileException(errno);
        }
        if (!got)
            break;
        [result appendBytes:buf length:got];
        if (once)
            break;
    }
    return [[result copy] autorelease];
}
- (NSData *)readDataOfLength:(NSUInteger)n {
    return [self mineRead:n once:NO];
}
- (NSData *)readDataToEndOfFile {
    return [self mineRead:NSUIntegerMax once:NO];
}
- (NSData *)availableData {
    struct stat st;
    if (fstat(self.fileDescriptor, &st))
        fileException(errno);
    return [self mineRead:NSUIntegerMax once:!S_ISREG(st.st_mode)];
}
static void fileHandleError(NSException *exception,NSError **error) {
    if (![exception.name isEqual:NSFileHandleOperationException]) @throw exception;
    if (error) *error=exception.userInfo[NSUnderlyingErrorKey];
}
- (NSData *)readDataUpToLength:(NSUInteger)length error:(NSError **)error {
    @try {
        struct stat st;
        if (fstat(self.fileDescriptor,&st)) fileException(errno);
        return [self mineRead:length once:!S_ISREG(st.st_mode)];
    } @catch (NSException *e) {
        fileHandleError(e,error);
        return nil;
    }
}
- (BOOL)seekToOffset:(unsigned long long)offset error:(NSError **)error {
    @try {
        [self seekToFileOffset:offset];
        return YES;
    } @catch (NSException *e) {
        fileHandleError(e,error);
        return NO;
    }
}
- (NSData *)readToEndReturningError:(NSError **)error {
    @try { NSData *data=[self readDataToEndOfFile];return data.length ? data : nil; }
    @catch (NSException *e) { fileHandleError(e,error);return nil; }
}
- (BOOL)writeData:(NSData *)data error:(NSError **)error {
    @try { [self writeData:data];return YES; } @catch (NSException *e) { fileHandleError(e,error);return NO; }
}
- (BOOL)seekToEndReturningOffset:(unsigned long long *)offset error:(NSError **)error {
    @try { unsigned long long end=[self seekToEndOfFile];if(offset)*offset=end;return YES; }
    @catch (NSException *e) { fileHandleError(e,error);return NO; }
}
static void writeFileBytes(int fd,const void *bytes,NSUInteger left) {
    const uint8_t *p=bytes;
    while (left) {
        ssize_t n=write(fd,p,left>SSIZE_MAX ? SSIZE_MAX : left);
        if (n<0 && errno==EINTR) continue;
        if (n<=0) fileException(n ? errno : EIO);
        p+=n;
        left-=n;
    }
}
- (void)writeData:(NSData *)data {
    writeFileBytes(self.fileDescriptor,data.bytes,data.length);
}
- (BOOL)mineWriteBytes:(const void *)bytes length:(NSUInteger)length error:(NSError **)error {
    @try { writeFileBytes(self.fileDescriptor,bytes,length); return YES; }
    @catch (NSException *exception) { fileHandleError(exception,error); return NO; }
}
- (unsigned long long)offsetInFile {
    off_t n = lseek(self.fileDescriptor, 0, SEEK_CUR);
    if (n < 0)
        fileException(errno);
    return n;
}
- (unsigned long long)seekToEndOfFile {
    off_t n = lseek(self.fileDescriptor, 0, SEEK_END);
    if (n < 0)
        fileException(errno);
    return n;
}
- (void)seekToFileOffset:(unsigned long long)n {
    if (n > INT64_MAX)
        fileException(EINVAL);
    if (lseek(self.fileDescriptor, n, SEEK_SET) < 0)
        fileException(errno);
}
- (void)truncateFileAtOffset:(unsigned long long)n {
    if (n > INT64_MAX)
        fileException(EINVAL);
    if (ftruncate(self.fileDescriptor, n))
        fileException(errno);
}
- (void)synchronizeFile {
    if (fsync(self.fileDescriptor))
        fileException(errno);
}
- (void)closeFile {
    if (!_closed) {
        _closed = YES;
        if (close(_descriptor))
            fileException(errno);
    }
}
- (void)dealloc {
    if (_owns && !_closed)
        close(_descriptor);
    [super dealloc];
}
@end
@implementation NSPipe
+ (instancetype)pipe {
    return [[[self alloc] init] autorelease];
}
- (instancetype)init {
    if ((self = [super init])) {
        int pair[2];
        if (pipe(pair)) {
            [self release];
            return nil;
        }
        fcntl(pair[0], F_SETFD, FD_CLOEXEC);
        fcntl(pair[1], F_SETFD, FD_CLOEXEC);
        _fileHandleForReading = [[NSFileHandle alloc] initWithFileDescriptor:pair[0]
                                                              closeOnDealloc:YES];
        _fileHandleForWriting = [[NSFileHandle alloc] initWithFileDescriptor:pair[1]
                                                              closeOnDealloc:YES];
    }
    return self;
}
- (void)dealloc {
    [_fileHandleForReading release];
    [_fileHandleForWriting release];
    [super dealloc];
}
@end
