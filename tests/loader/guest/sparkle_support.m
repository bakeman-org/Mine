/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <CoreServices/CoreServices.h>
#include <dlfcn.h>
int main(int argc,char **argv) {
    char directory[]="/tmp/mine-sparkle-support-XXXXXX";CHECK(mkdtemp(directory) && !setenv("XDG_DATA_HOME",directory,1));
    @autoreleasepool {
        NSString *root=[NSString stringWithUTF8String:directory];
        @try {
            CHECK([(id)kCFBundleIdentifierKey isEqual:@"CFBundleIdentifier"] && [(id)kCFBundleNameKey isEqual:@"CFBundleName"]);
            CHECK([(id)kCFBundleVersionKey isEqual:@"CFBundleVersion"] && [(id)kUTTypeApplication isEqual:@"com.apple.application"] && [(id)kUTTypeBundle isEqual:@"com.apple.bundle"]);
            CFStringRef app=(CFStringRef)@"org.mine.sparkle-preferences",key=(CFStringRef)@"SUHasLaunchedBefore";
            CFPreferencesSetValue(key,(CFPropertyListRef)@YES,app,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
            CHECK(CFPreferencesSynchronize(app,kCFPreferencesCurrentUser,kCFPreferencesAnyHost));
            id value=(id)CFPreferencesCopyAppValue(key,app);CHECK([value isEqual:@YES]);[value release];
            NSUserDefaults *defaults=[[[NSUserDefaults alloc] initWithSuiteName:(id)app] autorelease];CHECK([defaults boolForKey:(id)key]);
            CFPreferencesSetValue(key,NULL,app,kCFPreferencesCurrentUser,kCFPreferencesAnyHost);
            CHECK(CFPreferencesSynchronize(app,kCFPreferencesCurrentUser,kCFPreferencesAnyHost) && !CFPreferencesCopyAppValue(key,app));
            CHECK(!CFPreferencesSynchronize(app,(CFStringRef)@"unsupported-user",kCFPreferencesAnyHost));
            NSString *file=[root stringByAppendingPathComponent:@"plain"];
            CHECK([[@"ordinary" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:file atomically:YES]);
            id alias=nil;NSError *error=nil;
            CHECK([[NSURL fileURLWithPath:file] getResourceValue:&alias forKey:NSURLIsAliasFileKey error:&error] && ![alias boolValue] && !error);
            if(argc==2){
                CHECK([[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]] getResourceValue:&alias forKey:NSURLIsAliasFileKey error:&error]);
                CHECK([alias boolValue] && !error);
            }
            void *cf=dlopen("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation",RTLD_NOW|RTLD_FIRST);CHECK(cf);
            CFDictionaryRef (*copyInfo)(CFURLRef)=(CFDictionaryRef (*)(CFURLRef))dlsym(cf,"CFBundleCopyInfoDictionaryInDirectory");
            CHECK(copyInfo && !copyInfo(NULL));
            CFStringEncoding (*encodingForName)(CFStringRef)=(CFStringEncoding (*)(CFStringRef))dlsym(cf,"CFStringConvertIANACharSetNameToEncoding");
            CHECK(encodingForName && encodingForName(NULL)==kCFStringEncodingInvalidId);
            CHECK(encodingForName(CFSTR("utf-8"))==kCFStringEncodingUTF8 && encodingForName(CFSTR("US-ASCII"))==kCFStringEncodingASCII);
            CHECK(encodingForName(CFSTR("ISO-8859-1"))==kCFStringEncodingISOLatin1 && encodingForName(CFSTR("windows-1252"))==0x0500);
            CHECK(encodingForName(CFSTR("EUC-JP"))==0x0920 && encodingForName(CFSTR("not-a-real-encoding"))==kCFStringEncodingInvalidId);
            CFDictionaryRef info=copyInfo((CFURLRef)NSBundle.mainBundle.bundleURL);
            CHECK(info && CFEqual(info,(CFDictionaryRef)NSBundle.mainBundle.infoDictionary));
            if(info)CFRelease(info);
            CHECK(dlsym(cf,"OBJC_CLASS_$_NSInvocation")==NSInvocation.class);
            CHECK(dlsym(cf,"NSGetSizeAndAlignment")==&NSGetSizeAndAlignment);
            CHECK(dlsym(cf,"NSURLIsAliasFileKey")==&NSURLIsAliasFileKey);
            void *services=dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices",RTLD_NOW|RTLD_FIRST);
            void *math=dlopen("/usr/lib/system/libsystem_m.dylib",RTLD_NOW|RTLD_FIRST);CHECK(services && math);
            double (*powerOfTwo)(double)=dlsym(services,"exp2");CHECK(powerOfTwo && (void *)powerOfTwo==dlsym(math,"exp2"));
            CHECK(powerOfTwo(10)==1024 && powerOfTwo(-2)==.25);
        } @finally { [NSFileManager.defaultManager removeItemAtPath:root error:NULL]; }
    }
    puts("sparkle-support:CF forwarding bundle UTI constants preferences persistence and Finder alias metadata");return 0;
}
