/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <ScriptingBridge/ScriptingBridge.h>
#include <mine/app_discovery.h>
#include <string.h>

@implementation SBObject
@end

typedef struct {
    NSString *identifier;
    BOOL found;
} Lookup;
static BOOL scriptable(NSBundle *bundle) {
    if ([[bundle objectForInfoDictionaryKey:@"NSAppleScriptEnabled"] boolValue])
        return YES;
    NSString *definition = [bundle objectForInfoDictionaryKey:@"OSAScriptingDefinition"];
    return [definition isKindOfClass:[NSString class]] && !![bundle pathForResource:definition
                                                                             ofType:nil];
}
static int matchRunning(const char *path, int pid, void *context) {
    (void)pid;
    Lookup *lookup = context;
    NSString *root = [NSFileManager.defaultManager stringWithFileSystemRepresentation:path
                                                                               length:strlen(path)];
    NSBundle *bundle = [NSBundle bundleWithPath:root];
    lookup->found =
        [bundle.bundleIdentifier isEqualToString:lookup->identifier] && scriptable(bundle);
    return lookup->found;
}
static BOOL running(NSString *identifier) {
    Lookup lookup = {identifier, NO};
    mine_visit_running_apps(matchRunning, &lookup);
    return lookup.found;
}
static BOOL installed(NSString *identifier) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *dir in NSSearchPathForDirectoriesInDomains(NSApplicationDirectory,
                                                              NSAllDomainsMask, YES)) {
        for (NSString *child in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
            if (![child.pathExtension isEqualToString:@"app"])
                continue;
            NSBundle *bundle = [NSBundle bundleWithPath:[dir stringByAppendingPathComponent:child]];
            if ([bundle.bundleIdentifier isEqualToString:identifier] && scriptable(bundle) &&
                [fm isExecutableFileAtPath:bundle.executablePath])
                return YES;
        }
    }
    return NO;
}
@implementation SBApplication {
    NSString *_identifier;
}
+ (instancetype)applicationWithBundleIdentifier:(NSString *)identifier {
    return [[[self alloc] initWithBundleIdentifier:identifier] autorelease];
}
- (instancetype)initWithBundleIdentifier:(NSString *)identifier {
    if (!(self = [super init]))
        return nil;
    if (!identifier.length || (!running(identifier) && !installed(identifier))) {
        [self release];
        return nil;
    }
    static NSMutableDictionary *targets;
    @synchronized([SBApplication class]) {
        if (!targets)
            targets = [[NSMutableDictionary alloc] init];
        SBApplication *existing = targets[identifier];
        if (existing) {
            [self release];
            return [existing retain];
        }
        _identifier = [identifier copy];
        targets[_identifier] = self;
        return self;
    }
}
- (BOOL)isRunning {
    return _identifier && running(_identifier);
}
- (void)dealloc {
    [_identifier release];
    [super dealloc];
}
@end
