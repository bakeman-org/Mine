/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
#include <stdint.h>
@class NSString;
FOUNDATION_EXPORT NSString *NSFileTypeForHFSTypeCode(uint32_t code);
FOUNDATION_EXPORT uint32_t NSHFSTypeCodeFromFileType(NSString *type);
FOUNDATION_EXPORT NSString *NSHFSTypeOfFile(NSString *path);
