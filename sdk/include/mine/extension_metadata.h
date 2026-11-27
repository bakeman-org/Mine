/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSObjCRuntime.h>
@class NSBundle, NSDictionary, NSError;
FOUNDATION_EXPORT NSDictionary *mineExtensionInfo(NSBundle *bundle, NSError **error);
FOUNDATION_EXPORT NSBundle *mineExtensionContainer(NSBundle *bundle);
