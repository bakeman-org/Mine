/* SPDX-License-Identifier: MIT */
#pragma once
#import <CoreData/CoreData.h>

@interface NSMappingModel : NSObject
+ (instancetype)mappingModelFromBundles:(NSArray<NSBundle *> *)bundles
                         forSourceModel:(NSManagedObjectModel *)sourceModel
                       destinationModel:(NSManagedObjectModel *)destinationModel;
+ (instancetype)inferredMappingModelForSourceModel:(NSManagedObjectModel *)sourceModel
                                 destinationModel:(NSManagedObjectModel *)destinationModel
                                            error:(NSError **)error;
@end
