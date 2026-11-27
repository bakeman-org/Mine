/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSFileVersion.h>

@class NSDictionary;

__attribute__((visibility("hidden")))
void mineNotifyFileVersionChange(NSString *document, NSDictionary *metadata, BOOL gained);

__attribute__((visibility("hidden")))
NSFileVersion *mineFileVersionFromPresenterRecord(NSString *document, NSDictionary *metadata, BOOL gained);
