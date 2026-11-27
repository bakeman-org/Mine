/* SPDX-License-Identifier: MIT */
#import "MediaPlugins.h"

NSString *const MineCMFormatReaderClass = @"com.apple.mediatoolbox.pluginformatreader";
NSString *const MineCMVideoDecoderClass = @"com.apple.videotoolbox.videodecoder";
NSString *const MineCMVideoEncoderClass = @"com.apple.videotoolbox.videoencoder";

@implementation MineCMMediaPlugin {
    NSDictionary *_declaration;
    NSBundle *_bundle;
}
@synthesize declaration = _declaration, bundle = _bundle;
- (instancetype)initWithDeclaration:(NSDictionary *)declaration bundle:(NSBundle *)bundle {
    if ((self = [super init])) {
        _declaration = [declaration copy];
        _bundle = [bundle retain];
    }
    return self;
}
- (void)dealloc {
    [_declaration release];
    [_bundle release];
    [super dealloc];
}
- (void *)factory {
    return CFBundleGetFunctionPointerForName((CFBundleRef)_bundle,
                                            (CFStringRef)_declaration[@"CMFactoryFunction"]);
}
@end

static BOOL hasText(id value) {
    return [value isKindOfClass:[NSString class]] && [(NSString *)value length] > 0;
}
static BOOL supportsArchitecture(NSDictionary *declaration) {
    id architectures = declaration[@"CMExecutableArchitectures"];
    if (!architectures) return YES;
#if defined(__x86_64__)
    NSString *architecture = @"x86_64";
#elif defined(__aarch64__)
    NSString *architecture = @"arm64";
#else
    return NO;
#endif
    return [architectures isKindOfClass:[NSArray class]] && [architectures containsObject:architecture];
}

static NSArray<MineCMMediaPlugin *> *pluginsInDirectory(NSString *classID, NSString *path) {
    NSFileManager *files = [NSFileManager defaultManager];
    NSArray *names = [files contentsOfDirectoryAtPath:path error:NULL];
    if (!names) return nil;
    NSMutableArray *found = [NSMutableArray array];
    for (NSString *name in [names sortedArrayUsingSelector:@selector(compare:)]) {
        if ([name hasPrefix:@"."]) continue;
        NSBundle *bundle = [NSBundle bundleWithPath:[path stringByAppendingPathComponent:name]];
        NSArray *declarations = [bundle objectForInfoDictionaryKey:@"CMClassImplementations"];
        if (![declarations isKindOfClass:[NSArray class]] || !bundle.executablePath ||
            ![files fileExistsAtPath:bundle.executablePath]) continue;
        for (NSDictionary *entry in declarations) {
            if (![entry isKindOfClass:[NSDictionary class]] || ![classID isEqual:entry[@"CMClassID"]] ||
                !hasText(entry[@"CMClassImplementationID"]) || !hasText(entry[@"CMFactoryFunction"]) ||
                ![entry[@"CMMatchingInfo"] isKindOfClass:[NSDictionary class]] ||
                !supportsArchitecture(entry)) continue;
            MineCMMediaPlugin *plugin = [[MineCMMediaPlugin alloc] initWithDeclaration:entry bundle:bundle];
            [found addObject:plugin];
            [plugin release];
        }
    }
    return found;
}

/* Publish a complete directory snapshot so concurrent readers see a coherent registry. */
static NSMutableDictionary *directoryPlugins;
void MineCMRegisterMediaPluginDirectory(NSString *classID, NSURL *directory) {
    if (!classID || ![directory isFileURL]) return;
    NSString *path = [directory.path stringByStandardizingPath];
    NSArray *found = pluginsInDirectory(classID, path);
    if (!found) return;
    @synchronized([MineCMMediaPlugin class]) {
        if (!directoryPlugins) directoryPlugins = [NSMutableDictionary new];
        NSMutableDictionary *directories = directoryPlugins[classID];
        if (!directories) directoryPlugins[classID] = directories = [NSMutableDictionary dictionary];
        directories[path] = [[found copy] autorelease];
    }
}

static NSArray<NSString *> *professionalPluginPaths(NSString *applicationSubdirectory) {
    NSString *system = @"/Library/Video/Professional Video Workflow Plug-Ins";
    NSString *appPlugins = [NSBundle mainBundle].builtInPlugInsPath;
    return appPlugins ? @[system, [appPlugins stringByAppendingPathComponent:applicationSubdirectory]] : @[system];
}

void MineCMRegisterProfessionalMediaPlugins(NSString *classID, NSString *applicationSubdirectory) {
    for (NSString *path in professionalPluginPaths(applicationSubdirectory))
        MineCMRegisterMediaPluginDirectory(classID, [NSURL fileURLWithPath:path]);
}

NSArray<MineCMMediaPlugin *> *MineCMFindProfessionalMediaPlugins(NSString *classID, NSString *applicationSubdirectory) {
    NSMutableArray *plugins = [NSMutableArray array];
    for (NSString *path in professionalPluginPaths(applicationSubdirectory)) {
        NSArray *found = pluginsInDirectory(classID, [path stringByStandardizingPath]);
        if (found) [plugins addObjectsFromArray:found];
    }
    return plugins;
}

NSArray *MineCMRegisteredMediaPlugins(NSString *classID) {
    if (!classID) return @[];
    @synchronized([MineCMMediaPlugin class]) {
        NSDictionary *directories = directoryPlugins[classID];
        NSMutableArray *plugins = [NSMutableArray array];
        for (NSString *key in [[directories allKeys] sortedArrayUsingSelector:@selector(compare:)])
            [plugins addObjectsFromArray:directories[key]];
        return [[plugins copy] autorelease];
    }
}
