/* SPDX-License-Identifier: MIT -- configured launch of a guest application bundle. */
#import <CoreServices/LSSharedFileList.h>
NSWorkspaceLaunchConfigurationKey const NSWorkspaceLaunchConfigurationEnvironment=@"NSWorkspaceLaunchConfigurationEnvironment";
NSWorkspaceLaunchConfigurationKey const NSWorkspaceLaunchConfigurationAppleEvent=@"NSWorkspaceLaunchConfigurationAppleEvent";
NSWorkspaceLaunchConfigurationKey const NSWorkspaceLaunchConfigurationArchitecture=@"NSWorkspaceLaunchConfigurationArchitecture";

@implementation NSWorkspaceOpenConfiguration
+ (instancetype)configuration { return [[[self alloc] init] autorelease]; }
- (instancetype)init {
    if ((self = [super init])) {
        _activates = _addsToRecentItems = _allowsRunningApplicationSubstitution = _promptsUserIfNeeded = YES;
        _architecture = -1; /* CPU_TYPE_ANY */
        _arguments = [@[] copy];
        _environment = [@{} copy];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    NSWorkspaceOpenConfiguration *copy = [[[self class] allocWithZone:zone] init];
    copy.activates = self.activates;
    copy.addsToRecentItems = self.addsToRecentItems;
    copy.allowsRunningApplicationSubstitution = self.allowsRunningApplicationSubstitution;
    copy.createsNewApplicationInstance = self.createsNewApplicationInstance;
    copy.hides = self.hides;
    copy.hidesOthers = self.hidesOthers;
    copy.promptsUserIfNeeded = self.promptsUserIfNeeded;
    copy.architecture = self.architecture;
    copy.arguments = self.arguments;
    copy.environment = self.environment;
    copy.appleEvent = self.appleEvent;
    return copy;
}
- (void)dealloc {
    [_arguments release];
    [_environment release];
    [_appleEvent release];
    [super dealloc];
}
@end

@interface NSRunningApplication (MineWorkspaceLaunch)
- (instancetype)mineInit:(pid_t)pid bundle:(NSBundle *)bundle;
@end

static NSError *openError(int code, NSString *reason, NSURL *url) {
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:reason forKey:NSLocalizedDescriptionKey];
    if (url) [info setObject:url forKey:NSURLErrorKey];
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:info];
}

static BOOL launchString(id value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    const char *bytes = [value UTF8String];
    return bytes && strlen(bytes) == [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
}

static NSRunningApplication *openRunningBundle(NSWorkspace *workspace, NSBundle *bundle, BOOL substitute) {
    NSString *path = bundle.bundlePath.stringByResolvingSymlinksInPath;
    NSRunningApplication *alternative = nil;
    for (NSRunningApplication *app in workspace.runningApplications) {
        if (app.terminated) continue;
        if ([path isEqual:app.bundleURL.path.stringByResolvingSymlinksInPath]) return app;
        if (substitute && [bundle.bundleIdentifier isEqual:app.bundleIdentifier]) alternative = app;
    }
    return alternative;
}

static NSRunningApplication *launchBundle(NSWorkspace *workspace, NSURL *url,
                                          NSWorkspaceOpenConfiguration *config, NSError **error) {
    NSBundle *bundle = url.isFileURL ? [NSBundle bundleWithURL:url] : nil;
    NSString *executable = [bundle objectForInfoDictionaryKey:@"CFBundleExecutable"];
    if (!config || ![executable isKindOfClass:NSString.class] || !executable.length ||
        ![executable isEqual:executable.lastPathComponent] ||
        ![NSFileManager.defaultManager isExecutableFileAtPath:bundle.executablePath]) {
        *error = openError(bundle ? ENOEXEC : EINVAL, @"The URL must identify an application bundle with an executable.", url);
        return nil;
    }
    if (config.appleEvent || config.hidesOthers || (config.architecture != -1 && config.architecture != 0x01000007)) {
        *error = openError(ENOTSUP, @"The requested first Apple event, desktop-wide hide or process architecture is unavailable.", url);
        return nil;
    }
    for (id argument in config.arguments) {
        if (!launchString(argument)) {
            *error = openError(EINVAL, @"The launch arguments must be strings without embedded nulls.", url);
            return nil;
        }
    }
    for (NSString *key in config.environment) {
        if (!launchString(key) || !key.length || [key rangeOfString:@"="].location != NSNotFound ||
            !launchString(config.environment[key])) {
            *error = openError(EINVAL, @"The launch environment contains an invalid key or value.", url);
            return nil;
        }
    }
    if (!config.createsNewApplicationInstance) {
        NSRunningApplication *app = openRunningBundle(workspace, bundle, config.allowsRunningApplicationSubstitution);
        if (app) {
            if (app.processIdentifier == NSProcessInfo.processInfo.processIdentifier) {
                if (config.hides) [NSApp performSelectorOnMainThread:@selector(hide:) withObject:nil waitUntilDone:NO];
                else if (config.activates) [NSApp activateIgnoringOtherApps:NO];
            } else if (config.hides || config.activates) {
                *error = openError(ENOTSUP, @"An external running application cannot currently be hidden or activated by this workspace.", url);
                return nil;
            }
            return app;
        }
    }
    NSTask *task = [[[NSTask alloc] init] autorelease];
    task.executableURL = bundle.executableURL;
    task.arguments = config.arguments;
    NSMutableDictionary *environment = [NSMutableDictionary dictionaryWithDictionary:NSProcessInfo.processInfo.environment];
    [environment addEntriesFromDictionary:config.environment];
    if (config.hides) environment[@"MINE_LOGIN_ITEM_HIDDEN"] = @"1";
    else [environment removeObjectForKey:@"MINE_LOGIN_ITEM_HIDDEN"];
    if (config.activates && !config.hides) environment[@"MINE_WORKSPACE_ACTIVATE"] = @"1";
    else [environment removeObjectForKey:@"MINE_WORKSPACE_ACTIVATE"];
    task.environment = environment;
    if (![task launchAndReturnError:error]) return nil;
    NSRunningApplication *app = [[[NSRunningApplication alloc] mineInit:task.processIdentifier bundle:bundle] autorelease];
    if (!app) *error = openError(ESRCH, @"The application exited while launching.", url);
    return app;
}

@implementation NSWorkspace (MineConfiguredLaunch)
- (NSRunningApplication *)mineOpenApplicationAtURL:(NSURL *)url
                                      configuration:(NSWorkspaceOpenConfiguration *)configuration
                                              error:(NSError **)error {
    NSRunningApplication *app;
    @synchronized(self) { app = launchBundle(self, url, configuration, error); }
    if (app && configuration.addsToRecentItems) {
        LSSharedFileListRef recent = LSSharedFileListCreate(NULL, kLSSharedFileListRecentApplicationItems, NULL);
        if (recent) {
            LSSharedFileListItemRef item = LSSharedFileListInsertItemURL(recent, kLSSharedFileListItemBeforeFirst,
                                                       NULL, NULL, (CFURLRef)app.bundleURL, NULL, NULL);
            if (item) CFRelease(item);
            CFRelease(recent);
        }
    }
    return app;
}
- (NSRunningApplication *)launchApplicationAtURL:(NSURL *)url options:(NSWorkspaceLaunchOptions)options
                                  configuration:(NSDictionary *)configuration error:(NSError **)error {
    if (options & NSWorkspaceLaunchAndPrint) {
        if (error) *error=openError(ENOTSUP,@"This operation requires a print event.",url);
        return nil;
    }
    NSWorkspaceOpenConfiguration *settings=[NSWorkspaceOpenConfiguration configuration];
    settings.promptsUserIfNeeded=(options & NSWorkspaceLaunchWithErrorPresentation)!=0;
    settings.activates=(options & NSWorkspaceLaunchWithoutActivation)==0;
    settings.addsToRecentItems=(options & NSWorkspaceLaunchWithoutAddingToRecents)==0;
    settings.createsNewApplicationInstance=(options & NSWorkspaceLaunchNewInstance)!=0;
    settings.hides=(options & NSWorkspaceLaunchAndHide)!=0;
    settings.hidesOthers=(options & NSWorkspaceLaunchAndHideOthers)!=0;
    id args=configuration[NSWorkspaceLaunchConfigurationArguments];
    id env=configuration[NSWorkspaceLaunchConfigurationEnvironment];
    id arch=configuration[NSWorkspaceLaunchConfigurationArchitecture];
    if ((args && ![args isKindOfClass:NSArray.class]) || (env && ![env isKindOfClass:NSDictionary.class]) ||
        (arch && ![arch isKindOfClass:NSNumber.class])) {
        if (error) *error=openError(EINVAL,@"The launch configuration has an invalid value.",url);
        return nil;
    }
    if (args) settings.arguments=args;
    if (env) settings.environment=env;
    if (arch) settings.architecture=[arch intValue];
    settings.appleEvent=configuration[NSWorkspaceLaunchConfigurationAppleEvent];
    NSError *failure=nil;
    NSRunningApplication *app=[self mineOpenApplicationAtURL:url configuration:settings error:&failure];
    if (!app && error) *error=failure;
    return app;
}
- (void)openApplicationAtURL:(NSURL *)url configuration:(NSWorkspaceOpenConfiguration *)configuration
           completionHandler:(void (^)(NSRunningApplication *, NSError *))handler {
    NSURL *target = [url copy];
    NSWorkspaceOpenConfiguration *settings = [configuration copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            NSRunningApplication *app = [self mineOpenApplicationAtURL:target configuration:settings error:&error];
            if (handler) handler(app, error);
        }
    });
    [settings release];
    [target release];
}
@end
