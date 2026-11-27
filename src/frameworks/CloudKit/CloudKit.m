/* SPDX-License-Identifier: MIT -- independently authored local CloudKit models.
 * No Apple CloudKit service backend: every remote operation completes with a
 * real unavailable error, never with fabricated accounts, records or success. */
#import <CloudKit/CloudKit.h>
#include <Block.h>
NSString *const CKErrorDomain=@"CKErrorDomain";
NSString *const CKCurrentUserDefaultName=@"__defaultOwner__";
NSString *const CKRecordZoneDefaultName=@"__defaultZone__";
static void required(id value,Class cls){if(!value||![value isKindOfClass:cls])@throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid CloudKit value type" userInfo:nil];}
static void requiredInit(id self,id value,Class cls){if(!value||![value isKindOfClass:cls]){[self release];@throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid CloudKit value type" userInfo:nil];}}
static CKRecordZoneID *defaultZone(void){return [[[CKRecordZoneID alloc]initWithZoneName:CKRecordZoneDefaultName ownerName:CKCurrentUserDefaultName]autorelease];}
static NSError *unavailable(BOOL cancelled){return [NSError errorWithDomain:CKErrorDomain code:cancelled?CKErrorOperationCancelled:CKErrorServiceUnavailable userInfo:@{NSLocalizedDescriptionKey:cancelled?@"Cloud operation cancelled":@"CloudKit service is unavailable in Mine"}];}
@implementation CKRecordZoneID
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)initWithZoneName:(NSString*)n ownerName:(NSString*)o{requiredInit(self,n,NSString.class);requiredInit(self,o,NSString.class);self=[super init];if(self){_zoneName=[n copy];_ownerName=[o copy];}return self;}
- (void)dealloc{[_zoneName release];[_ownerName release];[super dealloc];}
- (NSString*)zoneName{return _zoneName;}- (NSString*)ownerName{return _ownerName;}
- (id)copyWithZone:(NSZone*)z{(void)z;return[self retain];}
- (BOOL)isEqual:(id)x{return x==self||([x isKindOfClass:CKRecordZoneID.class]&&[_zoneName isEqual:[x zoneName]]&&[_ownerName isEqual:[x ownerName]]);}
- (NSUInteger)hash{return _zoneName.hash^_ownerName.hash;}
- (void)encodeWithCoder:(NSCoder*)c{[c encodeObject:_zoneName forKey:@"zoneName"];[c encodeObject:_ownerName forKey:@"ownerName"];}
- (instancetype)initWithCoder:(NSCoder*)c{return[self initWithZoneName:[c decodeObjectOfClass:NSString.class forKey:@"zoneName"] ownerName:[c decodeObjectOfClass:NSString.class forKey:@"ownerName"]];}
@end
@implementation CKRecordID
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)initWithRecordName:(NSString*)n{return[self initWithRecordName:n zoneID:defaultZone()];}
- (instancetype)initWithRecordName:(NSString*)n zoneID:(CKRecordZoneID*)z{requiredInit(self,n,NSString.class);requiredInit(self,z,CKRecordZoneID.class);self=[super init];if(self){_recordName=[n copy];_zoneID=[z copy];}return self;}
- (void)dealloc{[_recordName release];[_zoneID release];[super dealloc];}
- (NSString*)recordName{return _recordName;}- (CKRecordZoneID*)zoneID{return _zoneID;}
- (id)copyWithZone:(NSZone*)z{(void)z;return[self retain];}
- (BOOL)isEqual:(id)x{return x==self||([x isKindOfClass:CKRecordID.class]&&[_recordName isEqual:[x recordName]]&&[_zoneID isEqual:[x zoneID]]);}
- (NSUInteger)hash{return _recordName.hash^_zoneID.hash;}
- (void)encodeWithCoder:(NSCoder*)c{[c encodeObject:_recordName forKey:@"recordName"];[c encodeObject:_zoneID forKey:@"zoneID"];}
- (instancetype)initWithCoder:(NSCoder*)c{return[self initWithRecordName:[c decodeObjectOfClass:NSString.class forKey:@"recordName"] zoneID:[c decodeObjectOfClass:CKRecordZoneID.class forKey:@"zoneID"]];}
@end
@implementation CKRecord
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)initWithRecordType:(NSString*)t{return[self initWithRecordType:t recordID:[[[CKRecordID alloc]initWithRecordName:[NSUUID UUID].UUIDString]autorelease]];}
- (instancetype)initWithRecordType:(NSString*)t recordID:(CKRecordID*)i{requiredInit(self,t,NSString.class);requiredInit(self,i,CKRecordID.class);self=[super init];if(self){_recordType=[t copy];_recordID=[i copy];_values=[NSMutableDictionary new];}return self;}
- (NSString*)recordType{return _recordType;}- (CKRecordID*)recordID{return _recordID;}
- (id)objectForKey:(NSString*)k{return _values[k];}
- (void)setObject:(id)o forKey:(NSString*)k{if(o)_values[k]=o;else[_values removeObjectForKey:k];}
- (id)objectForKeyedSubscript:(NSString*)k{return[self objectForKey:k];}
- (void)setObject:(id)o forKeyedSubscript:(NSString*)k{[self setObject:o forKey:k];}
- (id)copyWithZone:(NSZone*)z{(void)z;CKRecord*r=[[[self class]alloc]initWithRecordType:_recordType recordID:_recordID];[r->_values addEntriesFromDictionary:_values];return r;}
- (void)encodeWithCoder:(NSCoder*)c{[c encodeObject:_recordType forKey:@"recordType"];[c encodeObject:_recordID forKey:@"recordID"];[c encodeObject:_values forKey:@"values"];}
- (instancetype)initWithCoder:(NSCoder*)c{CKRecord*r=[self initWithRecordType:[c decodeObjectOfClass:NSString.class forKey:@"recordType"] recordID:[c decodeObjectOfClass:CKRecordID.class forKey:@"recordID"]];NSDictionary*d=[c decodeObjectOfClasses:[NSSet setWithObjects:NSDictionary.class,NSString.class,NSNumber.class,NSData.class,NSDate.class,NSArray.class,nil] forKey:@"values"];if([d isKindOfClass:NSDictionary.class])[r->_values addEntriesFromDictionary:d];return r;}
- (void)dealloc{[_recordType release];[_recordID release];[_values release];[super dealloc];}
@end
@implementation CKRecordZone
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)initWithZoneName:(NSString*)n{return[self initWithZoneID:[[[CKRecordZoneID alloc]initWithZoneName:n ownerName:CKCurrentUserDefaultName]autorelease]];}
- (instancetype)initWithZoneID:(CKRecordZoneID*)z{requiredInit(self,z,CKRecordZoneID.class);self=[super init];if(self)_zoneID=[z copy];return self;}
- (CKRecordZoneID*)zoneID{return _zoneID;}- (void)dealloc{[_zoneID release];[super dealloc];}
- (id)copyWithZone:(NSZone*)z{(void)z;return[self retain];}
- (void)encodeWithCoder:(NSCoder*)c{[c encodeObject:_zoneID forKey:@"zoneID"];}
- (instancetype)initWithCoder:(NSCoder*)c{return[self initWithZoneID:[c decodeObjectOfClass:CKRecordZoneID.class forKey:@"zoneID"]];}
@end
@implementation CKAsset
+ (BOOL)supportsSecureCoding{return YES;}
- (instancetype)initWithFileURL:(NSURL*)u{requiredInit(self,u,NSURL.class);if(!u.isFileURL){[self release];@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"CKAsset requires a file URL" userInfo:nil];}self=[super init];if(self)_fileURL=[u copy];return self;}
- (NSURL*)fileURL{return _fileURL;}- (void)dealloc{[_fileURL release];[super dealloc];}
- (id)copyWithZone:(NSZone*)z{(void)z;return[self retain];}
- (void)encodeWithCoder:(NSCoder*)c{[c encodeObject:_fileURL forKey:@"fileURL"];}
- (instancetype)initWithCoder:(NSCoder*)c{return[self initWithFileURL:[c decodeObjectOfClass:NSURL.class forKey:@"fileURL"]];}
@end
@implementation CKQueryCursor
+ (BOOL)supportsSecureCoding{return YES;}
- (id)copyWithZone:(NSZone*)z{(void)z;return[self retain];}
- (void)encodeWithCoder:(NSCoder*)c{(void)c;}
- (instancetype)initWithCoder:(NSCoder*)c{(void)c;return[self init];}
@end
@implementation CKQuery
@synthesize sortDescriptors=_sortDescriptors;
- (instancetype)initWithRecordType:(NSString*)t predicate:(NSPredicate*)p{requiredInit(self,t,NSString.class);requiredInit(self,p,NSPredicate.class);self=[super init];if(self){_recordType=[t copy];_predicate=[p copy];}return self;}
- (NSString*)recordType{return _recordType;}- (NSPredicate*)predicate{return _predicate;}
- (void)dealloc{[_recordType release];[_predicate release];[_sortDescriptors release];[super dealloc];}
- (id)copyWithZone:(NSZone*)z{(void)z;CKQuery*q=[[[self class]alloc]initWithRecordType:_recordType predicate:_predicate];q.sortDescriptors=_sortDescriptors;return q;}
@end
@implementation CKOperationConfiguration
@synthesize qualityOfService=_qualityOfService,allowsCellularAccess=_allowsCellularAccess,timeoutIntervalForRequest=_timeoutIntervalForRequest,timeoutIntervalForResource=_timeoutIntervalForResource;
- (instancetype)init{self=[super init];if(self)_allowsCellularAccess=YES;return self;}
- (id)copyWithZone:(NSZone*)z{(void)z;CKOperationConfiguration*c=[[[self class]alloc]init];c.qualityOfService=_qualityOfService;c.allowsCellularAccess=_allowsCellularAccess;c.timeoutIntervalForRequest=_timeoutIntervalForRequest;c.timeoutIntervalForResource=_timeoutIntervalForResource;return c;}
@end
@implementation CKOperationGroup
@synthesize name=_name,defaultConfiguration=_defaultConfiguration;
- (instancetype)init{self=[super init];if(self)_operationGroupID=[[NSUUID UUID].UUIDString copy];return self;}
- (NSString*)operationGroupID{return _operationGroupID;}
- (void)dealloc{[_name release];[_operationGroupID release];[_defaultConfiguration release];[super dealloc];}
@end
@interface CKOperation ()
- (void)_completeWithError:(NSError*)error;
@end
@implementation CKOperation
@synthesize configuration=_configuration,group=_group,qualityOfService=_qualityOfService;
- (instancetype)init{self=[super init];if(self){_configuration=[CKOperationConfiguration new];_operationID=[[NSUUID UUID].UUIDString copy];}return self;}
- (NSString*)operationID{return _operationID;}
- (void)dealloc{[_configuration release];[_group release];[_operationID release];[super dealloc];}
- (void)_completeWithError:(NSError*)error{(void)error;}
- (void)_deliver:(NSError*)error{@synchronized(self){if(_delivered)return;_delivered=YES;}[self _completeWithError:error];}
- (void)start{if(self.isCancelled)[self _deliver:unavailable(YES)];[super start];}
- (void)main{[self _deliver:unavailable(self.isCancelled)];}
@end
#define BLOCK_ACCESSORS(Type,Name,Ivar) -(Type)Name{return Ivar;}
@implementation CKFetchRecordsOperation
@synthesize recordIDs=_recordIDs,desiredKeys=_desiredKeys;
- (instancetype)initWithRecordIDs:(NSArray*)a{requiredInit(self,a,NSArray.class);for(id r in a)requiredInit(self,r,CKRecordID.class);self=[super init];if(self)_recordIDs=[a copy];return self;}
- (void)dealloc{[_recordIDs release];[_desiredKeys release];if(_fetchRecordsCompletionBlock)Block_release(_fetchRecordsCompletionBlock);if(_perRecordCompletionBlock)Block_release(_perRecordCompletionBlock);if(_perRecordProgressBlock)Block_release(_perRecordProgressBlock);[super dealloc];}
- (void(^)(NSDictionary*,NSError*))fetchRecordsCompletionBlock{return _fetchRecordsCompletionBlock;}
- (void)setFetchRecordsCompletionBlock:(void(^)(NSDictionary*,NSError*))b{if(b==_fetchRecordsCompletionBlock)return;void*p=b?Block_copy(b):NULL;if(_fetchRecordsCompletionBlock)Block_release(_fetchRecordsCompletionBlock);_fetchRecordsCompletionBlock=p;}
- (void(^)(CKRecord*,CKRecordID*,NSError*))perRecordCompletionBlock{return _perRecordCompletionBlock;}
- (void)setPerRecordCompletionBlock:(void(^)(CKRecord*,CKRecordID*,NSError*))b{if(b==_perRecordCompletionBlock)return;void*p=b?Block_copy(b):NULL;if(_perRecordCompletionBlock)Block_release(_perRecordCompletionBlock);_perRecordCompletionBlock=p;}
- (void(^)(CKRecordID*,double))perRecordProgressBlock{return _perRecordProgressBlock;}
- (void)setPerRecordProgressBlock:(void(^)(CKRecordID*,double))b{if(b==_perRecordProgressBlock)return;void*p=b?Block_copy(b):NULL;if(_perRecordProgressBlock)Block_release(_perRecordProgressBlock);_perRecordProgressBlock=p;}
- (void)_completeWithError:(NSError*)e{if(_perRecordCompletionBlock)for(CKRecordID*r in _recordIDs)_perRecordCompletionBlock(nil,r,e);if(_fetchRecordsCompletionBlock)_fetchRecordsCompletionBlock(nil,e);}
@end
@implementation CKQueryOperation
@synthesize query=_query,zoneID=_zoneID,desiredKeys=_desiredKeys,resultsLimit=_resultsLimit;
- (instancetype)initWithQuery:(CKQuery*)q{required(q,CKQuery.class);self=[super init];if(self)_query=[q copy];return self;}
- (void)dealloc{[_query release];[_zoneID release];[_desiredKeys release];if(_recordFetchedBlock)Block_release(_recordFetchedBlock);if(_queryCompletionBlock)Block_release(_queryCompletionBlock);[super dealloc];}
- (void(^)(CKRecord*))recordFetchedBlock{return _recordFetchedBlock;}
- (void)setRecordFetchedBlock:(void(^)(CKRecord*))b{if(b==_recordFetchedBlock)return;void*p=b?Block_copy(b):NULL;if(_recordFetchedBlock)Block_release(_recordFetchedBlock);_recordFetchedBlock=p;}
- (void(^)(id,NSError*))queryCompletionBlock{return _queryCompletionBlock;}
- (void)setQueryCompletionBlock:(void(^)(id,NSError*))b{if(b==_queryCompletionBlock)return;void*p=b?Block_copy(b):NULL;if(_queryCompletionBlock)Block_release(_queryCompletionBlock);_queryCompletionBlock=p;}
- (void)_completeWithError:(NSError*)e{if(_queryCompletionBlock)_queryCompletionBlock(nil,e);}
@end
@interface CKDatabase ()
- (instancetype)initWithScope:(CKDatabaseScope)scope;
@end
@interface MineCKConfiguredDatabase : CKDatabase {
    CKDatabase *_database;
    CKOperationConfiguration *_configuration;
    CKOperationGroup *_group;
}
- (instancetype)initWithDatabase:(CKDatabase *)database configuration:(CKOperationConfiguration *)configuration
                           group:(CKOperationGroup *)group;
@end

static void configureOperation(CKOperation *operation, CKOperationConfiguration *configuration, CKOperationGroup *group) {
    if (configuration) operation.configuration = configuration;
    if (group) operation.group = group;
}

@implementation CKDatabase
- (instancetype)initWithScope:(CKDatabaseScope)s{self=[super init];if(self){_databaseScope=s;_queue=[NSOperationQueue new];}return self;}
- (CKDatabaseScope)databaseScope{return _databaseScope;}
- (void)addOperation:(CKOperation*)op{required(op,CKOperation.class);[_queue addOperation:op];}
- (CKDatabase *)mineDatabaseWithConfiguration:(CKOperationConfiguration *)configuration group:(CKOperationGroup *)group {
    if (!configuration && !group) return self;
    return [[[MineCKConfiguredDatabase alloc] initWithDatabase:self configuration:configuration group:group] autorelease];
}
- (void)dealloc{[_queue release];[super dealloc];}
@end

@implementation MineCKConfiguredDatabase
- (instancetype)initWithDatabase:(CKDatabase *)database configuration:(CKOperationConfiguration *)configuration
                           group:(CKOperationGroup *)group {
    if ((self = [super init])) {
        _database = [database retain];
        _configuration = [configuration copy];
        _group = [group retain];
    }
    return self;
}
- (CKDatabaseScope)databaseScope { return _database.databaseScope; }
- (void)addOperation:(CKOperation *)operation {
    required(operation, CKOperation.class);
    configureOperation(operation, _configuration, _group);
    [_database addOperation:operation];
}
- (CKDatabase *)mineDatabaseWithConfiguration:(CKOperationConfiguration *)configuration group:(CKOperationGroup *)group {
    return [_database mineDatabaseWithConfiguration:configuration ?: _configuration group:group ?: _group];
}
- (void)dealloc {
    [_database release];
    [_configuration release];
    [_group release];
    [super dealloc];
}
@end

@interface MineCKConfiguredContainer : CKContainer {
    CKContainer *_container;
    CKOperationConfiguration *_configuration;
    CKOperationGroup *_group;
}
- (instancetype)initWithContainer:(CKContainer *)container configuration:(CKOperationConfiguration *)configuration
                            group:(CKOperationGroup *)group;
@end

@implementation CKContainer
+ (instancetype)containerWithIdentifier:(NSString*)i{required(i,NSString.class);CKContainer*c=[[[self alloc]init]autorelease];c->_containerIdentifier=[i copy];return c;}
- (instancetype)init{self=[super init];if(self)_queue=[NSOperationQueue new];return self;}
- (NSString*)containerIdentifier{return _containerIdentifier;}
- (CKDatabase*)databaseWithDatabaseScope:(CKDatabaseScope)s{if(s<1||s>3)@throw[NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid CKDatabaseScope" userInfo:nil];@synchronized(self){if(!_databases[s-1])_databases[s-1]=[[CKDatabase alloc]initWithScope:s];return _databases[s-1];}}
- (CKDatabase*)publicCloudDatabase{return[self databaseWithDatabaseScope:CKDatabaseScopePublic];}
- (CKDatabase*)privateCloudDatabase{return[self databaseWithDatabaseScope:CKDatabaseScopePrivate];}
- (CKDatabase*)sharedCloudDatabase{return[self databaseWithDatabaseScope:CKDatabaseScopeShared];}
- (void)accountStatusWithCompletionHandler:(void(^)(CKAccountStatus,NSError*))b{if(b)[_queue addOperationWithBlock:^{b(CKAccountStatusCouldNotDetermine,unavailable(NO));}];}
- (void)fetchUserRecordIDWithCompletionHandler:(void(^)(CKRecordID*,NSError*))b{if(b)[_queue addOperationWithBlock:^{b(nil,unavailable(NO));}];}
- (void)addOperation:(CKOperation*)op{required(op,CKOperation.class);[_queue addOperation:op];}
- (CKContainer *)mineContainerWithConfiguration:(CKOperationConfiguration *)configuration group:(CKOperationGroup *)group {
    if (!configuration && !group) return self;
    return [[[MineCKConfiguredContainer alloc] initWithContainer:self configuration:configuration group:group] autorelease];
}
- (void)dealloc{[_containerIdentifier release];[_queue release];for(unsigned i=0;i<3;i++)[_databases[i]release];[super dealloc];}
@end

@implementation MineCKConfiguredContainer
- (instancetype)initWithContainer:(CKContainer *)container configuration:(CKOperationConfiguration *)configuration
                            group:(CKOperationGroup *)group {
    if ((self = [super init])) {
        _container = [container retain];
        _configuration = [configuration copy];
        _group = [group retain];
    }
    return self;
}
- (NSString *)containerIdentifier { return _container.containerIdentifier; }
- (CKDatabase *)databaseWithDatabaseScope:(CKDatabaseScope)scope {
    return [[_container databaseWithDatabaseScope:scope] mineDatabaseWithConfiguration:_configuration group:_group];
}
- (void)accountStatusWithCompletionHandler:(void (^)(CKAccountStatus, NSError *))callback {
    [_container accountStatusWithCompletionHandler:callback];
}
- (void)fetchUserRecordIDWithCompletionHandler:(void (^)(CKRecordID *, NSError *))callback {
    [_container fetchUserRecordIDWithCompletionHandler:callback];
}
- (void)addOperation:(CKOperation *)operation {
    required(operation, CKOperation.class);
    configureOperation(operation, _configuration, _group);
    [_container addOperation:operation];
}
- (CKContainer *)mineContainerWithConfiguration:(CKOperationConfiguration *)configuration group:(CKOperationGroup *)group {
    return [_container mineContainerWithConfiguration:configuration ?: _configuration group:group ?: _group];
}
- (void)dealloc {
    [_container release];
    [_configuration release];
    [_group release];
    [super dealloc];
}
@end
