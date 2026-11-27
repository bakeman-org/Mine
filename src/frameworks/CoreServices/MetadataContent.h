/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
#include <CoreServices/Metadata.h>
#include <sys/stat.h>

void mine_mditem_copy_file_status(MDItemRef item, struct stat *status);
BOOL mine_metadata_predicate_uses_text(NSPredicate *predicate);
NSString *mine_metadata_trigram_phrase(NSPredicate *predicate);

@interface MineMetadataContent : NSObject
- (instancetype)initWithTrigramPhrase:(NSString *)phrase;
- (BOOL)evaluate:(NSPredicate *)predicate item:(MDItemRef)item path:(NSString *)path;
- (void)flush;
@end
