/* SPDX-License-Identifier: MIT */
#import <AppKit/NSRunningApplication.h>
#import <AppKit/NSApplication.h>
#include <mine/app_discovery.h>
#include <string.h>
@interface NSRunningApplication ()
- (instancetype)mineInit:(pid_t)pid bundle:(NSBundle *)bundle;
@end
typedef struct {
    NSString *identifier;
    int wantedPID;
    NSMutableArray *apps;
} Lookup;
static int collect(const char *path, int pid, void *p) {
    Lookup *q = p;
    if (q->wantedPID && q->wantedPID != pid)
        return 0;
    NSString *name = [NSFileManager.defaultManager stringWithFileSystemRepresentation:path
                                                                               length:strlen(path)];
    NSBundle *bundle = [NSBundle bundleWithPath:name];
    if (q->identifier && ![q->identifier isEqual:bundle.bundleIdentifier])
        return 0;
    NSRunningApplication *app = [[[NSRunningApplication alloc] mineInit:pid
                                                                 bundle:bundle] autorelease];
    if (app)
        [q->apps addObject:app];
    return q->wantedPID != 0;
}
@implementation NSRunningApplication {
    NSBundle *_bundle;
    uint64_t _start;
}
- (instancetype)mineInit:(pid_t)pid bundle:(NSBundle *)bundle {
    if ((self = [super init])) {
        _start = mine_app_start_ticks(pid);
        if (!_start) {
            [self release];
            return nil;
        }
        _processIdentifier = pid;
        _bundle = [bundle retain];
    }
    return self;
}
- (BOOL)isActive {
    return self.processIdentifier == NSProcessInfo.processInfo.processIdentifier && NSApplication.sharedApplication.active;
}
- (BOOL)activateWithOptions:(NSApplicationActivationOptions)options {
    if (self.processIdentifier != NSProcessInfo.processInfo.processIdentifier) return NO;
    NSApplication *application = NSApplication.sharedApplication;
    if (!(options & NSApplicationActivateNoWindows)) [application unhide:nil];
    [application activateIgnoringOtherApps:(options & NSApplicationActivateIgnoringOtherApps) != 0];
    return YES;
}
+ (NSRunningApplication *)currentApplication {
    static NSRunningApplication *current;
    @synchronized(self) {
        if (!current)
            current = [[self alloc] mineInit:NSProcessInfo.processInfo.processIdentifier
                                      bundle:NSBundle.mainBundle];
        return current;
    }
}
+ (NSRunningApplication *)runningApplicationWithProcessIdentifier:(pid_t)pid {
    if (pid <= 0)
        return nil;
    if (pid == NSProcessInfo.processInfo.processIdentifier)
        return self.currentApplication;
    Lookup q = {nil, pid, [NSMutableArray array]};
    mine_visit_running_apps(collect, &q);
    return q.apps.firstObject;
}
+ (NSArray *)runningApplicationsWithBundleIdentifier:(NSString *)identifier {
    if (!identifier.length)
        return @[];
    Lookup q = {identifier, 0, [NSMutableArray array]};
    mine_visit_running_apps(collect, &q);
    return [[q.apps copy] autorelease];
}
+ (NSArray *)mineRunningApplications {
    Lookup q = {nil, 0, [NSMutableArray array]};
    mine_visit_running_apps(collect, &q);
    return [[q.apps copy] autorelease];
}
- (NSString *)bundleIdentifier {
    return _bundle.bundleIdentifier;
}
- (NSString *)localizedName {
    return [_bundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [_bundle objectForInfoDictionaryKey:@"CFBundleName"] ?: _bundle.executablePath.lastPathComponent;
}
- (NSURL *)bundleURL {
    return _bundle.bundleURL;
}
- (NSURL *)executableURL {
    return _bundle.executableURL;
}
- (BOOL)isTerminated {
    return mine_app_start_ticks(_processIdentifier) != _start;
}
- (BOOL)isEqual:(id)other {
    if (![other isKindOfClass:NSRunningApplication.class])
        return NO;
    NSRunningApplication *app = other;
    return _start == app->_start && _processIdentifier == app.processIdentifier;
}
- (NSUInteger)hash {
    return _processIdentifier ^ (NSUInteger)_start;
}
- (void)dealloc {
    [_bundle release];
    [super dealloc];
}
@end
