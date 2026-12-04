/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <AppKit/NSWorkspace.h>
#include <CoreServices/LaunchServices.h>
#include <CoreServices/UTType.h>
#include <mine/file_abi.h>
#include <mine/workspace_abi.h>
#include <dlfcn.h>
#include <errno.h>
#include <sys/stat.h>

#if __LP64__
_Static_assert(sizeof(LSItemInfoRecord) == 20 && offsetof(LSItemInfoRecord, extension) == 12,
               "Launch Services item record ABI");
_Static_assert(sizeof(LSLaunchURLSpec) == 36 && offsetof(LSLaunchURLSpec, asyncRefCon) == 28,
               "Launch Services URL specification ABI");
#endif

@interface NSWorkspace (MineLegacyLaunch)
- (NSRunningApplication *)mineOpenApplicationAtURL:(NSURL *)url
                                      configuration:(NSWorkspaceOpenConfiguration *)configuration
                                              error:(NSError **)error;
@end

static OSStatus fileStatus(int error) {
    switch (error) {
    case ENOENT: return -43;
    case ENOTDIR: return -120;
    case EACCES: case EPERM: return -54;
    case EINVAL: return -50;
    default: return -36;
    }
}

static BOOL validExtensionCharacter(UniChar character) {
    return character > ' ' && character != '/' && character != 0x7f && character != 0xa0;
}

OSStatus LSRegisterURL(CFURLRef url, Boolean update) {
    (void)url;
    (void)update;
    return 0;
}
OSStatus LSGetExtensionInfo(UniCharCount length, const UniChar *name, UniCharCount *index) {
    if (!index || (!name && length)) return -50;
    *index = kLSInvalidExtensionIndex;
    if (length < 3 || name[length - 1] == '.') return 0;
    for (UniCharCount i = length - 1; i; --i) {
        if (name[i] == '.') {
            *index = i + 1;
            break;
        }
        if (!validExtensionCharacter(name[i])) break;
    }
    return 0;
}

static NSString *fileExtension(NSURL *url) {
    NSString *extension = url.pathExtension;
    for (NSUInteger i = 0; i < extension.length; ++i)
        if (!validExtensionCharacter([extension characterAtIndex:i])) return nil;
    return extension.length ? extension : nil;
}

static NSURL *urlForRef(const FSRef *file, OSStatus *status) {
    UInt8 path[PATH_MAX];
    *status = FSRefMakePath(file, path, sizeof(path));
    if (*status) return nil;
    NSString *name = [NSFileManager.defaultManager stringWithFileSystemRepresentation:(const char *)path
                                                                            length:strlen((const char *)path)];
    if (!name) *status = -37;
    return name ? [NSURL fileURLWithPath:name] : nil;
}

static OSType finderCode(const uint8_t *bytes) {
    return (OSType)bytes[0] << 24 | (OSType)bytes[1] << 16 | (OSType)bytes[2] << 8 | bytes[3];
}

static BOOL propertyFlag(NSURL *url, NSURLResourceKey key) {
    NSNumber *value = nil;
    return [url getResourceValue:&value forKey:key error:NULL] && value.boolValue;
}

static BOOL isApplicationBundle(NSURL *url, NSBundle **outBundle) {
    if (!url.isFileURL || ![url.pathExtension.lowercaseString isEqual:@"app"]) return NO;
    NSBundle *bundle = [NSBundle bundleWithURL:url];
    if (outBundle) *outBundle = bundle;
    return bundle && [[bundle objectForInfoDictionaryKey:@"CFBundlePackageType"] isEqual:@"APPL"];
}

OSStatus LSCopyItemInfoForURL(CFURLRef reference, LSRequestedInfo requested, LSItemInfoRecord *result) {
    if (!result) return -50;
    *result = (LSItemInfoRecord){0};
    if (!reference || CFGetTypeID(reference) != CFURLGetTypeID()) return -50;
    @autoreleasepool {
        NSURL *url = (NSURL *)reference;
        const char *path = url.isFileURL ? url.fileSystemRepresentation : NULL;
        if (!path) return -50;
        struct stat info;
        if (lstat(path, &info)) return fileStatus(errno);

        BOOL allFlags = !!(requested & kLSRequestAllFlags);
        BOOL basic = allFlags || (requested & kLSRequestBasicFlagsOnly);
        BOOL appFlags = allFlags || (requested & kLSRequestAppTypeFlags);
        BOOL directory = S_ISDIR(info.st_mode), regular = S_ISREG(info.st_mode);
        if ((requested & kLSRequestTypeCreator) && regular) {
            uint8_t finderInfo[32];
            if (mine_file_read_attribute(path, "com.apple.FinderInfo", finderInfo, sizeof(finderInfo), 1)
                == sizeof(finderInfo)) {
                result->filetype = finderCode(finderInfo);
                result->creator = finderCode(finderInfo + 4);
            }
        }
        if (requested & kLSRequestExtension) result->extension = (CFStringRef)[fileExtension(url) copy];
        if (basic) {
            if (directory) {
                result->flags |= kLSItemInfoIsContainer;
                if (propertyFlag(url, NSURLIsVolumeKey)) result->flags |= kLSItemInfoIsVolume;
                if (propertyFlag(url, NSURLIsPackageKey)) result->flags |= kLSItemInfoIsPackage;
            } else if (S_ISLNK(info.st_mode)) {
                result->flags |= kLSItemInfoIsAliasFile | kLSItemInfoIsSymlink;
            } else if (regular) {
                result->flags |= kLSItemInfoIsPlainFile;
                if (propertyFlag(url, NSURLIsAliasFileKey)) result->flags |= kLSItemInfoIsAliasFile;
            }
            if (propertyFlag(url, NSURLIsHiddenKey)) result->flags |= kLSItemInfoIsInvisible;
        }
        if ((basic || (requested & kLSRequestExtensionFlagsOnly)) && propertyFlag(url, NSURLHasHiddenExtensionKey))
            result->flags |= kLSItemInfoExtensionIsHidden;
        NSBundle *bundle = nil;
        if ((basic || appFlags) && directory && isApplicationBundle(url, &bundle)) {
            if (basic) result->flags |= kLSItemInfoIsApplication;
            if (appFlags) {
                result->flags |= kLSItemInfoIsNativeApp;
                if ([[bundle objectForInfoDictionaryKey:@"NSAppleScriptEnabled"] boolValue])
                    result->flags |= kLSItemInfoAppIsScriptable;
            }
        }
    }
    return 0;
}

OSStatus LSCopyItemInfoForRef(const FSRef *file, LSRequestedInfo requested, LSItemInfoRecord *result) {
    if (!result) return -50;
    *result = (LSItemInfoRecord){0};
    @autoreleasepool {
        OSStatus status;
        NSURL *url = urlForRef(file, &status);
        return status ?: LSCopyItemInfoForURL((CFURLRef)url, requested, result);
    }
}

static NSString *kindForTag(CFStringRef tagClass, CFStringRef tag) {
    if (!tag) return nil;
    CFStringRef identifier = UTTypeCreatePreferredIdentifierForTag(tagClass, tag, NULL);
    if (!identifier) return nil;
    NSString *kind = nil;
    if (![(NSString *)identifier hasPrefix:@"dyn."])
        kind = [(NSString *)UTTypeCopyDescription(identifier) autorelease];
    CFRelease(identifier);
    return kind;
}

OSStatus LSCopyKindStringForTypeInfo(OSType type, OSType creator, CFStringRef extension, CFStringRef *kind) {
    (void)creator;
    if (!kind) return -50;
    *kind = NULL;
    if (extension && CFGetTypeID(extension) != CFStringGetTypeID()) return -50;
    @autoreleasepool {
        NSString *description = kindForTag(kUTTagClassFilenameExtension, extension);
        if (!description && type) {
            CFStringRef code = UTCreateStringForOSType(type);
            description = kindForTag(kUTTagClassOSType, code);
            if (code) CFRelease(code);
        }
        *kind = (CFStringRef)[(description ?: @"Document") copy];
    }
    return 0;
}

OSStatus LSCopyKindStringForMIMEType(CFStringRef type, CFStringRef *kind) {
    if (!kind) return -50;
    *kind = NULL;
    if (!type || CFGetTypeID(type) != CFStringGetTypeID()) return -50;
    @autoreleasepool {
        NSString *description = kindForTag(kUTTagClassMIMEType, type);
        *kind = (CFStringRef)[(description ?: @"Document") copy];
    }
    return 0;
}

OSStatus LSCopyKindStringForURL(CFURLRef reference, CFStringRef *kind) {
    if (!kind) return -50;
    *kind = NULL;
    if (!reference || CFGetTypeID(reference) != CFURLGetTypeID()) return -50;
    @autoreleasepool {
        NSURL *url = (NSURL *)reference;
        if (!url.isFileURL) {
            if (!url.scheme.length) return -50;
            *kind = (CFStringRef)[@"URL" copy];
            return 0;
        }
        LSItemInfoRecord record;
        OSStatus status = LSCopyItemInfoForURL(reference, kLSRequestBasicFlagsOnly | kLSRequestTypeCreator |
                                                        kLSRequestExtension, &record);
        if (status) return status;
        NSString *description = nil;
        if (record.flags & kLSItemInfoIsAliasFile) description = @"Alias";
        else if (record.flags & kLSItemInfoIsApplication) description = @"Application";
        else if (record.flags & kLSItemInfoIsVolume) description = @"Volume";
        else if (record.flags & kLSItemInfoIsContainer) {
            if (record.flags & kLSItemInfoIsPackage)
                description = kindForTag(kUTTagClassFilenameExtension, record.extension) ?: @"Package";
            else description = @"Folder";
        }
        if (!description && !record.extension && !record.filetype)
            [url getResourceValue:&description forKey:NSURLLocalizedTypeDescriptionKey error:NULL];
        if (description) *kind = (CFStringRef)[description copy];
        else status = LSCopyKindStringForTypeInfo(record.filetype, record.creator, record.extension, kind);
        if (record.extension) CFRelease(record.extension);
        return status;
    }
}

OSStatus LSCopyKindStringForRef(const FSRef *file, CFStringRef *kind) {
    if (!kind) return -50;
    *kind = NULL;
    @autoreleasepool {
        OSStatus status;
        NSURL *url = urlForRef(file, &status);
        return status ?: LSCopyKindStringForURL((CFURLRef)url, kind);
    }
}

static OSStatus launchApplication(NSURL *url, LSLaunchFlags flags, CFURLRef *launched) {
    NSBundle *bundle = nil;
    if (!isApplicationBundle(url, &bundle)) return kLSNotAnApplicationErr;
    if ((flags & kLSLaunchInhibitBGOnly) && [[bundle objectForInfoDictionaryKey:@"LSBackgroundOnly"] boolValue])
        return kLSNoLaunchPermissionErr;
    if (!bundle.executablePath) return kLSNoExecutableErr;

    Class workspaceClass = NSClassFromString(@"NSWorkspace");
    if (!workspaceClass) {
        dlopen("/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit", RTLD_LAZY | RTLD_LOCAL);
        workspaceClass = NSClassFromString(@"NSWorkspace");
    }
    NSWorkspace *workspace = [workspaceClass sharedWorkspace];
    Class configurationClass = NSClassFromString(@"NSWorkspaceOpenConfiguration");
    NSWorkspaceOpenConfiguration *configuration = [configurationClass configuration];
    if (!configuration || ![workspace respondsToSelector:@selector(mineOpenApplicationAtURL:configuration:error:)])
        return -4;
    configuration.activates = !(flags & (kLSLaunchDontSwitch | kLSLaunchAndHide));
    configuration.addsToRecentItems = !(flags & kLSLaunchDontAddToRecents);
    configuration.createsNewApplicationInstance = !!(flags & kLSLaunchNewInstance);
    configuration.hides = !!(flags & kLSLaunchAndHide);
    NSError *error = nil;
    NSRunningApplication *app = [workspace mineOpenApplicationAtURL:url configuration:configuration error:&error];
    if (!app) {
        if (error.code == EACCES || error.code == EPERM) return kLSNoLaunchPermissionErr;
        if (error.code == ENOEXEC) return kLSNoExecutableErr;
        if (error.code == ENOTSUP) return -4;
        return kLSUnknownErr;
    }
    if (launched) *launched = (CFURLRef)[app.bundleURL retain];
    return 0;
}

OSStatus LSOpenFromURLSpec(const LSLaunchURLSpec *spec, CFURLRef *launched) {
    if (launched) *launched = NULL;
    if (!spec) return -50;
    if ((spec->appURL && CFGetTypeID(spec->appURL) != CFURLGetTypeID()) ||
        (spec->itemURLs && CFGetTypeID(spec->itemURLs) != CFArrayGetTypeID())) return -50;
    LSLaunchFlags flags = spec->launchFlags;
    const LSLaunchFlags workspaceFlags = kLSLaunchDontAddToRecents | kLSLaunchDontSwitch | kLSLaunchNewInstance |
                                        kLSLaunchAndHide | kLSLaunchInhibitBGOnly;
    const LSLaunchFlags supportedFlags = workspaceFlags | kLSLaunchDefaults | kLSLaunchAsync |
                                        kLSLaunchNoParams | kLSLaunchStartClassic;
    if (spec->passThruParams || spec->asyncRefCon || (flags & ~supportedFlags)) return -4;
    @autoreleasepool {
        NSArray *items = (NSArray *)spec->itemURLs;
        if (spec->appURL) {
            if (items.count) return -4;
            return launchApplication((NSURL *)spec->appURL, flags, launched);
        }
        if (!items.count) return -50;
        for (id item in items) {
            if (![item isKindOfClass:NSURL.class] || ![item scheme].length) return -50;
            if ((flags & workspaceFlags) && !isApplicationBundle(item, NULL)) return -4;
        }
        for (NSUInteger i = 0; i < items.count; ++i) {
            NSURL *url = items[i];
            if (isApplicationBundle(url, NULL)) {
                OSStatus status = launchApplication(url, flags, i == 0 ? launched : NULL);
                if (status) return status;
            } else {
                int error = mine_workspace_open(url.absoluteURL.absoluteString.UTF8String);
                if (error) return error == ENOENT ? kLSApplicationNotFoundErr : fileStatus(error);
            }
        }
    }
    return 0;
}

OSStatus LSOpenCFURLRef(CFURLRef url, CFURLRef *launched) {
    if (!url || CFGetTypeID(url) != CFURLGetTypeID()) {
        if (launched) *launched = NULL;
        return -50;
    }
    @autoreleasepool {
        LSLaunchURLSpec spec = {.itemURLs = (CFArrayRef)@[(NSURL *)url], .launchFlags = kLSLaunchDefaults};
        return LSOpenFromURLSpec(&spec, launched);
    }
}

OSStatus _LSSetApplicationLaunchServicesServerConnectionStatus(uint64_t flags, void *connection) {
    (void)flags; (void)connection;
    return 0;
}

// Mine has no Launch Services registration database, so there is no default
// role handler to resolve. Report kLSApplicationNotFoundErr rather than guess a
// bundle; callers already handle a missing handler for unregistered types.
OSStatus LSGetApplicationForURL(CFURLRef reference, LSRolesMask roles, FSRef *appRef,
                                CFURLRef *appURL) {
    (void)roles;
    if (appRef) *appRef = (FSRef){0};
    if (appURL) *appURL = NULL;
    if (!reference || CFGetTypeID(reference) != CFURLGetTypeID()) return -50;
    return kLSApplicationNotFoundErr;
}

OSStatus LSCopyApplicationURLsForURL(CFURLRef reference, LSRolesMask roles, CFArrayRef *appURLs) {
    (void)roles;
    if (appURLs) *appURLs = NULL;
    if (!reference || CFGetTypeID(reference) != CFURLGetTypeID()) return -50;
    return kLSApplicationNotFoundErr;
}

CFArrayRef LSCopyAllRoleHandlersForContentType(CFStringRef contentType, LSRolesMask roles) {
    (void)contentType;
    (void)roles;
    return NULL;
}
