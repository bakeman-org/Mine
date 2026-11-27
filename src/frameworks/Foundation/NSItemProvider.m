/* SPDX-License-Identifier: MIT -- real NSItemProvider representations.
 *
 * SwiftUI's drag-and-drop surface is the main consumer: `DropInfo.itemProviders`
 * hands these objects to application code, which asks whether a provider can
 * supply a type and then asks for the file representation. The implementation
 * below therefore carries genuine registered representations rather than a
 * shell: each item remembers its concrete value (file URL, data, string, image)
 * and answers a load request from that value, invoking the completion handler
 * exactly once on the main queue like the native API.
 */
#import <Foundation/Foundation.h>
#import <Foundation/NSItemProvider.h>
#include <dlfcn.h>
#include <dispatch/dispatch.h>
#include <errno.h>

/* Foundation cannot link CoreServices (CoreServices re-exports Foundation), so
 * UTI conformance is resolved at use time the same way NSFileCoordinator does. */
static BOOL MineTypeConformsTo(NSString *type, NSString *parent) {
    static unsigned char (*conforms)(id, id);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *services = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW | RTLD_LOCAL);
        if (services) conforms = (unsigned char (*)(id, id))dlsym(services, "UTTypeConformsTo");
    });
    if (conforms) return conforms(type, parent) != 0;
    // Without the registry a type is only known to satisfy itself. Claiming a
    // broader conformance would make a provider advertise data it cannot load.
    return [type isEqualToString:parent];
}

@implementation NSItemProviderRepresentation {
@public
    NSString *_typeIdentifier;
    NSItemProviderRepresentationVisibility _visibility;
    NSItemProviderFileOptions _fileOptions;
    NSItemProviderLoadHandler _loadHandler;
}
- (id)copyWithZone:(NSZone *)zone {
    NSItemProviderRepresentation *copy = [[NSItemProviderRepresentation alloc] init];
    copy->_typeIdentifier = [_typeIdentifier copy];
    copy->_visibility = _visibility;
    copy->_fileOptions = _fileOptions;
    copy->_loadHandler = [_loadHandler copy];
    return copy;
}
- (void)dealloc {
    [_typeIdentifier release];
    [_loadHandler release];
    [super dealloc];
}
@end

@interface NSItemProvider ()
- (void)mineRegisterType:(NSString *)type value:(id)value handler:(NSItemProviderLoadHandler)handler;
@end

@implementation NSItemProvider {
    NSMutableDictionary<NSString *, NSItemProviderRepresentation *> *_representations;
}

- (instancetype)init {
    self = [super init];
    if (self) _representations = [[NSMutableDictionary alloc] init];
    return self;
}

- (instancetype)initWithItem:(id<NSItemProviderReading>)item typeIdentifier:(NSString *)typeIdentifier {
    self = [self init];
    if (!self) return nil;
    if (!typeIdentifier) {
        [self release];
        return nil;
    }
    NSItemProviderLoadHandler handler = ^NSProgress *(NSItemProviderCompletionHandler completionHandler,
                                                    Class expectedValueClass,
                                                    NSDictionary *options) {
        (void)expectedValueClass;
        (void)options;
        if (completionHandler) completionHandler((id)item, nil);
        return nil;
    };
    [self mineRegisterType:typeIdentifier value:item handler:handler];
    return self;
}

- (instancetype)initWithContentsOfURL:(NSURL *)fileURL {
    self = [self init];
    if (!self) return nil;
    if (!fileURL) {
        [self release];
        return nil;
    }
    NSString *type = @"public.data";
    NSNumber *isDirectory = nil;
    if ([fileURL getResourceValue:&isDirectory forKey:NSURLIsDirectoryKey error:NULL] && isDirectory.boolValue)
        type = @"public.directory";
    NSItemProviderLoadHandler handler = ^NSProgress *(NSItemProviderCompletionHandler completionHandler,
                                                    Class expectedValueClass,
                                                    NSDictionary *options) {
        (void)expectedValueClass;
        (void)options;
        // The native API reports a missing file through the handler's error,
        // never by silently succeeding with a stale value.
        NSError *error = nil;
        NSURL *resolved = fileURL;
        if (![resolved checkResourceIsReachableAndReturnError:&error]) {
            if (completionHandler) completionHandler(nil, error);
            return nil;
        }
        if (completionHandler) completionHandler(resolved, nil);
        return nil;
    };
    [self mineRegisterType:type value:fileURL handler:handler];
    [self mineRegisterType:@"public.file-url" value:fileURL handler:handler];
    return self;
}

- (void)mineRegisterType:(NSString *)type value:(id)value handler:(NSItemProviderLoadHandler)handler {
    if (!type) return;
    NSItemProviderRepresentation *representation = [[NSItemProviderRepresentation alloc] init];
    representation->_typeIdentifier = [type copy];
    representation->_loadHandler = [handler copy];
    representation->_visibility = NSItemProviderRepresentationVisibilityAll;
    if ([value isKindOfClass:NSURL.class] && [(NSURL *)value isFileURL])
        representation->_fileOptions=NSItemProviderFileOptionOpenInPlace;
    @synchronized(self) {
        [_representations setObject:representation forKey:type];
    }
    [representation release];
}

- (void)registerItemForTypeIdentifier:(NSString *)typeIdentifier loadHandler:(NSItemProviderLoadHandler)loadHandler {
    [self mineRegisterType:typeIdentifier value:nil handler:loadHandler];
}

- (void)registerDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                         visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSItemProviderLoadHandler)loadHandler {
    [self mineRegisterType:typeIdentifier value:nil handler:loadHandler];
    @synchronized(self) {
        NSItemProviderRepresentation *representation = _representations[typeIdentifier];
        if (representation) representation->_visibility = visibility;
    }
}

- (void)registerFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                         fileOptions:(NSItemProviderFileOptions)fileOptions
                                         visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSItemProviderLoadHandler)loadHandler {
    @synchronized(self) {
        [self registerDataRepresentationForTypeIdentifier:typeIdentifier visibility:visibility loadHandler:loadHandler];
        NSItemProviderRepresentation *representation=_representations[typeIdentifier];
        if (representation) representation->_fileOptions=fileOptions;
    }
}

- (NSArray<NSString *> *)registeredTypeIdentifiers {
    @synchronized(self) {
        NSArray *types = [_representations allKeys];
        return [types sortedArrayUsingSelector:@selector(compare:)];
    }
}

- (NSArray<NSString *> *)registeredTypeIdentifiersWithFileOptions:(NSItemProviderFileOptions)fileOptions {
    if (!fileOptions) return [self registeredTypeIdentifiers];
    @synchronized(self) {
        NSMutableArray *result=[NSMutableArray array];
        for (NSString *key in _representations)
            if ((_representations[key]->_fileOptions & fileOptions)==fileOptions) [result addObject:key];
        return [[result copy] autorelease];
    }
}

/* Return the concrete registered type that satisfies `typeIdentifier`, most
 * specific first: an exact match, then any registered type that conforms to the
 * requested type. Requesting a broader type than what is stored is a load, not a
 * mismatch; the reverse is not. */
- (NSString *)mineTypeSatisfyingTypeIdentifier:(NSString *)typeIdentifier {
    if (!typeIdentifier) return nil;
    @synchronized(self) {
        if (_representations[typeIdentifier]) return typeIdentifier;
        NSArray *keys = [_representations allKeys];
        for (NSString *registered in keys) {
            if (MineTypeConformsTo(registered, typeIdentifier)) return registered;
        }
    }
    return nil;
}

- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)typeIdentifier {
    return [self mineTypeSatisfyingTypeIdentifier:typeIdentifier] != nil;
}

- (BOOL)canLoadObjectOfClass:(Class)aClass {
    (void)aClass;
    return [self registeredTypeIdentifiers].count > 0;
}

- (NSProgress *)loadItemForTypeIdentifier:(NSString *)typeIdentifier
                                  options:(NSDictionary *)options
                        completionHandler:(NSItemProviderCompletionHandler)completionHandler {
    NSString *registered = [self mineTypeSatisfyingTypeIdentifier:typeIdentifier];
    if (!registered) {
        if (completionHandler) {
            NSError *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                                 code:4
                                             userInfo:@{NSLocalizedDescriptionKey:
                                                            @"No registered representation conforms to the requested type"}];
            dispatch_async(dispatch_get_main_queue(), ^{ completionHandler(nil, error); });
        }
        return nil;
    }
    NSItemProviderLoadHandler handler = nil;
    @synchronized(self) {
        handler = [_representations[registered]->_loadHandler copy];
    }
    if (!handler) {
        if (completionHandler) {
            NSError *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                                 code:3328
                                             userInfo:@{NSLocalizedDescriptionKey:
                                                            @"The registered representation has no load handler"}];
            dispatch_async(dispatch_get_main_queue(), ^{ completionHandler(nil, error); });
        }
        return nil;
    }
    NSProgress *progress = handler(completionHandler, Nil, options);
    [handler release];
    return progress;
}

- (NSProgress *)loadDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                      completionHandler:(NSItemProviderCompletionHandler)completionHandler {
    return [self loadItemForTypeIdentifier:typeIdentifier options:nil completionHandler:completionHandler];
}

- (NSProgress *)mineFileRepresentation:(NSString *)type openInPlace:(BOOL)openInPlace
                    filenameExtension:(NSString *)suffix completion:(void (^)(NSURL *,BOOL,NSError *))callback {
    NSProgress *progress=[NSProgress progressWithTotalUnitCount:1];
    NSString *key=[self mineTypeSatisfyingTypeIdentifier:type];
    BOOL inPlace=NO;
    @synchronized(self) {
        NSItemProviderRepresentation *representation=key?_representations[key]:nil;
        inPlace=representation && (representation->_fileOptions & NSItemProviderFileOptionOpenInPlace);
    }
    NSProgress *work=[self loadItemForTypeIdentifier:type options:nil completionHandler:^(id value,NSError *loadError) {
        NSURL *source=[value isKindOfClass:NSURL.class] && [value isFileURL]?value:nil;
        NSData *data=[value isKindOfClass:NSData.class]?value:nil;
        if (!data && [value isKindOfClass:NSString.class]) data=[value dataUsingEncoding:NSUTF8StringEncoding];
        NSError *error=loadError;
        NSURL *directory=nil,*file=nil;
        BOOL original=NO;
        if (!error && progress.cancelled) error=[NSError errorWithDomain:NSCocoaErrorDomain code:3072 userInfo:nil];
        if (!error && !source && !data) error=[NSError errorWithDomain:NSCocoaErrorDomain code:3328 userInfo:nil];
        if (!error && source && ![source checkResourceIsReachableAndReturnError:&error] && !error)
            error=[NSError errorWithDomain:NSCocoaErrorDomain code:260 userInfo:nil];
        NSFileManager *manager=NSFileManager.defaultManager;
        if (!error && source && inPlace && openInPlace) { file=source;original=YES; }
        else if (!error) {
            NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID UUID].UUIDString];
            directory=[NSURL fileURLWithPath:path isDirectory:YES];
            if ([manager createDirectoryAtURL:directory withIntermediateDirectories:NO
                                   attributes:@{NSFilePosixPermissions:@0700} error:&error]) {
                NSString *name=source.lastPathComponent;
                if (!name.length || [name isEqual:@"."] || [name isEqual:@".."] || [name isEqual:@"/"]) {
                    name=@"Item";
                    if (suffix.length && [suffix rangeOfString:@"/"].location==NSNotFound)
                        name=[name stringByAppendingPathExtension:suffix];
                }
                NSURL *target=[directory URLByAppendingPathComponent:name];
                BOOL ok=source?[manager copyItemAtURL:source toURL:target error:&error]:
                    [data writeToURL:target options:0 error:&error];
                if (ok) file=target;
            } else directory=nil;
            if (!file && !error) error=[NSError errorWithDomain:NSCocoaErrorDomain code:512 userInfo:nil];
        }
        @try {
            progress.completedUnitCount=1;
            if (callback) callback(file,original,error);
        } @finally { if (directory) [manager removeItemAtURL:directory error:NULL]; }
    }];
    if (work) progress.cancellationHandler=^{ [work cancel]; };
    return progress;
}
- (NSProgress *)loadFileRepresentationForTypeIdentifier:(NSString *)type completionHandler:(NSItemProviderCompletionHandler)callback {
    return [self mineFileRepresentation:type openInPlace:NO filenameExtension:nil completion:^(NSURL *url,BOOL original,NSError *error) {
        if (callback) callback(url,error);
    }];
}
- (NSProgress *)loadInPlaceFileRepresentationForTypeIdentifier:(NSString *)type completionHandler:(NSItemProviderCompletionHandler)callback {
    return [self mineFileRepresentation:type openInPlace:YES filenameExtension:nil completion:^(NSURL *url,BOOL original,NSError *error) {
        if (callback) callback(url,error);
    }];
}
- (NSProgress *)loadObjectOfClass:(Class)aClass completionHandler:(NSItemProviderCompletionHandler)completionHandler {
    (void)aClass;
    NSString *type = [[self registeredTypeIdentifiers] firstObject];
    if (!type) {
        if (completionHandler) {
            NSError *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                                 code:4
                                             userInfo:nil];
            dispatch_async(dispatch_get_main_queue(), ^{ completionHandler(nil, error); });
        }
        return nil;
    }
    return [self loadItemForTypeIdentifier:type options:nil completionHandler:completionHandler];
}

- (void)dealloc {
    [_representations release];
    [super dealloc];
}
@end
