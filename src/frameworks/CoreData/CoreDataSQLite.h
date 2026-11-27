/* SPDX-License-Identifier: MIT -- private real SQLite backing, no public SQLite schema claim. */
#import <CoreData/CoreData.h>
@interface MineCDSQLiteBackend : NSObject
+ (NSDictionary *)metadataAtURL:(NSURL *)url error:(NSError **)error;
- (instancetype)initWithURL:(NSURL *)url model:(NSDictionary *)model options:(NSDictionary *)options error:(NSError **)error;
@property(readonly,copy) NSString *storeUUID;
@property(readonly,copy) NSDictionary *storeMetadata;
- (BOOL)isReadOnly;
- (BOOL)setReadOnly:(BOOL)value error:(NSError **)error;
- (NSString *)tokenForNewObjectInEntity:(NSString *)entity error:(NSError **)error;
- (NSDictionary *)readRecords:(NSError **)error;
- (NSDictionary *)beginWrite:(NSError **)error;
- (BOOL)writeMetadata:(NSDictionary *)metadata error:(NSError **)error;
- (BOOL)commitRecords:(NSDictionary *)next previous:(NSDictionary *)previous error:(NSError **)error;
- (void)rollback;
- (void)close;
@end
