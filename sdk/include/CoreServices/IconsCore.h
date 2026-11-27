/* SPDX-License-Identifier: MIT */
#pragma once
#include <CoreServices/Folders.h>
#include <CoreServices/Resources.h>

typedef struct OpaqueIconRef *IconRef;
enum {
    kSystemIconsCreator = 'macs',
    kGenericDocumentIcon = 'docu',
    kGenericApplicationIcon = 'APPL',
    kGenericFolderIcon = 'fldr',
    kIconServicesNoSuchIconErr = -2580
};

CF_EXTERN_C_BEGIN
/* A successful lookup acquires a reference for ReleaseIconRef. */
OSErr GetIconRef(int16_t volume, OSType creator, OSType type, IconRef *icon);
OSErr ReleaseIconRef(IconRef icon);
CF_EXTERN_C_END
