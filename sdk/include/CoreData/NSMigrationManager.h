/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreData/NSMappingModel.h>

@interface NSMigrationManager : NSObject
- (instancetype)initWithSourceModel:(NSManagedObjectModel *)sourceModel
                   destinationModel:(NSManagedObjectModel *)destinationModel;
@property(readonly, retain) NSManagedObjectModel *sourceModel, *destinationModel;
@property(readonly, retain) NSMappingModel *mappingModel;
@property(readonly) float migrationProgress;
@property(retain) NSDictionary *userInfo;
- (BOOL)migrateStoreFromURL:(NSURL *)sourceURL type:(NSString *)sourceType options:(NSDictionary *)sourceOptions
           withMappingModel:(NSMappingModel *)mappingModel toDestinationURL:(NSURL *)destinationURL
            destinationType:(NSString *)destinationType destinationOptions:(NSDictionary *)destinationOptions
                      error:(NSError **)error;
- (void)cancelMigrationWithError:(NSError *)error;
@end
