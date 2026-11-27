/* SPDX-License-Identifier: MIT */
#import "MineIconRefInternal.h"
#import <Foundation/Foundation.h>
#include <mine/workspace_abi.h>
#include <errno.h>
#include <stdlib.h>

@interface MineIconRef : NSObject {
  @public
    NSData *png;
}
@end

@implementation MineIconRef
- (void)dealloc {
    [png release];
    [super dealloc];
}
@end

static const char *systemIconName(OSType type) {
    switch (type) {
    case kGenericApplicationIcon: return "application-x-executable";
    case kGenericDocumentIcon: return "text-x-generic";
    case kGenericFolderIcon: return "folder";
    case 'ofld': return "folder-open";
    case 'desk': return "user-desktop";
    case 'trsh': return "user-trash";
    case 'flpy': return "media-floppy";
    case 'root':
    case 'hdsk': return "drive-harddisk";
    case 'cddr': return "media-optical";
    case 'gnet': return "network-workgroup";
    case 'note': return "dialog-information";
    case 'caut': return "dialog-warning";
    case 'stop': return "dialog-error";
    case 'ques': return "dialog-question";
    default: return NULL;
    }
}

OSErr GetIconRef(int16_t volume, OSType creator, OSType type, IconRef *icon) {
    (void)volume; // The desktop theme supplies system icons across volumes.
    if (!icon) return -50;
    *icon = NULL;
    const char *name = creator == kSystemIconsCreator ? systemIconName(type) : NULL;
    if (!name) return kIconServicesNoSuchIconErr;

    void *bytes = NULL;
    size_t length = 0;
    int status = mine_workspace_icon(name, 1, &bytes, &length);
    if (status || !bytes || !length) {
        free(bytes);
        return status == ENOMEM ? -108 : kIconServicesNoSuchIconErr;
    }
    MineIconRef *value = [MineIconRef new];
    if (!value) {
        free(bytes);
        return -108;
    }
    value->png = [[NSData alloc] initWithBytesNoCopy:bytes length:length freeWhenDone:YES];
    *icon = (IconRef)value;
    return 0;
}

CFDataRef MineIconRefPNGData(IconRef icon) {
    MineIconRef *value = (MineIconRef *)icon;
    return [value isKindOfClass:MineIconRef.class] ? (CFDataRef)value->png : NULL;
}

OSErr ReleaseIconRef(IconRef icon) {
    if (!MineIconRefPNGData(icon)) return -50;
    [(id)icon release];
    return 0;
}
