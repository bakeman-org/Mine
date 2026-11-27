/* SPDX-License-Identifier: MIT -- per-user login helpers embedded in application bundles. */
#import <ServiceManagement/ServiceManagement.h>
#import <CoreServices/LSSharedFileList.h>
#import <AppKit/NSWorkspace.h>
#import <AppKit/NSRunningApplication.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

static NSBundle *embeddedLoginItem(NSString *identifier) {
    NSString *directory = [NSBundle.mainBundle.bundlePath stringByAppendingPathComponent:@"Contents/Library/LoginItems"];
    NSFileManager *files = NSFileManager.defaultManager;
    for (NSString *name in [files contentsOfDirectoryAtPath:directory error:NULL]) {
        if (![name.pathExtension.lowercaseString isEqual:@"app"]) continue;
        NSString *path = [directory stringByAppendingPathComponent:name];
        NSBundle *bundle = [NSBundle bundleWithPath:path];
        if ([identifier isEqual:bundle.bundleIdentifier] && [files isExecutableFileAtPath:bundle.executablePath])
            return bundle;
    }
    return nil;
}

static BOOL sameBundle(NSURL *url, NSBundle *bundle) {
    if (!url.isFileURL) return NO;
    struct stat a, b;
    return !stat(url.fileSystemRepresentation, &a) && !stat(bundle.bundlePath.fileSystemRepresentation,&b)
        && a.st_dev == b.st_dev && a.st_ino == b.st_ino;
}

static BOOL applyState(NSBundle *bundle, BOOL enabled) {
    LSSharedFileListRef list = LSSharedFileListCreate(NULL, kLSSharedFileListSessionLoginItems, NULL);
    if (!list) return NO;
    LSSharedFileListItemRef added = NULL;
    CFArrayRef snapshot = LSSharedFileListCopySnapshot(list, NULL);
    BOOL ok = snapshot != NULL, found = NO;
    for (id object in (NSArray *)snapshot) {
        LSSharedFileListItemRef item = (LSSharedFileListItemRef)object;
        CFURLRef url = LSSharedFileListItemCopyResolvedURL(item, 0, NULL);
        BOOL match = sameBundle((NSURL *)url, bundle);
        if (url) CFRelease(url);
        if (!match) continue;
        found = YES;
        if (!enabled && LSSharedFileListItemRemove(list,item)) ok = NO;
    }
    if (snapshot) CFRelease(snapshot);
    if (ok && enabled && !found) {
        added = LSSharedFileListInsertItemURL(list,kLSSharedFileListItemLast,NULL,NULL,
                                             (CFURLRef)bundle.bundleURL,NULL,NULL);
        ok = added != NULL;
    }
    if (ok && enabled) {
        NSWorkspaceLaunchOptions options = NSWorkspaceLaunchWithoutActivation | NSWorkspaceLaunchWithoutAddingToRecents;
        ok = [NSWorkspace.sharedWorkspace launchApplicationAtURL:bundle.bundleURL options:options
                                                    configuration:nil error:NULL] != nil;
        if (!ok && added) LSSharedFileListItemRemove(list,added);
    } else if (ok) {
        for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle.bundleIdentifier]) {
            if (sameBundle(app.bundleURL,bundle) && !app.terminated && kill(app.processIdentifier,SIGTERM) && errno != ESRCH)
                ok = NO;
        }
    }
    if (added) CFRelease(added);
    CFRelease(list);
    return ok;
}

Boolean SMLoginItemSetEnabled(CFStringRef identifier, Boolean enabled) {
    @autoreleasepool {
        if (![(id)identifier isKindOfClass:NSString.class] || ![(NSString *)identifier length]) return false;
        NSBundle *helper = embeddedLoginItem((NSString *)identifier);
        if (!helper) return false;
        NSString *config = NSProcessInfo.processInfo.environment[@"XDG_CONFIG_HOME"];
        if (!config.isAbsolutePath) config = [NSHomeDirectory() stringByAppendingPathComponent:@".config"];
        if (![NSFileManager.defaultManager createDirectoryAtPath:config withIntermediateDirectories:YES attributes:nil error:NULL])
            return false;
        NSString *lockPath = [config stringByAppendingPathComponent:@".mine-service-management.lock"];
        int fd = open(lockPath.fileSystemRepresentation,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0600);
        if (fd < 0) return false;
        int result;
        do { result = flock(fd,LOCK_EX); } while (result && errno == EINTR);
        BOOL ok = result == 0 && applyState(helper,enabled);
        close(fd);
        return ok;
    }
}
