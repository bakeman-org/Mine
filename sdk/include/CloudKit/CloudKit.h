/* SPDX-License-Identifier: MIT -- actual local models and unavailable service errors. */
#pragma once
#import <Foundation/Foundation.h>
FOUNDATION_EXPORT NSString *const CKErrorDomain,*const CKCurrentUserDefaultName,*const CKRecordZoneDefaultName;
enum {CKErrorServiceUnavailable=6,CKErrorOperationCancelled=20};
typedef NSInteger CKAccountStatus,CKDatabaseScope;
enum {CKAccountStatusCouldNotDetermine=0,CKAccountStatusAvailable=1,CKAccountStatusRestricted=2,CKAccountStatusNoAccount=3};
enum {CKDatabaseScopePublic=1,CKDatabaseScopePrivate=2,CKDatabaseScopeShared=3};
@protocol CKRecordValue <NSObject,NSCopying,NSSecureCoding>
@end
@class CKRecord,CKDatabase,CKQueryOperation,CKRecordID,CKRecordZoneID;
@interface CKRecordZoneID : NSObject <NSCopying,NSSecureCoding> {NSString *_zoneName,*_ownerName;}
- (instancetype)initWithZoneName:(NSString *)name ownerName:(NSString *)owner
    __attribute__((swift_private, swift_name("init(__zoneName:ownerName:)")));
@property(readonly,copy) NSString *zoneName,*ownerName;
@end
@interface CKRecordID : NSObject <NSCopying,NSSecureCoding> {NSString *_recordName;CKRecordZoneID *_zoneID;}
- (instancetype)initWithRecordName:(NSString *)name
    __attribute__((swift_private, swift_name("init(__recordName:)")));
- (instancetype)initWithRecordName:(NSString *)name zoneID:(CKRecordZoneID *)zone
    __attribute__((swift_private, swift_name("init(__recordName:zoneID:)")));
@property(readonly,copy) NSString *recordName;
@property(readonly,copy) CKRecordZoneID *zoneID;
@end
@interface CKRecord : NSObject <NSCopying, NSSecureCoding> {NSString *_recordType;CKRecordID *_recordID;NSMutableDictionary *_values;}
- (instancetype)initWithRecordType:(NSString *)type
    __attribute__((swift_private, swift_name("init(__recordType:)")));
- (instancetype)initWithRecordType:(NSString *)type recordID:(CKRecordID *)recordID
    __attribute__((swift_private, swift_name("init(__recordType:recordID:)")));
@property(readonly, copy) NSString *recordType;
@property(readonly, copy) CKRecordID *recordID;
- (id)objectForKey:(NSString *)key;
- (void)setObject:(id)object forKey:(NSString *)key;
- (id)objectForKeyedSubscript:(NSString *)key;
- (void)setObject:(id)object forKeyedSubscript:(NSString *)key;
@end
@interface CKRecordZone : NSObject <NSCopying,NSSecureCoding> {CKRecordZoneID *_zoneID;}
- (instancetype)initWithZoneName:(NSString *)name;
- (instancetype)initWithZoneID:(CKRecordZoneID *)zone;
@property(readonly,copy) CKRecordZoneID *zoneID;
@end
@interface CKAsset : NSObject <CKRecordValue> {NSURL *_fileURL;}
- (instancetype)initWithFileURL:(NSURL *)url;
@property(readonly,copy) NSURL *fileURL;
@end
@interface CKQueryCursor : NSObject <NSCopying, NSSecureCoding>
@end
@interface CKQuery : NSObject <NSCopying> {NSString *_recordType;NSPredicate *_predicate;NSArray *_sortDescriptors;}
- (instancetype)initWithRecordType:(NSString *)type predicate:(NSPredicate *)predicate
    __attribute__((swift_private, swift_name("init(__recordType:predicate:)")));
@property(readonly,copy) NSString *recordType;
@property(readonly,copy) NSPredicate *predicate;
@property(copy) NSArray *sortDescriptors;
@end
@interface CKOperationConfiguration : NSObject <NSCopying> {NSInteger _qualityOfService;BOOL _allowsCellularAccess;double _timeoutIntervalForRequest,_timeoutIntervalForResource;}
@property NSInteger qualityOfService;
@property BOOL allowsCellularAccess;
@property double timeoutIntervalForRequest,timeoutIntervalForResource;
@end
@interface CKOperationGroup : NSObject {NSString *_name,*_operationGroupID;CKOperationConfiguration *_defaultConfiguration;}
@property(copy) NSString *name;
@property(readonly, copy) NSString *operationGroupID;
@property(copy) CKOperationConfiguration *defaultConfiguration;
@end
@interface CKOperation : NSOperation {CKOperationConfiguration *_configuration;CKOperationGroup *_group;NSString *_operationID;BOOL _delivered;NSInteger _qualityOfService;}
@property(copy) CKOperationConfiguration *configuration;
@property(retain) CKOperationGroup *group;
@property(readonly, copy) NSString *operationID
    __attribute__((swift_private, swift_name("__operationID")));
@property NSInteger qualityOfService;
@end
@interface CKFetchRecordsOperation : CKOperation {NSArray *_recordIDs,*_desiredKeys;void(^_fetchRecordsCompletionBlock)(NSDictionary*,NSError*);void(^_perRecordCompletionBlock)(CKRecord*,CKRecordID*,NSError*);void(^_perRecordProgressBlock)(CKRecordID*,double);}
- (instancetype)initWithRecordIDs:(NSArray *)ids;
@property(copy) NSArray *recordIDs;
@property(copy) NSArray *desiredKeys __attribute__((swift_private, swift_name("__desiredKeys")));
@property(copy) void(^fetchRecordsCompletionBlock)(NSDictionary*,NSError*);
@property(copy) void(^perRecordCompletionBlock)(CKRecord*,CKRecordID*,NSError*);
@property(copy) void(^perRecordProgressBlock)(CKRecordID*,double);
@end
@interface CKQueryOperation : CKOperation {CKQuery *_query;CKRecordZoneID *_zoneID;NSArray *_desiredKeys;NSUInteger _resultsLimit;void(^_recordFetchedBlock)(CKRecord*);void(^_queryCompletionBlock)(id,NSError*);}
- (instancetype)initWithQuery:(CKQuery *)query;
@property(copy) CKQuery *query;
@property(copy) CKRecordZoneID *zoneID;
@property(copy) NSArray *desiredKeys __attribute__((swift_private, swift_name("__desiredKeys")));
@property NSUInteger resultsLimit;
@property(copy) void(^recordFetchedBlock)(CKRecord*);
@property(copy) void(^queryCompletionBlock)(id,NSError*);
@end
@interface CKDatabase : NSObject {CKDatabaseScope _databaseScope;NSOperationQueue *_queue;}
@property(readonly) CKDatabaseScope databaseScope;
- (void)addOperation:(CKOperation *)operation;
@end
@interface CKContainer : NSObject {NSString *_containerIdentifier;NSOperationQueue *_queue;CKDatabase *_databases[3];}
+ (instancetype)containerWithIdentifier:(NSString *)identifier;
@property(readonly,copy) NSString *containerIdentifier;
@property(readonly,retain) CKDatabase *publicCloudDatabase,*privateCloudDatabase,*sharedCloudDatabase;
- (CKDatabase *)databaseWithDatabaseScope:(CKDatabaseScope)scope;
- (void)accountStatusWithCompletionHandler:(void(^)(CKAccountStatus,NSError*))callback;
- (void)fetchUserRecordIDWithCompletionHandler:(void(^)(CKRecordID*,NSError*))callback;
- (void)addOperation:(CKOperation *)operation;
@end

@interface CKDatabase (MineConfigurationScope)
- (CKDatabase * _Nonnull)mineDatabaseWithConfiguration:(CKOperationConfiguration * _Nullable)configuration
                                                 group:(CKOperationGroup * _Nullable)group
    __attribute__((swift_name("mineDatabase(with:group:)")));
@end

@interface CKContainer (MineConfigurationScope)
- (CKContainer * _Nonnull)mineContainerWithConfiguration:(CKOperationConfiguration * _Nullable)configuration
                                                   group:(CKOperationGroup * _Nullable)group
    __attribute__((swift_name("mineContainer(with:group:)")));
@end
