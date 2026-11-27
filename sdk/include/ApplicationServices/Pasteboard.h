/* SPDX-License-Identifier: MIT -- public Pasteboard ABI. */
#pragma once
#include <CoreServices/Files.h>
#include <CoreFoundation/CFArray.h>
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CFString.h>

typedef struct OpaquePasteboardRef *PasteboardRef;
typedef void *PasteboardItemID;
typedef uint32_t PasteboardSyncFlags, PasteboardFlavorFlags;
typedef OSStatus (*PasteboardPromiseKeeperProcPtr)(PasteboardRef, PasteboardItemID,
                                                 CFStringRef, void *);
enum {
    badPasteboardSyncErr = -25130,
    badPasteboardIndexErr = -25131,
    badPasteboardItemErr = -25132,
    badPasteboardFlavorErr = -25133,
    duplicatePasteboardFlavorErr = -25134,
    notPasteboardOwnerErr = -25135,
    noPasteboardPromiseKeeperErr = -25136
};
enum { kPasteboardModified = 1, kPasteboardClientIsOwner = 2 };
enum {
    kPasteboardFlavorNoFlags = 0,
    kPasteboardFlavorSenderOnly = 1,
    kPasteboardFlavorSenderTranslated = 2,
    kPasteboardFlavorNotSaved = 4,
    kPasteboardFlavorRequestOnly = 8,
    kPasteboardFlavorSystemTranslated = 256,
    kPasteboardFlavorPromised = 512
};
#define kPasteboardClipboard CFSTR("com.apple.pasteboard.clipboard")
#define kPasteboardFind CFSTR("com.apple.pasteboard.find")
#define kPasteboardUniqueName ((CFStringRef)0)
#define kPasteboardPromisedData ((CFDataRef)0)
#define kPasteboardResolveAllPromises ((PasteboardRef)0)

CF_EXTERN_C_BEGIN
OSStatus PasteboardCreate(CFStringRef, PasteboardRef *);
OSStatus PasteboardCopyName(PasteboardRef, CFStringRef *);
OSStatus PasteboardClear(PasteboardRef);
PasteboardSyncFlags PasteboardSynchronize(PasteboardRef);
OSStatus PasteboardGetItemCount(PasteboardRef, ItemCount *);
OSStatus PasteboardGetItemIdentifier(PasteboardRef, CFIndex, PasteboardItemID *);
OSStatus PasteboardCopyItemFlavors(PasteboardRef, PasteboardItemID, CFArrayRef *);
OSStatus PasteboardGetItemFlavorFlags(PasteboardRef, PasteboardItemID, CFStringRef,
                                     PasteboardFlavorFlags *);
OSStatus PasteboardCopyItemFlavorData(PasteboardRef, PasteboardItemID, CFStringRef, CFDataRef *);
OSStatus PasteboardPutItemFlavor(PasteboardRef, PasteboardItemID, CFStringRef, CFDataRef,
                                PasteboardFlavorFlags);
OSStatus PasteboardSetPromiseKeeper(PasteboardRef, PasteboardPromiseKeeperProcPtr, void *);
OSStatus PasteboardResolvePromises(PasteboardRef);
CF_EXTERN_C_END
