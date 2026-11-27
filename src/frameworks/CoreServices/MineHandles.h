/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <CoreServices/Resources.h>

NSData *mineCopyHandleData(Handle handle) __attribute__((ns_returns_retained));
BOOL mineReplaceHandleData(Handle handle,NSData *data);
NSDictionary<NSNumber *,NSData *> *mineCopyResourcesOfType(const FSRef *file,ResType type,OSErr *status)
    __attribute__((ns_returns_retained));
