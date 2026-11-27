/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSMetadataAttributes.h>
#import <Foundation/NSNotification.h>
#import <Foundation/NSDate.h>

@class NSURL, NSPredicate, NSSortDescriptor, NSMetadataQueryAttributeValueTuple, NSMetadataQueryResultGroup;
@protocol NSMetadataQueryDelegate;
FOUNDATION_EXPORT NSNotificationName const NSMetadataQueryDidStartGatheringNotification, NSMetadataQueryGatheringProgressNotification;
FOUNDATION_EXPORT NSNotificationName const NSMetadataQueryDidFinishGatheringNotification, NSMetadataQueryDidUpdateNotification;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUpdateAddedItemsKey, *const NSMetadataQueryUpdateChangedItemsKey;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUpdateRemovedItemsKey, *const NSMetadataQueryResultContentRelevanceAttribute;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUserHomeScope, *const NSMetadataQueryLocalComputerScope;
FOUNDATION_EXPORT NSString *const NSMetadataQueryNetworkScope, *const NSMetadataQueryIndexedLocalComputerScope;
FOUNDATION_EXPORT NSString *const NSMetadataQueryIndexedNetworkScope, *const NSMetadataQueryUbiquitousDataScope;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUbiquitousDocumentsScope, *const NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope;

@interface NSMetadataItem : NSObject
- (instancetype)initWithURL:(NSURL *)url;
@property(readonly, copy) NSArray<NSString *> *attributes;
- (id)valueForAttribute:(NSString *)attribute;
- (NSDictionary<NSString *, id> *)valuesForAttributes:(NSArray<NSString *> *)attributes;
@end

@interface NSMetadataQuery : NSObject
@property(assign) id<NSMetadataQueryDelegate> delegate;
@property(copy) NSPredicate *predicate;
@property(copy) NSArray<NSSortDescriptor *> *sortDescriptors;
@property(copy) NSArray<NSString *> *valueListAttributes, *groupingAttributes;
@property(copy) NSArray *searchScopes, *searchItems;
@property NSTimeInterval notificationBatchingInterval;
@property(retain) NSOperationQueue *operationQueue;
@property(readonly, getter=isStarted) BOOL started;
@property(readonly, getter=isGathering) BOOL gathering;
@property(readonly, getter=isStopped) BOOL stopped;
@property(readonly) NSUInteger resultCount;
@property(readonly, copy) NSArray *results;
@property(readonly, copy) NSDictionary<NSString *, NSArray<NSMetadataQueryAttributeValueTuple *> *> *valueLists;
@property(readonly, copy) NSArray<NSMetadataQueryResultGroup *> *groupedResults;
- (BOOL)startQuery;
- (void)stopQuery;
- (void)disableUpdates;
- (void)enableUpdates;
- (id)resultAtIndex:(NSUInteger)index;
- (NSUInteger)indexOfResult:(id)result;
- (id)valueOfAttribute:(NSString *)attribute forResultAtIndex:(NSUInteger)index;
#if __has_feature(blocks)
- (void)enumerateResultsUsingBlock:(void (^)(id, NSUInteger, BOOL *))block;
- (void)enumerateResultsWithOptions:(NSEnumerationOptions)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block;
#endif
@end

@protocol NSMetadataQueryDelegate <NSObject>
@optional
- (id)metadataQuery:(NSMetadataQuery *)query replacementObjectForResultObject:(NSMetadataItem *)result;
- (id)metadataQuery:(NSMetadataQuery *)query replacementValueForAttribute:(NSString *)attribute value:(id)value;
@end

@interface NSMetadataQueryAttributeValueTuple : NSObject
@property(readonly, copy) NSString *attribute;
@property(readonly, retain) id value;
@property(readonly) NSUInteger count;
@end

@interface NSMetadataQueryResultGroup : NSObject
@property(readonly, copy) NSString *attribute;
@property(readonly, retain) id value;
@property(readonly, copy) NSArray<NSMetadataQueryResultGroup *> *subgroups;
@property(readonly) NSUInteger resultCount;
@property(readonly, copy) NSArray *results;
- (id)resultAtIndex:(NSUInteger)index;
@end
