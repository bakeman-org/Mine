/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "File version presenters line %d: %s\n", __LINE__, #condition); \
        exit(1); \
    } \
} while (0)

@interface VersionPresenter : NSObject <NSFilePresenter> {
@public
    NSURL *presentedItem;
    NSURL *document;
    NSOperationQueue *queue;
    BOOL expectsItem;
    BOOL *insideAccessor;
    NSUInteger events;
}
- (instancetype)initForURL:(NSURL *)url document:(NSURL *)expected queue:(NSOperationQueue *)operations;
@end

@implementation VersionPresenter
- (instancetype)initForURL:(NSURL *)url document:(NSURL *)expected queue:(NSOperationQueue *)operations {
    if ((self = [super init])) {
        presentedItem = [url copy];
        document = [expected copy];
        queue = [operations retain];
        expectsItem = [url.path isEqual:expected.path];
    }
    return self;
}
- (NSURL *)presentedItemURL { return presentedItem; }
- (NSOperationQueue *)presentedItemOperationQueue { return queue; }
- (void)recordVersion:(NSFileVersion *)version atURL:(NSURL *)url gained:(BOOL)gained {
    CHECK(NSOperationQueue.currentQueue == queue);
    CHECK(!insideAccessor || !*insideAccessor);
    CHECK(expectsItem == (url == nil));
    CHECK(!url || [url.path isEqual:document.path]);
    CHECK([version.localizedName isEqual:document.lastPathComponent]);
    CHECK(version.modificationDate && version.persistentIdentifier);
    CHECK(!version.conflict && version.resolved);
    if (version.hasLocalContents) {
        CHECK(gained && version.URL);
        NSData *expected = [@"actual snapshot data" dataUsingEncoding:NSUTF8StringEncoding];
        CHECK([[NSData dataWithContentsOfFile:version.URL.path] isEqual:expected]);
    } else {
        CHECK(!version.URL);
    }
    if (!gained) {
        CHECK(![NSFileVersion versionOfItemAtURL:document forPersistentIdentifier:version.persistentIdentifier]);
        NSError *error = nil;
        CHECK(![version removeAndReturnError:&error] && [error.domain isEqual:NSCocoaErrorDomain]);
        CHECK([error.userInfo[NSUnderlyingErrorKey] code] == ENOENT);
    }
    ++events;
    printf("%s %s %s %u\n", gained ? "gain" : "lose", expectsItem ? "item" : "subitem",
           [(NSString *)version.persistentIdentifier UTF8String], version.hasLocalContents);
    fflush(stdout);
}
- (void)presentedItemDidGainVersion:(NSFileVersion *)version {
    [self recordVersion:version atURL:nil gained:YES];
}
- (void)presentedItemDidLoseVersion:(NSFileVersion *)version {
    [self recordVersion:version atURL:nil gained:NO];
}
- (void)presentedSubitemAtURL:(NSURL *)url didGainVersion:(NSFileVersion *)version {
    [self recordVersion:version atURL:url gained:YES];
}
- (void)presentedSubitemAtURL:(NSURL *)url didLoseVersion:(NSFileVersion *)version {
    [self recordVersion:version atURL:url gained:NO];
}
- (void)dealloc {
    [presentedItem release]; [document release]; [queue release]; [super dealloc];
}
@end

static NSURL *file(const char *path) {
    return [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
}

static NSFileVersion *add(NSURL *document, NSURL *source) {
    NSError *error = nil;
    NSFileVersion *version = [NSFileVersion addVersionOfItemAtURL:document
        withContentsOfURL:source options:0 error:&error];
    CHECK(version && !error && version.hasLocalContents && version.persistentIdentifier);
    return version;
}

static void removeVersion(NSFileVersion *version) {
    NSError *error = nil;
    CHECK([version removeAndReturnError:&error] && !error);
    CHECK(!version.hasLocalContents && version.modificationDate && version.localizedName);
    CHECK(![version removeAndReturnError:&error] && error);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        CHECK(argc >= 3);
        NSString *mode = [NSString stringWithUTF8String:argv[1]];
        NSURL *document = file(argv[2]);
        NSOperationQueue *queue = [[[NSOperationQueue alloc] init] autorelease];
        queue.maxConcurrentOperationCount = 1;

        if ([mode isEqual:@"listen"]) {
            CHECK(argc == 5);
            VersionPresenter *exact = [[[VersionPresenter alloc] initForURL:document document:document queue:queue] autorelease];
            VersionPresenter *ancestor = [[[VersionPresenter alloc] initForURL:file(argv[3]) document:document queue:queue] autorelease];
            VersionPresenter *unrelated = [[[VersionPresenter alloc] initForURL:file(argv[4]) document:document queue:queue] autorelease];
            NSArray *presenters = @[exact, ancestor, unrelated];
            for (VersionPresenter *presenter in presenters) [NSFileCoordinator addFilePresenter:presenter];
            puts("registered"); fflush(stdout);
            CHECK(getchar() == 'q');
            [queue waitUntilAllOperationsAreFinished];
            for (VersionPresenter *presenter in presenters) [NSFileCoordinator removeFilePresenter:presenter];
            CHECK(unrelated->events == 0);
            printf("total %lu %lu\n", (unsigned long)exact->events, (unsigned long)ancestor->events);
            return 0;
        }

        CHECK(argc == 4);
        if ([mode isEqual:@"local"]) {
            VersionPresenter *originator = [[[VersionPresenter alloc] initForURL:document document:document queue:queue] autorelease];
            [NSFileCoordinator addFilePresenter:originator];
            [queue addOperationWithBlock:^{
                NSFileCoordinator *coordinator = [[[NSFileCoordinator alloc] initWithFilePresenter:originator] autorelease];
                __block BOOL inside = NO;
                originator->insideAccessor = &inside;
                NSError *error = nil;
                [coordinator coordinateWritingItemAtURL:document options:0 error:&error byAccessor:^(NSURL *url) {
                    inside = YES;
                    NSFileVersion *version = add(url, file(argv[3]));
                    removeVersion(version);
                    CHECK(originator->events == 0);
                    inside = NO;
                }];
                CHECK(!error && originator->events == 2);
                originator->insideAccessor = NULL;
            }];
            [queue waitUntilAllOperationsAreFinished];
            [NSFileCoordinator removeFilePresenter:originator];
            return 0;
        }

        if ([mode isEqual:@"missing"]) {
            NSError *error = nil;
            CHECK(![NSFileVersion addVersionOfItemAtURL:document withContentsOfURL:file(argv[3])
                options:0 error:&error] && error);
            return 0;
        }

        if ([mode isEqual:@"direct"]) {
            NSFileVersion *version = add(document, file(argv[3]));
            puts([(NSString *)version.persistentIdentifier UTF8String]);
            return 0;
        }

        __block NSString *identifier = nil;
        NSError *error = nil;
        NSFileCoordinator *coordinator = [[[NSFileCoordinator alloc] init] autorelease];
        [coordinator coordinateWritingItemAtURL:document options:0 error:&error byAccessor:^(NSURL *url) {
            if ([mode isEqual:@"remove"]) {
                NSFileVersion *version = [NSFileVersion versionOfItemAtURL:url
                    forPersistentIdentifier:[NSString stringWithUTF8String:argv[3]]];
                CHECK(version);
                removeVersion(version);
            } else {
                CHECK([mode isEqual:@"batch"]);
                NSFileVersion *version = add(url, file(argv[3]));
                identifier = [(NSString *)version.persistentIdentifier copy];
                removeVersion(version);
            }
        }];
        CHECK(!error);
        if (identifier) {
            puts(identifier.UTF8String);
            [identifier release];
        }
    }
    return 0;
}
