/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreServices/Backup.h>
#include <errno.h>

Boolean CSBackupIsItemExcluded(CFURLRef item,Boolean *excludeByPath) {
    if (excludeByPath)*excludeByPath=0;
    NSURL *url=(id)item;
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL)return 0;
    @autoreleasepool {
        for (NSURL *current=url.URLByStandardizingPath;current;) {
            NSNumber *value=nil;
            if ([current getResourceValue:&value forKey:NSURLIsExcludedFromBackupKey error:NULL] && value.boolValue)return 1;
            NSURL *parent=current.URLByDeletingLastPathComponent;
            if (!parent || [current.path isEqual:parent.path])break;
            current=parent;
        }
    }
    return 0;
}

int32_t CSBackupSetItemExcluded(CFURLRef item,Boolean exclude,Boolean excludeByPath) {
    NSURL *url=(id)item;
    if (![url isKindOfClass:NSURL.class] || !url.isFileURL)return -50;
    if (excludeByPath)return -4;
    @autoreleasepool {
        NSError *error=nil;
        if ([url setResourceValue:@(!!exclude) forKey:NSURLIsExcludedFromBackupKey error:&error])return 0;
        if ([error.domain isEqual:NSPOSIXErrorDomain]) {
            switch (error.code) {
            case ENOENT:return -43;
            case EPERM:case EACCES:return -54;
            case ENOTSUP:return -4;
            }
        }
    }
    return -36;
}

CFStringRef CSCopyMachineName(void) {
    return (CFStringRef)[NSProcessInfo.processInfo.hostName copy];
}
