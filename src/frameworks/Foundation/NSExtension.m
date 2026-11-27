/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <PlugInKit/PlugInKit.h>
#import <mine/extension_metadata.h>
#import <mine/plugin_requests.h>
#include <Block.h>
#include <stdio.h>
#include <dlfcn.h>
#include <objc/runtime.h>
#include <dispatch/dispatch.h>

NSString *const NSExtensionPointName = @"NSExtensionPointName";

static NSError *extensionError(NSInteger code, NSString *message) {
    return [NSError errorWithDomain:@"org.mine.Foundation.NSExtension" code:code
                           userInfo:@{NSLocalizedDescriptionKey:message}];
}

NSBundle *mineExtensionContainer(NSBundle *bundle) {
    NSString *path = bundle.bundlePath.stringByDeletingLastPathComponent;
    while (path.length > 1) {
        if ([path.pathExtension.lowercaseString isEqual:@"app"])
            return [NSBundle bundleWithPath:path];
        NSString *parent = path.stringByDeletingLastPathComponent;
        if ([parent isEqual:path]) break;
        path = parent;
    }
    return nil;
}

static NSArray *bundlesInDirectory(NSString *path, NSString *extension) {
    NSMutableArray *bundles = [NSMutableArray array];
    NSArray *entries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:path error:NULL];
    for (NSString *name in entries) {
        if (![name.pathExtension.lowercaseString isEqual:extension]) continue;
        NSBundle *bundle = [NSBundle bundleWithPath:[path stringByAppendingPathComponent:name]];
        if (bundle) [bundles addObject:bundle];
    }
    return bundles;
}

static NSDictionary *findExtensionSDK(NSArray *bundles, NSString *point, NSError **error) {
    NSDictionary *match = nil;
    for (NSBundle *source in bundles) {
        id sdk = source.infoDictionary[@"NSExtensionSDK"];
        if (![sdk isKindOfClass:NSDictionary.class]) continue;
        id definition = sdk[point];
        if (!definition) continue;
        if (![definition isKindOfClass:NSDictionary.class] || (match && ![match isEqual:definition])) {
            *error = extensionError(1, @"The extension point has conflicting or malformed SDK declarations");
            return nil;
        }
        match = definition;
    }
    return match;
}

static NSDictionary *mergedDictionary(NSDictionary *defaults, NSDictionary *overrides) {
    NSMutableDictionary *result = defaults ? [[defaults mutableCopy] autorelease] : [NSMutableDictionary dictionary];
    if (overrides) [result addEntriesFromDictionary:overrides];
    return [[result copy] autorelease];
}

NSDictionary *mineExtensionInfo(NSBundle *bundle, NSError **error) {
    NSDictionary *info = bundle.infoDictionary;
    id extension = info[@"NSExtension"];
    if (!extension) return info;
    static char metadataKey;
    @synchronized(bundle) {
        NSDictionary *cached = objc_getAssociatedObject(bundle, &metadataKey);
        if (cached) return cached;
        NSString *point = [extension isKindOfClass:NSDictionary.class] ? extension[@"NSExtensionPointIdentifier"] : nil;
        if (![point isKindOfClass:NSString.class] || !point.length) {
            if (error) *error = extensionError(1, @"The app extension has no valid extension-point identifier");
            return nil;
        }
        NSError *failure = nil;
        NSDictionary *definition = findExtensionSDK(@[bundle], point, &failure);
        if (!definition && !failure)
            definition = findExtensionSDK(bundlesInDirectory(bundle.privateFrameworksPath, @"framework"), point, &failure);
        NSBundle *container = mineExtensionContainer(bundle);
        if (container && !definition && !failure) definition = findExtensionSDK(@[container], point, &failure);
        if (container && !definition && !failure)
            definition = findExtensionSDK(bundlesInDirectory(container.privateFrameworksPath, @"framework"), point, &failure);
        if (container && !definition && !failure) {
            NSString *helpers = [container.bundlePath stringByAppendingPathComponent:@"Contents/Helpers"];
            definition = findExtensionSDK(bundlesInDirectory(helpers, @"app"), point, &failure);
        }
        if (failure) { if (error) *error = failure; return nil; }
        NSDictionary *sdkExtension = definition[@"NSExtension"];
        NSDictionary *attributes = extension[@"NSExtensionAttributes"];
        NSDictionary *service = info[@"XPCService"], *sdkService = definition[@"XPCService"];
        if ((sdkExtension && ![sdkExtension isKindOfClass:NSDictionary.class]) ||
            (sdkExtension[@"NSExtensionAttributes"] && ![sdkExtension[@"NSExtensionAttributes"] isKindOfClass:NSDictionary.class]) ||
            (attributes && ![attributes isKindOfClass:NSDictionary.class]) ||
            (service && ![service isKindOfClass:NSDictionary.class]) || (sdkService && ![sdkService isKindOfClass:NSDictionary.class])) {
            if (error) *error = extensionError(1, @"Invalid extension, attribute, or service declaration");
            return nil;
        }
        NSMutableDictionary *effective = [[mergedDictionary(sdkExtension, extension) mutableCopy] autorelease];
        if (attributes || sdkExtension[@"NSExtensionAttributes"])
            effective[@"NSExtensionAttributes"] = mergedDictionary(sdkExtension[@"NSExtensionAttributes"], attributes);
        NSMutableDictionary *result = [[info mutableCopy] autorelease];
        result[@"NSExtension"] = [[effective copy] autorelease];
        /* A non-UI principal can run directly on an extension worker's main
         * NSRunLoop when its extension point supplies no special service host. */
        if (service || sdkService) result[@"XPCService"] = mergedDictionary(sdkService, service);
        else if (effective[@"NSExtensionPrincipalClass"] && !effective[@"NSExtensionMainStoryboard"])
            result[@"XPCService"] = @{@"ServiceType":@"Application", @"RunLoopType":@"NSRunLoop"};
        NSDictionary *snapshot = [[result copy] autorelease];
        objc_setAssociatedObject(bundle, &metadataKey, snapshot, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return snapshot;
    }
}

static Class pluginClass(NSString *name) {
    Class cls = NSClassFromString(name);
    if (cls) return cls;
    /* PlugInKit already depends on Foundation. Open its implementation only
     * when an application makes its first extension-service call. */
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/PlugInKit.framework/Versions/A/PlugInKit",
               RTLD_NOW | RTLD_LOCAL);
    });
    return NSClassFromString(name);
}

int NSExtensionMain(int argc, char *argv[]) {
    (void)argc; (void)argv;
    @autoreleasepool {
        NSError *error = nil;
        NSBundle *bundle = NSBundle.mainBundle;
        NSDictionary *extension = mineExtensionInfo(bundle, &error)[@"NSExtension"];
        Class service = pluginClass(@"PKService");
        if (service && extension && [NSThread isMainThread] && NSXPCListener.serviceListener) {
            @try {
                [service main];
            } @catch (NSException *exception) {
                error = extensionError(2, exception.reason);
            }
        }
        const char *reason = error ? error.localizedDescription.UTF8String : "No compatible extension service endpoint";
        fprintf(stderr, "NSExtensionMain: %s\n", reason);
        return 78;
    }
}

@implementation NSExtension {
    id<MinePKRequesting> _plugin;
    NSMutableDictionary *_contexts;
    dispatch_queue_t _queue;
}
@synthesize requestCompletionBlock, requestCancellationBlock, requestInterruptionBlock;
- (NSUUID *)beginExtensionRequestWithOptions:(NSUInteger)options inputItems:(NSArray *)items error:(NSError **)error {
    if (options || (items && ![items isKindOfClass:NSArray.class])) {
        if (error) *error = extensionError(3, @"Unsupported extension request options or invalid input items");
        return nil;
    }
    id name = self.infoDictionary[@"NSExtension"][@"NSExtensionContextHostClass"];
    Class type = name && [name isKindOfClass:NSString.class] ? NSClassFromString(name) : NSExtensionContext.class;
    if (![type isSubclassOfClass:NSExtensionContext.class] || (name && ![name isKindOfClass:NSString.class])) {
        if (error) *error = extensionError(3, @"The declared host extension context class is unavailable");
        return nil;
    }
    NSUUID *identifier = NSUUID.UUID;
    NSExtensionContext *context = [[[type alloc] initWithInputItems:items contextUUID:identifier] autorelease];
    if (!context) {
        if (error) *error = extensionError(3, @"Could not instantiate the host extension context");
        return nil;
    }
    if (![_plugin beginUsingWithError:error]) return nil;
    @synchronized (_contexts) { _contexts[identifier.UUIDString] = context; }
    @try {
        if ([_plugin mineBeginRequest:identifier items:items ?: @[] completion:^(NSArray *outputs, NSError *failure) {
        dispatch_async(_queue, ^{@autoreleasepool {
            @synchronized (_contexts) {
                if (!_contexts[identifier.UUIDString]) return;
                [_contexts removeObjectForKey:identifier.UUIDString];
            }
            [_plugin endUsingWithError:NULL];
            if (!failure) {
                void (^done)(NSUUID *, NSArray *) = self.requestCompletionBlock;
                if (done) done(identifier, outputs ?: @[]);
            } else if ([failure.domain isEqual:NSCocoaErrorDomain] && (failure.code == 4097 || failure.code == 4099)) {
                void (^interrupted)(NSUUID *) = self.requestInterruptionBlock;
                if (interrupted) interrupted(identifier);
            } else {
                void (^cancelled)(NSUUID *, NSError *) = self.requestCancellationBlock;
                if (cancelled) cancelled(identifier, failure);
            }
        }});
        }]) return identifier;
        if (error) *error = extensionError(3, @"The extension service connection is inactive");
    } @catch (NSException *exception) {
        if (error) *error = extensionError(3, exception.reason);
    }
    @synchronized (_contexts) { [_contexts removeObjectForKey:identifier.UUIDString]; }
    [_plugin endUsingWithError:NULL];
    return nil;
}
- (void)beginExtensionRequestWithInputItems:(NSArray *)items completion:(void (^)(NSUUID *, NSError *))completion {
    dispatch_async(_queue, ^{@autoreleasepool {
        NSError *error = nil;
        NSUUID *identifier = [self beginExtensionRequestWithOptions:0 inputItems:items error:&error];
        if (completion) completion(identifier, error);
    }});
}
- (void)cancelExtensionRequestWithIdentifier:(NSUUID *)identifier {
    if ([self _extensionContextForUUID:identifier]) [_plugin mineCancelRequest:identifier completion:nil];
}
- (NSExtensionContext *)_extensionContextForUUID:(NSUUID *)identifier {
    if (![identifier isKindOfClass:NSUUID.class]) return nil;
    @synchronized (_contexts) { return [[_contexts[identifier.UUIDString] retain] autorelease]; }
}
- (instancetype)initWithPlugin:(id<PKPlugIn>)plugin {
    if ((self = [super init])) {
        _plugin = [(id)plugin retain];
        _contexts = [NSMutableDictionary new];
        _queue = dispatch_queue_create("org.mine.Foundation.NSExtension.requests", NULL);
    }
    return self;
}
+ (void)extensionsWithMatchingAttributes:(NSDictionary *)attributes
                              completion:(void (^)(NSArray *, NSError *))completion {
    if (!completion)
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Missing extension discovery completion" userInfo:nil];
    Class host = pluginClass(@"PKHost");
    if (!host) { completion(nil, extensionError(2, @"The plug-in registry is unavailable")); return; }
    [[host defaultHost] discoverPlugInsForAttributes:attributes flags:0 found:^(NSSet *plugins, NSError *error) {
        if (error) { completion(nil, error); return; }
        NSMutableDictionary *byIdentifier = [NSMutableDictionary dictionary];
        for (id<PKPlugIn> plugin in plugins) {
            if (!plugin.bundleInfoDictionary[@"NSExtension"]) continue;
            byIdentifier[plugin.identifier] = [[[self alloc] initWithPlugin:plugin] autorelease];
        }
        NSMutableArray *matches = [NSMutableArray arrayWithCapacity:byIdentifier.count];
        for (NSString *key in [byIdentifier.allKeys sortedArrayUsingSelector:@selector(compare:)])
            [matches addObject:byIdentifier[key]];
        completion([[matches copy] autorelease], nil);
    }];
}
- (id)_plugIn { return _plugin; }
- (NSBundle *)_extensionBundle { return [NSBundle bundleWithURL:_plugin.url]; }
- (NSString *)identifier { return _plugin.identifier; }
- (NSString *)version { return _plugin.version; }
- (NSDictionary *)infoDictionary { return _plugin.bundleInfoDictionary; }
- (NSDictionary *)attributes { return _plugin.attributes; }
- (id)objectForInfoDictionaryKey:(NSString *)key {
    return key ? ([self._extensionBundle objectForInfoDictionaryKey:key] ?: self.infoDictionary[key]) : nil;
}
- (void)dealloc {
    if (_queue) dispatch_release(_queue);
    [requestCompletionBlock release];
    [requestCancellationBlock release];
    [requestInterruptionBlock release];
    [_contexts release]; [_plugin release]; [super dealloc];
}
@end
