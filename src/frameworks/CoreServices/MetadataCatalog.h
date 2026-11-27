/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <sys/stat.h>

NSString *mine_metadata_catalog_directory(void);
NSString *mine_metadata_writable_catalog_directory(void);

@interface MineMetadataCatalog : NSObject
- (NSArray *)entriesAtPath:(NSString *)path stamp:(const struct stat *)stamp;
- (NSArray *)indexedRootsLocal:(BOOL)local remote:(BOOL)remote;
- (void)registerRoot:(NSURL *)root;
- (void)flush;
@end
