/* SPDX-License-Identifier: MIT */
#import "MineBackgroundAssets.h"
#import "../Foundation/MineURLTransfer.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <time.h>
#include <unistd.h>
#include <charconv>
#include <string_view>

@interface MineAssetTransfer : NSObject <MineURLTransferClient> {
@public
    int fd;
    int64_t required, received, expected, reported;
    uint64_t lastReport;
    NSString *resumeFile;
    NSString *cancelFile;
    NSString *resource;
    NSString *validator;
    NSError *failure;
    void (^progress)(int64_t, int64_t, int64_t);
    BOOL tryingRange, canResume, retryWithoutRange;
}
@end

static NSString *responseValidator(NSHTTPURLResponse *response) {
    NSString *tag = [response valueForHTTPHeaderField:@"ETag"];
    if (tag.length >= 2 && [tag hasPrefix:@"\""] && [tag hasSuffix:@"\""]) return tag;
    return [response valueForHTTPHeaderField:@"Last-Modified"];
}

static BOOL parseRange(NSString *header, int64_t offset, int64_t *total) {
    std::string_view text(header.UTF8String ?: "");
    if (!text.starts_with("bytes ")) return NO;
    text.remove_prefix(6);
    int64_t start, end;
    const char *limit = text.data() + text.size();
    auto first = std::from_chars(text.data(), limit, start);
    if (first.ec != std::errc{} || first.ptr == limit || *first.ptr != '-' || start != offset)
        return NO;
    auto last = std::from_chars(first.ptr + 1, limit, end);
    if (last.ec != std::errc{} || last.ptr == limit || *last.ptr != '/' || end < start)
        return NO;
    auto size = std::from_chars(last.ptr + 1, limit, *total);
    return size.ec == std::errc{} && size.ptr == limit && *total > 0 && end == *total - 1;
}

static NSError *urlError(NSInteger code) {
    return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:nil];
}

static BOOL cancelled(NSString *path) {
    return access(path.fileSystemRepresentation, F_OK) == 0;
}

@implementation MineAssetTransfer
- (BOOL)reject:(NSError *)error {
    [failure release];
    failure = [error retain];
    return NO;
}
- (NSURLRequest *)mineWillSendRequest:(NSURLRequest *)request redirectResponse:(NSURLResponse *)response {
    if (cancelled(cancelFile)) return nil;
    if (!mineAssetIsHTTPS(request.URL)) {
        [self reject:urlError(NSURLErrorUnsupportedURL)];
        return nil;
    }
    NSMutableURLRequest *wire = [[request mutableCopy] autorelease];
    tryingRange = received > 0 && [resource isEqualToString:request.URL.absoluteString];
    [wire setValue:tryingRange ? [NSString stringWithFormat:@"bytes=%lld-", (long long)received] : nil
        forHTTPHeaderField:@"Range"];
    [wire setValue:tryingRange ? validator : nil forHTTPHeaderField:@"If-Range"];
    [wire setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    return wire;
}
- (BOOL)mineReceiveResponse:(NSURLResponse *)value {
    if (![value isKindOfClass:NSHTTPURLResponse.class])
        return [self reject:urlError(NSURLErrorBadServerResponse)];
    NSHTTPURLResponse *response = (NSHTTPURLResponse *)value;
    NSInteger status = response.statusCode;
    NSString *newValidator = responseValidator(response);
    NSString *encoding = [response valueForHTTPHeaderField:@"Content-Encoding"].lowercaseString;
    if (encoding.length && ![encoding isEqualToString:@"identity"])
        return [self reject:urlError(NSURLErrorBadServerResponse)];
    expected = response.expectedContentLength;
    if (tryingRange && status == 206) {
        if (!parseRange([response valueForHTTPHeaderField:@"Content-Range"], received, &expected) ||
            (newValidator.length && ![newValidator isEqualToString:validator])) {
            retryWithoutRange = YES;
            return [self reject:urlError(NSURLErrorCannotResume)];
        }
        newValidator = newValidator ?: validator;
    } else {
        if (tryingRange && status == 416) retryWithoutRange = YES;
        if (status < 200 || status >= 300 || status == 206)
            return [self reject:mineAssetError(BAErrorCodeDownloadFailedToStart,
                [NSString stringWithFormat:@"Asset server returned HTTP %ld.", (long)status], nil)];
        if (received && (ftruncate(fd, 0) || fsync(fd) || lseek(fd, 0, SEEK_SET) < 0))
            return [self reject:mineAssetFilesystemError()];
        received = 0;
    }

    if (required && expected >= 0 && expected != required)
        return [self reject:mineAssetError(BAErrorCodeDownloadInvalid,
            @"The asset response does not match the declared size.", nil)];
    if (required) expected = required;
    if (expected > received) {
        struct statvfs space;
        if (fstatvfs(fd, &space) == 0 && space.f_frsize &&
            ((uint64_t)(expected - received) - 1) / space.f_frsize >= space.f_bavail) {
            errno = ENOSPC;
            return [self reject:mineAssetFilesystemError()];
        }
    }

    NSString *ranges = [response valueForHTTPHeaderField:@"Accept-Ranges"].lowercaseString;
    canResume = newValidator.length && [response.URL.absoluteString length] &&
        (status == 206 || (status == 200 && [ranges isEqualToString:@"bytes"]));
    if (canResume) {
        NSDictionary *metadata = @{@"url": response.URL.absoluteString, @"validator": newValidator,
                                    @"total": @(expected)};
        NSError *error = nil;
        if (!mineAssetWritePlist(metadata, resumeFile, &error))
            return [self reject:error];
    } else {
        unlink(resumeFile.fileSystemRepresentation);
    }
    reported = received;
    return !cancelled(cancelFile);
}
- (BOOL)mineReceiveBytes:(const void *)bytes length:(NSUInteger)length {
    if (cancelled(cancelFile)) return NO;
    if (length > (uint64_t)(INT64_MAX - received) ||
        (expected >= 0 && (received > expected || length > (uint64_t)(expected - received))))
        return [self reject:urlError(NSURLErrorBadServerResponse)];
    const char *cursor = static_cast<const char *>(bytes);
    while (length) {
        ssize_t count = write(fd, cursor, length);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return [self reject:mineAssetFilesystemError()];
        cursor += count;
        length -= count;
        received += count;
    }
    uint64_t now = clock_gettime_nsec_np(CLOCK_MONOTONIC);
    if (progress && (received - reported >= 128 * 1024 ||
                     now - lastReport >= 100000000 || received == expected)) {
        progress(received - reported, received, expected);
        reported = received;
        lastReport = now;
    }
    return YES;
}
- (void)dealloc { [failure release]; [super dealloc]; }
@end

static NSError *runTransfer(BAURLDownload *download, uintptr_t handle, int fd,
    NSString *resumePath, NSString *cancelPath,
    void (^progress)(int64_t, int64_t, int64_t), BOOL *canResume, BOOL *retry) {
    struct stat info;
    if (fstat(fd, &info) != 0) return mineAssetFilesystemError();
    MineAssetTransfer *reader = [[[MineAssetTransfer alloc] init] autorelease];
    reader->fd = fd;
    reader->required = download.mineFileSize;
    reader->expected = -1;
    reader->resumeFile = resumePath;
    reader->cancelFile = cancelPath;
    reader->progress = progress;
    NSDictionary *resume = info.st_size > 0 ? mineAssetReadPlist(resumePath) : nil;
    BOOL isGET = [download.mineRequest.HTTPMethod isEqualToString:@"GET"] && !download.mineRequest.HTTPBody;
    if (isGET && [resume[@"validator"] isKindOfClass:NSString.class] && [resume[@"validator"] length] &&
        [resume[@"url"] isKindOfClass:NSString.class] &&
        mineAssetIsHTTPS([NSURL URLWithString:resume[@"url"]]) &&
        [resume[@"total"] isKindOfClass:NSNumber.class] && info.st_size > 0 &&
        ([resume[@"total"] longLongValue] < 0 || info.st_size <= [resume[@"total"] longLongValue])) {
        reader->received = info.st_size;
        reader->resource = resume[@"url"];
        reader->validator = resume[@"validator"];
        reader->canResume = YES;
        if (lseek(fd, info.st_size, SEEK_SET) < 0) return mineAssetFilesystemError();
    } else if (info.st_size && (ftruncate(fd, 0) || fsync(fd))) {
        return mineAssetFilesystemError();
    }
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    if (download.mineRequest.timeoutInterval > 0)
        config.timeoutIntervalForRequest = download.mineRequest.timeoutInterval;
    NSError *error = nil;
    mineURLTransfer(download.mineRequest, config, handle, reader, NULL, &error);
    error = reader->failure ?: error;
    if (cancelled(cancelPath)) return urlError(NSURLErrorCancelled);
    if (!error && reader->expected >= 0 && reader->received != reader->expected)
        error = urlError(NSURLErrorNetworkConnectionLost);
    if (!error && fsync(fd) != 0) error = mineAssetFilesystemError();
    if (!error && progress && reader->received > reader->reported)
        progress(reader->received - reader->reported, reader->received, reader->expected);
    *retry = reader->retryWithoutRange;
    *canResume = isGET && reader->canResume && reader->received > 0;
    return error;
}

NSError *mineTransferAsset(BAURLDownload *download, uintptr_t handle, NSString *partialPath,
    NSString *resumePath, NSString *cancelPath, void (^progress)(int64_t, int64_t, int64_t),
    BOOL *paused) {
    *paused = NO;
    NSError *error = nil;
    BOOL canResume = NO, retry = NO;
    int fd = open(partialPath.fileSystemRepresentation, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    if (fd < 0) return mineAssetFilesystemError();
    @try {
        error = runTransfer(download, handle, fd, resumePath, cancelPath, progress, &canResume, &retry);
        if (retry) {
            canResume = NO;
            if (ftruncate(fd, 0) || fsync(fd) || lseek(fd, 0, SEEK_SET) < 0)
                return mineAssetFilesystemError();
            unlink(resumePath.fileSystemRepresentation);
            error = runTransfer(download, handle, fd, resumePath, cancelPath, progress, &canResume, &retry);
        }
        *paused = error && canResume && [error.domain isEqualToString:NSURLErrorDomain] &&
            (error.code == NSURLErrorNetworkConnectionLost || error.code == NSURLErrorTimedOut);
        if (*paused && fsync(fd) != 0) {
            *paused = NO;
            error = mineAssetFilesystemError();
        }
    } @finally {
        int result = close(fd);
        if (result && !error) error = mineAssetFilesystemError();
    }
    return error;
}
