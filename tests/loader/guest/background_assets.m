/* SPDX-License-Identifier: MIT */
#import <BackgroundAssets/BackgroundAssets.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "BackgroundAssets:%d: %s\n", __LINE__, #condition); \
        exit(1); \
    } \
} while (0)

@interface AssetObserver : NSObject <BADownloadManagerDelegate> {
@public
    BOOL began, wrote, finished, failed;
    NSError *failure;
    NSURL *file;
}
@end
@implementation AssetObserver
- (void)downloadDidBegin:(BADownload *)download {
    CHECK(download.state == BADownloadStateDownloading);
    @synchronized(self) { began = YES; }
}
- (void)download:(BADownload *)download didWriteBytes:(int64_t)bytes
 totalBytesWritten:(int64_t)written totalBytesExpectedToWrite:(int64_t)expected {
    CHECK(bytes > 0 && bytes <= written && expected > written - bytes);
    @synchronized(self) {
        if (!wrote) {
            printf("PROGRESS %d %lld %lld\n", getpid(), (long long)written, (long long)expected);
            fflush(stdout);
        }
        wrote = YES;
    }
}
- (void)download:(BADownload *)download finishedWithFileURL:(NSURL *)url {
    CHECK(download.state == BADownloadStateFinished && url.isFileURL);
    @synchronized(self) { file = [url retain]; finished = YES; }
}
- (void)download:(BADownload *)download failedWithError:(NSError *)error {
    CHECK(download.state == BADownloadStateFailed && error);
    @synchronized(self) { failure = [error retain]; failed = YES; }
}
- (void)dealloc { [failure release]; [file release]; [super dealloc]; }
@end

static BADownload *waitForSnapshot(BADownloadManager *manager) {
    NSError *error = nil;
    NSArray *items = [manager fetchCurrentDownloads:&error];
    CHECK(items.count == 1 && !error);
    BADownload *item = items.firstObject;
    CHECK([item.identifier isEqualToString:@"example"]);
    return item;
}

static void waitFor(BOOL (^condition)(void)) {
    for (unsigned attempt = 0; attempt < 1200; ++attempt) {
        if (condition()) return;
        usleep(10000);
    }
    CHECK(condition());
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc >= 3);
        NSString *mode = [NSString stringWithUTF8String:argv[1]];
        NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:argv[2]]];
        NSUInteger size = argc > 3 ? (NSUInteger)strtoull(argv[3], NULL, 10) : 0;
        BADownloadManager *manager = BADownloadManager.sharedManager;
        CHECK(manager == BADownloadManager.sharedManager);

        if ([mode isEqualToString:@"inspect"]) {
            BADownload *item = waitForSnapshot(manager);
            CHECK(item.state == BADownloadStateDownloading);
            printf("QUEUED %s\n", item.uniqueIdentifier.UTF8String);
            return 0;
        }
        if ([mode isEqualToString:@"empty"]) {
            NSError *error = nil;
            NSArray *items = [manager fetchCurrentDownloads:&error];
            CHECK(items && items.count == 0 && !error);
            return 0;
        }

        AssetObserver *observer = [AssetObserver new];
        BAURLDownload *download = nil;
        if ([mode isEqualToString:@"resume"]) {
            BADownload *item = waitForSnapshot(manager);
            CHECK(item.state == BADownloadStateWaiting && argc > 4);
            CHECK([item.uniqueIdentifier isEqualToString:[NSString stringWithUTF8String:argv[4]]]);
            manager.delegate = observer;
        } else {
            manager.delegate = observer;
            NSMutableURLRequest *request = [[[NSMutableURLRequest alloc] initWithURL:url] autorelease];
            [request setValue:@"background-assets-fixture" forHTTPHeaderField:@"X-Test-Asset"];
            download = [[[BAURLDownload alloc] initWithIdentifier:@"example" request:request
                essential:YES fileSize:size applicationGroupIdentifier:@"group.org.mine.acceptance"
                priority:BADownloaderPriorityMax] autorelease];
            CHECK(download.state == BADownloadStateCreated && download.isEssential);
            BADownload *optional = [download copyAsNonEssential];
            CHECK(optional && !optional.isEssential && [optional isEqual:download] && download.isEssential);
            [optional release];

            NSError *error = nil;
            NSData *archive = [NSKeyedArchiver archivedDataWithRootObject:download
                requiringSecureCoding:YES error:&error];
            CHECK(archive && !error);
            BAURLDownload *decoded = [NSKeyedUnarchiver unarchivedObjectOfClass:BAURLDownload.class
                fromData:archive error:&error];
            CHECK(decoded && !error && [decoded isEqual:download] && decoded.isEssential &&
                  decoded.priority == download.priority);
            if ([mode isEqualToString:@"rejected"]) {
                CHECK(![manager scheduleDownload:download error:&error]);
                CHECK([error.domain isEqualToString:BAErrorDomain] && error.code == BAErrorCodeDownloadInvalid);
                CHECK(![manager cancelDownload:download error:&error]);
                CHECK(error.code == BAErrorCodeDownloadNotScheduled);
                [observer release];
                return 0;
            }
            __block BOOL submitted = NO;
            [manager performWithExclusiveControl:^(BOOL acquired, NSError *acquireError) {
                CHECK(acquired && !acquireError);
                NSError *error = nil;
                BOOL queued = [mode isEqualToString:@"interrupt"]
                    ? [manager scheduleDownload:download error:&error]
                    : [manager startForegroundDownload:download error:&error];
                CHECK(queued && !error && download.state == BADownloadStateWaiting);
                CHECK(![manager scheduleDownload:download error:&error]);
                CHECK([error.domain isEqualToString:BAErrorDomain] &&
                      error.code == BAErrorCodeDownloadAlreadyScheduled);
                @synchronized(observer) { submitted = YES; }
            }];
            waitFor(^BOOL { @synchronized(observer) { return submitted; } });
            if ([mode isEqualToString:@"interrupt"]) {
                printf("IDENTITY %s\n", download.uniqueIdentifier.UTF8String);
                fflush(stdout);
            } else if ([mode isEqualToString:@"cancel"]) {
                waitFor(^BOOL { @synchronized(observer) { return observer->wrote; } });
                CHECK([manager cancelDownload:download error:&error] && !error);
            }
        }

        waitFor(^BOOL { @synchronized(observer) { return observer->finished || observer->failed; } });
        if ([mode isEqualToString:@"cancel"]) {
            CHECK(observer->began && observer->wrote && !observer->finished);
            CHECK([observer->failure.domain isEqualToString:NSURLErrorDomain] &&
                  observer->failure.code == NSURLErrorCancelled);
            CHECK(download.state == BADownloadStateFailed);
        } else if ([mode isEqualToString:@"size"]) {
            CHECK(observer->began && !observer->finished);
            CHECK([observer->failure.domain isEqualToString:BAErrorDomain] &&
                  observer->failure.code == BAErrorCodeDownloadInvalid);
        } else {
            CHECK(observer->began && observer->wrote && observer->finished && !observer->failed);
            printf("FILE %s\n", observer->file.fileSystemRepresentation);
            fflush(stdout);
        }
        NSError *error = nil;
        NSArray *remaining = [manager fetchCurrentDownloads:&error];
        CHECK(remaining && remaining.count == 0 && !error);
        manager.delegate = nil;
        [observer release];
    }
    return 0;
}
