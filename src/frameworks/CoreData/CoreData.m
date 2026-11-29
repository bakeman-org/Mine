/* SPDX-License-Identifier: MIT -- original Mine Core Data in-memory subset. */
#import <CoreData/CoreData.h>\n#import <objc/runtime.h>
#import "CoreDataAccessors.h"
#include <objc/runtime.h>
#include <pthread.h>
#include <limits.h>
#include <string.h>
#include <errno.h>
#include <stdio.h>
#include <unistd.h>
#include <dispatch/dispatch.h>
NSString *const NSInMemoryStoreType=@"InMemory";
NSString *const NSSQLiteStoreType=@"SQLite";
NSString *const NSXMLStoreType=@"XML";
NSString *const NSSQLitePragmasOption=@"NSSQLitePragmasOption";
NSString *const NSSQLiteManualVacuumOption=@"NSSQLiteManualVacuumOption";
NSString *const NSReadOnlyPersistentStoreOption=@"NSReadOnlyPersistentStoreOption";
NSString *const NSMigratePersistentStoresAutomaticallyOption=@"NSMigratePersistentStoresAutomaticallyOption";
NSString *const NSInferMappingModelAutomaticallyOption=@"NSInferMappingModelAutomaticallyOption";
NSString *const NSPersistentStoreConnectionPoolMaxSizeKey=@"NSPersistentStoreConnectionPoolMaxSizeKey";
NSString *const NSStoreUUIDKey=@"NSStoreUUID";
NSString *const NSStoreTypeKey=@"NSStoreType";
NSString *const NSInsertedObjectsKey=@"inserted";
NSString *const NSUpdatedObjectsKey=@"updated";
NSString *const NSDeletedObjectsKey=@"deleted";
NSString *const NSRefreshedObjectsKey=@"refreshed";
NSString *const NSInvalidatedObjectsKey=@"invalidated";
NSString *const NSManagedObjectContextObjectsDidChangeNotification=@"NSObjectsChangedInManagedObjectContextNotification";
NSString *const NSManagedObjectContextWillSaveNotification=@"NSManagedObjectContextWillSaveNotification";
NSString *const NSManagedObjectContextDidSaveNotification=@"NSManagedObjectContextDidSaveNotification";
NSString *const NSValidationObjectErrorKey=@"NSValidationErrorObject";
NSString *const NSValidationKeyErrorKey=@"NSValidationErrorKey";
NSString *const NSValidationValueErrorKey=@"NSValidationErrorValue";
NSString *const NSAffectedObjectsErrorKey=@"NSAffectedObjectsErrorKey";
NSString *const NSAffectedStoresErrorKey=@"NSAffectedStoresErrorKey";
NSString *const NSValidationPredicateErrorKey=@"NSValidationErrorPredicate";
NSString *const NSPersistentStoreSaveConflictsErrorKey=@"conflictList";

@class MineCDRegistration;
#import "CoreDataStorePrivate.h"
@interface NSManagedObject (MineObservationState)
- (void)mineNotifyWillChange;
@end

// Context setup remains open until the first queue operation starts using it.
@interface NSManagedObjectContext () {
    BOOL _mineInitialConfigurationClosed,_mineDeleteInaccessibleFaults,_mineRefreshChanges;
}
- (void)mineSealInitialConfiguration;
- (void)mineBeginConfiguration;
@end

/* Real runtime weak slots, not a dictionary which secretly owns every object.
 * The entry's optional pin implements retainsRegisteredObjects. Change sets
 * independently keep inserted/updated/deleted objects alive. */
extern id objc_loadWeakRetained(id *location);
@interface MineCDRegistration : NSObject {
@public NSString *key;__weak NSManagedObject *object;__weak NSManagedObjectContext *context;
    NSManagedObject *pinned;
}
- (void)setPinned:(BOOL)flag;
@end
@implementation MineCDRegistration
- (void)setPinned:(BOOL)flag {
    if(flag && !pinned)pinned=(id)objc_loadWeakRetained((id *)(void *)&object);
    else if(!flag){NSManagedObject *old=pinned;pinned=nil;[old release];}
}
- (void)dealloc {[key release];[pinned release];[super dealloc];}
@end

static void fail(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}
static void mutableModel(NSManagedObjectModel *model) {
    if(model && model->_used)fail(@"A model in use cannot be changed");
}
static void validName(NSString *name) {
    if(![name isKindOfClass:NSString.class] || !name.length)fail(@"A model description requires a nonempty name");
}
static BOOL errorResult(NSError **error,NSInteger code,NSString *message,NSDictionary *extra) {
    if(error) {
        NSMutableDictionary *info=[NSMutableDictionary dictionaryWithDictionary:extra?:@{}];
        [info setObject:message forKey:NSLocalizedDescriptionKey];
        *error=[NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
    }
    return NO;
}
static NSString *newToken(void) {return [[NSUUID UUID] UUIDString];}
NSString *MineCDIdentityKey(NSManagedObjectID *objectID) {
    return [NSString stringWithFormat:@"%@/%@",objectID->_storeIdentifier?:@"temporary",objectID->_token];
}
BOOL MineCDObjectIDBelongsToStore(NSManagedObjectID *objectID,NSPersistentStore *store) {
    if(!objectID||objectID.isTemporaryID||!store)return NO;
    NSPersistentStore *owner=objectID.persistentStore;
    if(owner==store)return YES;
    /* A retained old store or another coordinator may still own this ID.
     * Preserve namespace-based reuse when reopening the same persistent store.
     * Distinct live stores in this coordinator remain distinct even if their
     * writable public identifiers were made equal. */
    if(owner&&store->_coordinator&&owner->_coordinator==store->_coordinator)return NO;
    return [objectID->_storeIdentifier isEqual:store->_mineObjectIDNamespace?:store.identifier];
}
/* Returned objects/arrays are owned. Internal weak observations must not
 * accidentally retain managed objects until an unrelated outer pool drains. */
NSManagedObject *MineCDCopyRegisteredObject(NSManagedObjectContext *context,NSString *key) {
    [context->_lock lock];
    @try {
        MineCDRegistration *entry=[context->_registered objectForKey:key];
        NSManagedObject *object=entry?(id)objc_loadWeakRetained((id *)(void *)&entry->object):nil;
        if(entry && !object){entry->context=nil;[context->_registered removeObjectForKey:key];}
        return object;
    } @finally {[context->_lock unlock];}
}
static NSArray *copyRegisteredObjects(NSManagedObjectContext *context) {
    NSMutableArray *objects=[NSMutableArray new],*dead=[NSMutableArray new];
    [context->_lock lock];
    @try {
        for(NSString *key in context->_registered) {
            MineCDRegistration *entry=[context->_registered objectForKey:key];
            NSManagedObject *object=(id)objc_loadWeakRetained((id *)(void *)&entry->object);
            if(object){[objects addObject:object];[object release];}else [dead addObject:key];
        }
        for(NSString *key in dead)[context->_registered removeObjectForKey:key];
    } @finally {[context->_lock unlock];[dead release];}
    return objects;
}
static void registerObject(NSManagedObjectContext *context,NSManagedObject *object,NSString *key) {
    [context->_lock lock];
    @try {
        MineCDRegistration *entry=[MineCDRegistration new];
        entry->key=[key copy];entry->context=context;entry->object=object;
        [entry setPinned:context->_retainsRegisteredObjects];object->_registration=entry;
        [context->_registered setObject:entry forKey:key];[entry release];
    } @finally {[context->_lock unlock];}
}
static void removeRegistration(NSManagedObjectContext *context,NSString *key) {
    [context->_lock lock];
    @try {
        MineCDRegistration *entry=[[context->_registered objectForKey:key] retain];
        if(entry){entry->context=nil;[context->_registered removeObjectForKey:key];[entry setPinned:NO];[entry release];}
    } @finally {[context->_lock unlock];}
}
static void clearRegistrations(NSManagedObjectContext *context) {
    NSArray *objects=copyRegisteredObjects(context);
    for(NSManagedObject *object in objects) {
        object->_context=nil;object->_registration=nil;
        [object->_mineAssignedStore release];object->_mineAssignedStore=nil;
        object->_inserted=NO;object->_updated=NO;object->_deleted=NO;object->_mineFault=YES;object->_mineInaccessibleFault=NO;[object->_values removeAllObjects];[object->_relationships removeAllObjects];[object->_committed release];object->_committed=[NSDictionary new];[object->_committedRelationships release];object->_committedRelationships=[NSDictionary new];
    }
    [context->_lock lock];
    @try {
        /* Clear pins even if a temporary metadata snapshot still owns an entry. */
        NSArray *entries=[[context->_registered allValues] copy];
        for(MineCDRegistration *entry in entries){entry->context=nil;[entry setPinned:NO];}
        [context->_registered removeAllObjects];[entries release];
    } @finally {[context->_lock unlock];[objects release];}
}
NSManagedObjectID *MineCDMakeID(NSEntityDescription *entity,NSPersistentStore *store,NSString *token) {
    return [[[NSManagedObjectID alloc] mineInitWithEntity:entity store:store token:token] autorelease];
}
static NSDictionary *namedProperties(NSEntityDescription *entity) {
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(NSPropertyDescription *property in entity->_properties)[result setObject:property forKey:property.name];
    return result;
}

@implementation NSManagedObjectID
- (id)mineInitWithEntity:(NSEntityDescription *)entity store:(NSPersistentStore *)store token:(NSString *)token {
    if((self=[super init])){
        _entity=[entity retain];_store=store;_temporary=store==nil;_token=[token copy];
        if(store){
            NSPersistentStoreCoordinator *coordinator=[store->_coordinator retain];[coordinator lock];
            @try{
                /* Native stores fix their object-ID namespace before publishing
                 * the first permanent ID, even if no URI has been requested. */
                if(!store->_mineObjectIDNamespace)store->_mineObjectIDNamespace=[store->_identifier copy];
                _storeIdentifier=[store->_mineObjectIDNamespace retain];
            }@finally{[coordinator unlock];[coordinator release];}
        }
    }return self;
}
- (NSEntityDescription *)entity {return _entity;}
- (NSPersistentStore *)persistentStore {return _store;}
- (BOOL)isTemporaryID {return _temporary;}
- (id)copyWithZone:(NSZone *)zone {(void)zone;return [self retain];}
- (NSUInteger)hash {return MineCDIdentityKey(self).hash;}
- (BOOL)isEqual:(id)other {return other==self || ([other isKindOfClass:NSManagedObjectID.class] && [MineCDIdentityKey(self) isEqualToString:MineCDIdentityKey(other)]);}
- (NSURL *)URIRepresentation {
    return [NSURL URLWithString:[NSString stringWithFormat:@"x-coredata://%@/%@/%@%@",_storeIdentifier?:@"",_entity.name,_temporary?@"t":@"p",_token]];
}
- (void)dealloc {[_entity release];[_storeIdentifier release];[_token release];[super dealloc];}
@end
@implementation NSPersistentStore
- (instancetype)init {fail(@"Create a store through its persistent store coordinator");return nil;}
- (id)mineInitWithCoordinator:(NSPersistentStoreCoordinator *)coordinator URL:(NSURL *)url options:(NSDictionary *)options {
    if((self=[super init])){_coordinator=coordinator;_identifier=[newToken() copy];_url=[url retain];_options=[options copy];_records=[NSMutableDictionary new];_storeType=[NSInMemoryStoreType copy];_mineReadOnly=[[options objectForKey:NSReadOnlyPersistentStoreOption]boolValue];_mineMetadata=[@{NSStoreTypeKey:_storeType,NSStoreUUIDKey:_identifier}copy];_mineCommittedMetadata=[_mineMetadata retain];}return self;
}
- (NSString *)type {return _storeType;}
- (NSString *)identifier {
    NSPersistentStoreCoordinator *coordinator=[_coordinator retain];[coordinator lock];
    @try{return [[_identifier retain]autorelease];}
    @finally{[coordinator unlock];[coordinator release];}
}
- (void)setIdentifier:(NSString *)identifier {
    if(!identifier)return;
    if(![identifier isKindOfClass:NSString.class])fail(@"Persistent store identifier must be a string");
    NSPersistentStoreCoordinator *coordinator=[_coordinator retain];[coordinator lock];
    @try{
        NSMutableDictionary *next=[NSMutableDictionary dictionaryWithDictionary:_mineMetadata];
        [next setObject:identifier forKey:NSStoreUUIDKey];
        NSDictionary *snapshot=[next copy];
        /* Native CoreData retains this input, including NSMutableString.
         * Existing IDs keep the immutable namespace captured above. Metadata
         * becomes durable only when a writable context save commits it. */
        [identifier retain];[_identifier release];_identifier=identifier;
        [_mineMetadata release];_mineMetadata=snapshot;
        _mineMetadataDirty=![_mineMetadata isEqual:_mineCommittedMetadata];
    }@finally{[coordinator unlock];[coordinator release];}
}
- (NSURL *)URL {return _url;}
- (NSDictionary *)options {return _options;}
- (BOOL)isReadOnly {
    NSPersistentStoreCoordinator *coordinator=[_coordinator retain];[coordinator lock];
    @try{return _mineReadOnly||[_backend isReadOnly];}
    @finally{[coordinator unlock];[coordinator release];}
}
- (void)setReadOnly:(BOOL)value {
    value=!!value;
    NSPersistentStoreCoordinator *coordinator=[_coordinator retain];[coordinator lock];
    @try{
        NSError *error=nil;
        if(_backend&&![_backend setReadOnly:value error:&error])
            @throw [NSException exceptionWithName:NSInvalidArgumentException
                reason:error.localizedDescription?:@"Unable to change persistent store access mode"
                userInfo:error?@{NSUnderlyingErrorKey:error}:nil];
        _mineReadOnly=value;
    }@finally{[coordinator unlock];[coordinator release];}
}
- (NSDictionary *)metadata {
    NSPersistentStoreCoordinator *coordinator=[_coordinator retain];[coordinator lock];
    @try{return [[_mineMetadata retain]autorelease];}
    @finally{[coordinator unlock];[coordinator release];}
}
- (void)setMetadata:(NSDictionary *)metadata {
    if(metadata&&![metadata isKindOfClass:NSDictionary.class])fail(@"Persistent store metadata must be a dictionary");
    for(id key in metadata)if(![key isKindOfClass:NSString.class])fail(@"Persistent store metadata keys must be strings");
    NSPersistentStoreCoordinator *coordinator=[_coordinator retain];[coordinator lock];
    @try{
        NSMutableDictionary *next=[NSMutableDictionary dictionaryWithDictionary:metadata?:@{}];
        id uuid=[next objectForKey:NSStoreUUIDKey]?:[_mineCommittedMetadata objectForKey:NSStoreUUIDKey]?:_identifier;
        if(![uuid isKindOfClass:NSString.class])fail(@"Persistent store metadata UUID must be a string");
        [next setObject:uuid forKey:NSStoreUUIDKey];[next setObject:_storeType forKey:NSStoreTypeKey];
        NSDictionary *snapshot=[next copy];[_mineMetadata release];_mineMetadata=snapshot;
        _mineMetadataDirty=![_mineMetadata isEqual:_mineCommittedMetadata];
    }@finally{[coordinator unlock];[coordinator release];}
}
- (NSPersistentStoreCoordinator *)persistentStoreCoordinator {return _coordinator;}
- (void)dealloc {[_backend close];[_backend release];[_storeType release];[_identifier release];[_url release];[_options release];[_records release];[_mineMetadata release];[_mineCommittedMetadata release];[_mineObjectIDNamespace release];[super dealloc];}
@end
static BOOL reloadStore(NSPersistentStore *store,NSError **error){if(!store->_backend)return YES;NSDictionary *records=[store->_backend readRecords:error];if(!records)return NO;[store->_records setDictionary:records];return YES;}
/* Caller holds the coordinator lock. nil means all registered stores; an
 * explicit empty array remains empty. Validate the entire range before IO. */
static NSArray *selectedStores(NSPersistentStoreCoordinator *coordinator,NSArray *scope,NSError **error){
    for(id store in scope)if(![store isKindOfClass:NSPersistentStore.class]||![coordinator->_stores containsObject:store]||((NSPersistentStore *)store)->_coordinator!=coordinator){
        errorResult(error,NSPersistentStoreInvalidTypeError,@"A selected persistent store does not belong to this coordinator",nil);return nil;
    }
    return scope?:coordinator->_stores;
}
static void removeStoreSidecars(NSString *path) {
    unlink(path.fileSystemRepresentation);
    for (NSString *suffix in @[@"-journal", @"-wal", @"-shm"]) unlink([path stringByAppendingString:suffix].fileSystemRepresentation);
}
static BOOL movePath(NSString *from, NSString *to) {
    if (rename(from.fileSystemRepresentation, to.fileSystemRepresentation) == 0) return YES;
    return errno == ENOENT;
}
static BOOL replaceSQLiteStore(NSString *staging, NSString *target, NSError **error) {
    NSString *backup = [target stringByAppendingString:@".mine-replaced"];
    removeStoreSidecars(backup);
    NSArray *suffixes = @[@"", @"-journal", @"-wal", @"-shm"];
    for (NSString *suffix in suffixes) {
        if (!movePath([target stringByAppendingString:suffix], [backup stringByAppendingString:suffix])) {
            for (NSString *done in suffixes) movePath([backup stringByAppendingString:done], [target stringByAppendingString:done]);
            return errorResult(error, NSMigrationManagerDestinationStoreError, @"Unable to move the existing store aside", nil);
        }
    }
    if (!movePath(staging, target)) {
        for (NSString *suffix in suffixes) movePath([backup stringByAppendingString:suffix], [target stringByAppendingString:suffix]);
        return errorResult(error, NSMigrationManagerDestinationStoreError, @"Unable to publish the migrated store", nil);
    }
    removeStoreSidecars(backup);
    return YES;
}
static BOOL migrateSQLiteStore(NSPersistentStoreCoordinator *coordinator, NSURL *url, NSDictionary *options, NSError **error) {
    if (![[options objectForKey:NSMigratePersistentStoresAutomaticallyOption] boolValue]) return NO;
    NSError *metadataError = nil;
    NSDictionary *info = [MineCDSQLiteBackend metadataAtURL:url error:&metadataError];
    if (!info) {
        if (error && !*error) *error = metadataError;
        return NO;
    }
    NSDictionary *stored = [info objectForKey:@"model"];
    if ([stored isEqual:MineCDModelDescriptor(coordinator->_model)]) return NO;
    NSManagedObjectModel *source = MineCDModelFromDescriptor(stored);
    if (!source) return errorResult(error, NSMigrationError, @"Store model descriptor cannot be reconstructed for migration", nil);
    NSMappingModel *mapping = nil;
    if ([[options objectForKey:NSInferMappingModelAutomaticallyOption] boolValue]) {
        mapping = [NSMappingModel inferredMappingModelForSourceModel:source destinationModel:coordinator->_model error:error];
        if (!mapping) return NO;
    } else {
        mapping = [NSMappingModel mappingModelFromBundles:nil forSourceModel:source destinationModel:coordinator->_model];
        if (!mapping) return errorResult(error, NSMigrationMissingMappingModelError, @"No mapping model matches this store and model", nil);
    }
    NSString *staging = [url.path stringByAppendingString:@".mine-migrated"];
    removeStoreSidecars(staging);
    NSMigrationManager *manager = [[NSMigrationManager alloc] initWithSourceModel:source destinationModel:coordinator->_model];
    if (!manager) return errorResult(error, NSMigrationError, @"Unable to create a migration manager", nil);
    BOOL migrated = [manager migrateStoreFromURL:url type:NSSQLiteStoreType options:@{NSReadOnlyPersistentStoreOption:@YES}
        withMappingModel:mapping toDestinationURL:[NSURL fileURLWithPath:staging] destinationType:NSSQLiteStoreType
        destinationOptions:@{NSSQLitePragmasOption:@{}} error:error];
    [manager release];
    if (!migrated) { removeStoreSidecars(staging); return NO; }
    if (!replaceSQLiteStore(staging, url.path, error)) { removeStoreSidecars(staging); return NO; }
    return YES;
}
@implementation NSPersistentStoreCoordinator
+ (NSDictionary *)metadataForPersistentStoreOfType:(NSString *)type URL:(NSURL *)url
                                           options:(NSDictionary *)options error:(NSError **)error {
    if(error)*error=nil;
    if(!url)fail(@"Invalid store URL: nil");
    if(type && ![type isKindOfClass:NSString.class]) {
        errorResult(error,NSPersistentStoreInvalidTypeError,@"Persistent store type must be a string.",nil);return nil;
    }
    if([type isEqual:NSInMemoryStoreType] || [type isEqual:NSXMLStoreType] || [type isEqual:@"Binary"]) {
        errorResult(error,NSPersistentStoreInvalidTypeError,
            [type isEqual:NSInMemoryStoreType] ? @"An in-memory store has no on-disk metadata; use the attached store's metadata." :
                @"The requested persistent store type has no supported disk metadata reader.",nil);
        return nil;
    }
    // Unknown (unregistered) type strings take the same supported disk-store
    // detection path as nil. Native CoreData does not reject them outright.
    if(options && ![options isKindOfClass:NSDictionary.class]) {
        errorResult(error,NSPersistentStoreInvalidTypeError,@"Persistent store options must be a dictionary.",nil);return nil;
    }
    if(options[NSSQLitePragmasOption] && ![options[NSSQLitePragmasOption]isKindOfClass:NSDictionary.class]) {
        errorResult(error,NSPersistentStoreInvalidTypeError,@"SQLite pragmas must be a dictionary.",nil);return nil;
    }
    if(![url isKindOfClass:NSURL.class] || !url.isFileURL || !url.path.length) {
        errorResult(error,[url isKindOfClass:NSURL.class] && !url.isFileURL ? NSPersistentStoreInvalidTypeError : 258,
            @"Persistent store metadata requires a valid file URL.",url ? @{NSURLErrorKey:url} : nil);return nil;
    }
    NSError *cause=nil;
    // Preserve the real filesystem error (including missing files). This never
    // calls the creating/migrating persistent-store initializer.
    if(![NSFileManager.defaultManager attributesOfItemAtPath:url.path error:&cause]) {
        if(error)*error=cause;return nil;
    }
    // This existing backend opens SQLITE_OPEN_READONLY, queries metadata, and
    // closes the connection. Read options cannot turn this lookup into store
    // creation, migration, or mutating PRAGMA execution.
    NSDictionary *info=[MineCDSQLiteBackend metadataAtURL:url error:&cause];
    if(!info){if(error)*error=cause;return nil;}
    NSString *uuid=info[@"uuid"];
    if(![uuid isKindOfClass:NSString.class]) {
        errorResult(error,259,@"The persistent store does not contain a valid identifier.",@{NSURLErrorKey:url});return nil;
    }
    // The UUID is read from the existing file, never generated for this lookup.
    return info[@"metadata"];
}
+ (NSDictionary *)metadataForPersistentStoreOfType:(NSString *)type URL:(NSURL *)url error:(NSError **)error {
    return [self metadataForPersistentStoreOfType:type URL:url options:nil error:error];
}
- (NSDictionary *)metadataForPersistentStore:(NSPersistentStore *)store {
    [_lock lock];
    @try {
        if(![_stores containsObject:store])fail(@"The persistent store does not belong to this coordinator");
        return store.metadata;
    } @finally {[_lock unlock];}
}
- (void)setMetadata:(NSDictionary *)metadata forPersistentStore:(NSPersistentStore *)store {
    [_lock lock];
    @try{
        if(![_stores containsObject:store]||store->_coordinator!=self)fail(@"The persistent store does not belong to this coordinator");
        store.metadata=metadata;
    }@finally{[_lock unlock];}
}
- (instancetype)init {fail(@"A coordinator requires initWithManagedObjectModel:");return nil;}
- (instancetype)initWithManagedObjectModel:(NSManagedObjectModel *)model {
    if(![model isKindOfClass:NSManagedObjectModel.class])fail(@"A coordinator requires a managed object model");
    if((self=[super init])) {
        _model=[model retain];_model->_used=YES;_stores=[NSMutableArray new];_lock=[NSRecursiveLock new];
        _mineCoordinatorQueue=dispatch_queue_create("org.mine.CoreData.coordinator",DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(_mineCoordinatorQueue,self,self,NULL);
    }
    return self;
}
- (void)mineInvokeCoordinatorBlock:(void (^)(void))block {
    @autoreleasepool {
        [_lock lock];
        @try {block();}
        @finally {[_lock unlock];}
    }
}
- (void)performBlock:(void (^)(void))block {
    if(!block)fail(@"performBlock requires a block");
    // Always enqueue, including calls from a coordinator block. Dispatch's
    // copied outer block retains the receiver and caller's block until done.
    dispatch_async(_mineCoordinatorQueue,^{[self mineInvokeCoordinatorBlock:block];});
}
- (void)performBlockAndWait:(void (^)(void))block {
    if(!block)fail(@"performBlockAndWait requires a block");
    if(dispatch_get_specific(self)==self){[self mineInvokeCoordinatorBlock:block];return;}
    __block id exception=nil;
    dispatch_sync(_mineCoordinatorQueue,^{
        @try {[self mineInvokeCoordinatorBlock:block];}
        @catch(id error){exception=[error retain];}
    });
    if(exception)@throw [exception autorelease];
}
- (NSManagedObjectModel *)managedObjectModel {return _model;}
- (NSArray *)persistentStores {[_lock lock];NSArray *result=[[_stores copy] autorelease];[_lock unlock];return result;}
- (NSPersistentStore *)addPersistentStoreWithType:(NSString *)type configuration:(NSString *)configuration URL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
    if([type isEqualToString:NSXMLStoreType]){
        errorResult(error,NSPersistentStoreInvalidTypeError,@"XML persistent stores are not implemented",nil);return nil;
    }
    BOOL sqlite=[type isEqualToString:NSSQLiteStoreType];
    if((!sqlite&&![type isEqualToString:NSInMemoryStoreType])||configuration){
        errorResult(error,NSPersistentStoreInvalidTypeError,@"Unsupported store type/configuration/options",nil);return nil;
    }
    NSSet *known=[NSSet setWithObjects:NSSQLitePragmasOption,NSSQLiteManualVacuumOption,NSReadOnlyPersistentStoreOption,NSMigratePersistentStoresAutomaticallyOption,NSInferMappingModelAutomaticallyOption,NSPersistentStoreConnectionPoolMaxSizeKey,nil];
    for(NSString *key in options)if(![known containsObject:key]||(!sqlite&&![key isEqual:NSReadOnlyPersistentStoreOption])){errorResult(error,NSPersistentStoreInvalidTypeError,@"Unsupported persistent store option",nil);return nil;}
    id poolMax=[options objectForKey:NSPersistentStoreConnectionPoolMaxSizeKey];
    if(poolMax&&(![poolMax isKindOfClass:NSNumber.class]||[(NSNumber *)poolMax integerValue]<1)){
        errorResult(error,NSPersistentStoreInvalidTypeError,@"NSPersistentStoreConnectionPoolMaxSizeKey requires a positive integer",nil);return nil;
    }
    /* SQLite uses one connection. The pool-size option is accepted for ABI and rejected when invalid. */
    if([options objectForKey:NSSQLitePragmasOption]&&![[options objectForKey:NSSQLitePragmasOption]isKindOfClass:NSDictionary.class]){errorResult(error,NSPersistentStoreInvalidTypeError,@"SQLite pragmas must be a dictionary",nil);return nil;}
    for(NSEntityDescription *e in _model.entities){
        for(NSRelationshipDescription *r in e.relationshipsByName.allValues){if(r.isOrdered&&!r.isToMany){errorResult(error,NSPersistentStoreInvalidTypeError,@"Ordered relationships must be to-many",nil);return nil;}if(!r.destinationEntity||r.destinationEntity.managedObjectModel!=_model){errorResult(error,NSPersistentStoreInvalidTypeError,@"Invalid relationship model is unsupported",nil);return nil;}}
        for(NSAttributeDescription *a in e.attributesByName.allValues)if(!a.isTransient&&a.attributeType!=NSInteger16AttributeType&&a.attributeType!=NSInteger32AttributeType&&a.attributeType!=NSInteger64AttributeType&&a.attributeType!=NSFloatAttributeType&&a.attributeType!=NSDoubleAttributeType&&a.attributeType!=NSBooleanAttributeType&&a.attributeType!=NSStringAttributeType&&a.attributeType!=NSDateAttributeType&&a.attributeType!=NSBinaryDataAttributeType&&a.attributeType!=NSUUIDAttributeType&&a.attributeType!=NSURIAttributeType&&a.attributeType!=NSTransformableAttributeType){errorResult(error,NSPersistentStoreInvalidTypeError,@"Unsupported persistent attribute type",nil);return nil;}
    }
    [_lock lock];
    @try{
        NSPersistentStore *store=[[NSPersistentStore alloc]mineInitWithCoordinator:self URL:url options:options];
        if(sqlite){
            @try{store->_backend=[[MineCDSQLiteBackend alloc]initWithURL:url model:MineCDModelDescriptor(_model)options:options error:error];}
            @catch(NSException *e){errorResult(error,NSPersistentStoreInvalidTypeError,e.reason,nil);}
            if(!store->_backend && migrateSQLiteStore(self,url,options,error)){
                @try{store->_backend=[[MineCDSQLiteBackend alloc]initWithURL:url model:MineCDModelDescriptor(_model)options:options error:error];}
                @catch(NSException *e){errorResult(error,NSMigrationError,e.reason,nil);}
            }
            if(!store->_backend){[store release];return nil;}
            if(error)*error=nil;
            [store->_identifier release];store->_identifier=[store->_backend.storeUUID copy];[store->_storeType release];store->_storeType=[NSSQLiteStoreType copy];
            [store->_mineMetadata release];store->_mineMetadata=[store->_backend.storeMetadata copy];
            [store->_mineCommittedMetadata release];store->_mineCommittedMetadata=[store->_mineMetadata retain];
            if(!reloadStore(store,error)){[store release];return nil;}
        }
        for(NSPersistentStore *existing in _stores)if([existing.identifier isEqual:store.identifier]){
            errorResult(error,NSPersistentStoreInvalidTypeError,@"A store with this persistent identifier is already attached",nil);[store release];return nil;
        }
        [_stores addObject:store];return [store autorelease];
    }@finally{[_lock unlock];}
}
- (NSManagedObjectID *)managedObjectIDForURIRepresentation:(NSURL *)url {
    if(![url.scheme isEqualToString:@"x-coredata"])return nil;NSArray *parts=url.pathComponents;if(parts.count!=3)return nil;
    NSString *entityName=[parts objectAtIndex:1],*last=[parts objectAtIndex:2];if(![last hasPrefix:@"p"]||last.length<2)return nil;
    NSEntityDescription *entity=[_model.entitiesByName objectForKey:entityName];if(!entity)return nil;
    [_lock lock];@try{for(NSPersistentStore *store in _stores)if([store.identifier isEqualToString:url.host]){if(!reloadStore(store,NULL))return nil;NSString *token=[last substringFromIndex:1];NSDictionary *record=[store->_records objectForKey:token];return record&&[[record objectForKey:@"entity"]isEqualToString:entityName]?MineCDMakeID(entity,store,token):nil;}}@finally{[_lock unlock];}return nil;
}
- (BOOL)removePersistentStore:(NSPersistentStore *)store error:(NSError **)error {
    [_lock lock];
    if(![_stores containsObject:store]){[_lock unlock];return errorResult(error,NSPersistentStoreInvalidTypeError,@"Store does not belong to this coordinator",nil);}
    [store->_backend close];store->_coordinator=nil;[_stores removeObject:store];[_lock unlock];return YES;
}
- (void)lock {[_lock lock];}
- (void)unlock {[_lock unlock];}
- (BOOL)tryLock {return [_lock tryLock];}
- (void)dealloc {
    if(_mineCoordinatorQueue)dispatch_queue_set_specific(_mineCoordinatorQueue,self,NULL,NULL);
    for(NSPersistentStore *store in _stores){[store->_backend close];store->_coordinator=nil;}
    [_stores release];[_model release];[_lock release];if(_mineCoordinatorQueue)dispatch_release(_mineCoordinatorQueue);[super dealloc];
}
@end

static NSDictionary *attributeErrorInfo(NSManagedObject *owner, NSString *key, id value) {
    NSMutableDictionary *info=[NSMutableDictionary dictionaryWithObject:key forKey:NSValidationKeyErrorKey];
    if(owner)[info setObject:owner forKey:NSValidationObjectErrorKey];
    if(value)[info setObject:value forKey:NSValidationValueErrorKey];
    return info;
}
BOOL MineCDValidateAttributes(NSEntityDescription *entity, NSDictionary *values, NSManagedObject *owner, NSError **error) {
    for(NSAttributeDescription *attribute in entity.attributesByName.allValues) {
        if(attribute.isTransient)continue;
        id value=[values objectForKey:attribute.name];NSInteger code=NSManagedObjectValidationError;BOOL valid=YES;
        if(!value){valid=attribute.isOptional;code=NSValidationMissingMandatoryPropertyError;}
        else switch(attribute.attributeType) {
        case NSStringAttributeType:valid=[value isKindOfClass:NSString.class];break;
        case NSDateAttributeType:valid=[value isKindOfClass:NSDate.class];break;
        case NSBinaryDataAttributeType:valid=[value isKindOfClass:NSData.class];break;
        case NSUUIDAttributeType:valid=[value isKindOfClass:NSUUID.class];break;
        case NSURIAttributeType:valid=[value isKindOfClass:NSURL.class];break;
        case NSTransformableAttributeType:valid=YES;break;
        case NSBooleanAttributeType:case NSDoubleAttributeType:case NSFloatAttributeType:
            valid=[value isKindOfClass:NSNumber.class];break;
        case NSInteger16AttributeType:case NSInteger32AttributeType:case NSInteger64AttributeType:
            valid=[value isKindOfClass:NSNumber.class];
            if(valid) {
                long long integer=[value longLongValue];double number=[value doubleValue];
                valid=__builtin_isfinite(number) && (double)integer==number;
                long long minimum=attribute.attributeType==NSInteger16AttributeType?SHRT_MIN:attribute.attributeType==NSInteger32AttributeType?INT_MIN:LLONG_MIN;
                long long maximum=attribute.attributeType==NSInteger16AttributeType?SHRT_MAX:attribute.attributeType==NSInteger32AttributeType?INT_MAX:LLONG_MAX;
                if(integer<minimum){valid=NO;code=NSValidationNumberTooSmallError;}
                if(integer>maximum){valid=NO;code=NSValidationNumberTooLargeError;}
            }
            break;
        default:valid=NO;break;
        }
        if(!valid)return errorResult(error,code,@"Managed attribute validation failed",attributeErrorInfo(owner,attribute.name,value?:NSNull.null));
    }
    for (NSAttributeDescription *attribute in entity.attributesByName.allValues) {
        id value = values[attribute.name];
        if (attribute.isTransient || !value) continue;
        for (NSPredicate *predicate in attribute.validationPredicates) {
            if ([predicate evaluateWithObject:value]) continue;
            NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:attributeErrorInfo(owner,attribute.name,value)];
            info[NSValidationPredicateErrorKey] = predicate;
            return errorResult(error,NSManagedObjectValidationError,@"Attribute validation predicate failed",info);
        }
    }
    return YES;
}
@implementation NSManagedObject
- (instancetype)init {fail(@"A managed object requires an entity description");return nil;}
- (instancetype)initWithEntity:(NSEntityDescription *)entity insertIntoManagedObjectContext:(NSManagedObjectContext *)context {
    if(![entity isKindOfClass:NSEntityDescription.class])fail(@"Invalid managed object entity");
    if((self=[super init])) {
        _entity=[entity retain];_objectID=[MineCDMakeID(entity,nil,newToken()) retain];_values=[NSMutableDictionary new];_committed=[@{} copy];_relationships=[NSMutableDictionary new];_committedRelationships=[@{} copy];
        MineCDInstallAccessors(self,entity);
        for(NSAttributeDescription *attribute in entity.attributesByName.allValues)
            if(attribute.defaultValue)[_values setObject:[[attribute.defaultValue copy] autorelease] forKey:attribute.name];
        if(context)[context insertObject:self];
    }
    return self;
}
- (NSEntityDescription *)entity {return _entity;}
- (NSManagedObjectContext *)managedObjectContext {return _context;}
- (NSManagedObjectID *)objectID {return _objectID;}
- (BOOL)isInserted {return _inserted;}
- (BOOL)isUpdated {return _updated;}
- (BOOL)isDeleted {return _deleted;}
- (BOOL)hasChanges {return _inserted || _updated || _deleted;}
- (BOOL)isFault {return _mineFault;}
/* Public lifecycle hooks have empty base implementations. */
- (void)willTurnIntoFault {}
- (void)didTurnIntoFault {}
- (void)willAccessValueForKey:(NSString *)key {
    [_context mineCheckThread];
    if (!_mineFault) return;
    if (!_context)
        @throw [NSException exceptionWithName:@"NSObjectInaccessibleException" reason:@"The managed object has been invalidated." userInfo:nil];
    BOOL missing=NO;NSError *error=nil;
    if ([_context mineRealizeFault:self missing:&missing error:&error]) return;
    if (missing && _context.shouldDeleteInaccessibleFaults) {
        [_context mineDeleteInaccessibleFault:self];return;
    }
    @throw [NSException exceptionWithName:@"NSObjectInaccessibleException"
        reason:missing ? @"Core Data could not fulfill a fault because its persistent record no longer exists." :
            (error.localizedDescription ?: @"The managed object could not be loaded.")
        userInfo:error ? @{NSUnderlyingErrorKey:error} : nil];
}
- (void)didAccessValueForKey:(NSString *)key {
    // The corresponding will-access entry performs realization. Keep the same
    // context affinity through the end of custom accessor calls.
    [_context mineCheckThread];
}
- (id)primitiveValueForKey:(NSString *)key {
    [_context mineCheckThread];
    if(_entity.attributesByName[key])return _values[key];
    NSRelationshipDescription *relationship=_entity.relationshipsByName[key];
    if(relationship)return MineCDPrimitiveRelationshipValue(self,relationship);
    @throw [NSException exceptionWithName:NSUndefinedKeyException reason:@"Primitive access requires a modeled property" userInfo:nil];
}
- (void)setPrimitiveValue:(id)value forKey:(NSString *)key {
    [_context mineCheckThread];
    if(_entity.attributesByName[key]){
        /* Primitive storage keeps the value supplied by a custom accessor.
         * Default Core Data ownership is retain; an accessor that needs a copy
         * supplies its own copy before calling this primitive operation. */
        id held=[value retain];
        @try{if(held)_values[key]=held;else [_values removeObjectForKey:key];}
        @finally{[held release];}
        return;
    }
    NSRelationshipDescription *relationship=_entity.relationshipsByName[key];
    if(relationship){MineCDSetPrimitiveRelationship(self,relationship,value);return;}
    @throw [NSException exceptionWithName:NSUndefinedKeyException reason:@"Primitive access requires a modeled property" userInfo:nil];
}
- (void)willChangeValueForKey:(NSString *)key {
    if(_entity.propertiesByName[key]){
        [self willAccessValueForKey:key];
        [_context mineCaptureUndo:self key:key lifecycle:NO uninsert:NO];
    }
    [self mineNotifyWillChange];
    [super willChangeValueForKey:key];
}
- (void)didChangeValueForKey:(NSString *)key {
    if(_entity.propertiesByName[key]&&_context&&!_deleted)[_context mineChanged:self];
    [super didChangeValueForKey:key];
}
- (id)valueForKey:(NSString *)key {
    if([_entity.attributesByName objectForKey:key]){[self willAccessValueForKey:key];return [_values objectForKey:key];}
    NSRelationshipDescription *relationship=[_entity.relationshipsByName objectForKey:key];if(relationship)return MineCDRelationshipValue(self,relationship);
    return [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
    NSRelationshipDescription *relationship=[_entity.relationshipsByName objectForKey:key];if(relationship){MineCDSetRelationship(self,relationship,value);return;}
    NSAttributeDescription *attribute=[_entity.attributesByName objectForKey:key];
    if(!attribute){[super setValue:value forKey:key];return;}
    [self willAccessValueForKey:key];
    if(_deleted)fail(@"Cannot change a deleted managed object");
    /* These immutable public value types do not use numeric/string coercion.
     * Native Core Data rejects the wrong class before changing the object. */
    if(value&&((attribute.attributeType==NSUUIDAttributeType&&![value isKindOfClass:NSUUID.class])||
               (attribute.attributeType==NSURIAttributeType&&![value isKindOfClass:NSURL.class])))
        fail([NSString stringWithFormat:@"Unacceptable value type for attribute %@",key]);
    id previous=[_values objectForKey:key];
    /* Equal contents do not imply interchangeable objects: a retained mutable
     * value must replace an equal immutable value supplied earlier. */
    if(previous==value)return;
    id held=MineCDAttributeUsesCopy(self,key)?[value copy]:[value retain];NSManagedObjectContext *context=_context;if(context)++context->_mutationDepth;
    @try {
        [self willChangeValueForKey:key];
        if(held)[_values setObject:held forKey:key];else [_values removeObjectForKey:key];
        [self didChangeValueForKey:key];
    } @finally {if(context)--context->_mutationDepth;[held release];}
}
- (NSDictionary *)changedValues {
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(NSAttributeDescription *attribute in _entity.attributesByName.allValues) {
        id value=[_values objectForKey:attribute.name],old=[_committed objectForKey:attribute.name];
        if(value!=old && ![value isEqual:old])[result setObject:value?:NSNull.null forKey:attribute.name];
    }
    for(NSRelationshipDescription *r in _entity.relationshipsByName.allValues){id now=[_relationships objectForKey:r.name],old=[_committedRelationships objectForKey:r.name];BOOL changed=r.isOrdered?![(now?:@[]) isEqual:(old?:@[])]:![(now?:[NSSet set]) isEqualToSet:(old?:[NSSet set])];if(changed)[result setObject:MineCDRelationshipValue(self,r)?:NSNull.null forKey:r.name];}
    return result;
}
- (NSDictionary *)committedValuesForKeys:(NSArray *)keys {
    [self willAccessValueForKey:nil];
    if(!keys)return _committed;
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    for(NSString *key in keys)[result setObject:[_committed objectForKey:key]?:NSNull.null forKey:key];
    return result;
}
- (BOOL)mineValidate:(NSError **)error {
    [self willAccessValueForKey:nil];
    return _mineInaccessibleFault || (MineCDValidateAttributes(_entity,_values,self,error) && [self mineValidateRelationships:error]);
}
- (BOOL)validateForInsert:(NSError **)error {return [self mineValidate:error];}
- (BOOL)validateForUpdate:(NSError **)error {return [self mineValidate:error];}
- (void)dealloc {
    MineCDRegistration *registration=(id)objc_loadWeakRetained((id *)(void *)&_registration);
    _context=nil;
    if(registration) {
        NSManagedObjectContext *context=(id)objc_loadWeakRetained((id *)(void *)&registration->context);
        if(context){[context mineUnregister:registration];[context release];}
        [registration release];
    }
    [_entity release];[_objectID release];[_values release];[_committed release];[_relationships release];[_committedRelationships release];[_mineAssignedStore release];[super dealloc];
}
@end
@implementation NSMergeConflict
- (instancetype)initWithSource:(NSManagedObject *)source newVersion:(NSUInteger)newVersion oldVersion:(NSUInteger)oldVersion cachedSnapshot:(NSDictionary *)cached persistedSnapshot:(NSDictionary *)persisted {
    if((self=[super init])){_source=[source retain];_oldVersion=oldVersion;_newVersion=newVersion;_cached=[cached copy];_persisted=[persisted copy];_objectSnapshot=[source->_values copy];}return self;
}
- (NSManagedObject *)sourceObject {return _source;}
- (NSUInteger)oldVersionNumber {return _oldVersion;}
- (NSUInteger)newVersionNumber {return _newVersion;}
- (NSDictionary *)objectSnapshot {return _objectSnapshot;}
- (NSDictionary *)cachedSnapshot {return _cached;}
- (NSDictionary *)persistedSnapshot {return _persisted;}
- (void)dealloc {[_source release];[_objectSnapshot release];[_cached release];[_persisted release];[super dealloc];}
@end

static NSManagedObject *loadObject(NSManagedObjectContext *context,NSPersistentStore *store,NSString *token,NSDictionary *record,NSError **error) {
    NSEntityDescription *entity=context->_coordinator->_model.entitiesByName[record[@"entity"]];
    Class cls=NSClassFromString(entity.managedObjectClassName);
    if(!entity || !cls || ![cls isSubclassOfClass:NSManagedObject.class])fail(@"Invalid stored entity or managed object class");
    NSManagedObjectID *objectID=MineCDMakeID(entity,store,token);NSString *key=MineCDIdentityKey(objectID);
    NSManagedObject *object=[MineCDCopyRegisteredObject(context,key) autorelease];
    if(object && !object->_mineFault)return object;
    if(object && object.entity!=entity){errorResult(error,133000,@"Persistent object entity changed",nil);return nil;}
    NSDictionary *decoded=MineCDDecodedValues(entity,record[@"values"],error);if(!decoded)return nil;
    NSDictionary *relationships=MineCDRelationshipSnapshot(entity,record[@"relationships"]?:@{},store);
    BOOL registered=object!=nil;
    if(!object) object=[[[cls alloc]initWithEntity:entity insertIntoManagedObjectContext:nil]autorelease];
    object->_context=context;
    if(!registered){[object->_objectID release];object->_objectID=[objectID retain];}
    [object->_values removeAllObjects];
    for(NSAttributeDescription *attribute in entity.attributesByName.allValues)
        if(attribute.defaultValue)object->_values[attribute.name]=[[attribute.defaultValue copy]autorelease];
    [object->_values addEntriesFromDictionary:decoded];
    [object->_committed release];object->_committed=[object->_values copy];
    [object->_relationships setDictionary:relationships];
    [object->_committedRelationships release];object->_committedRelationships=[relationships copy];
    ++object->_relationshipMutation;object->_version=[record[@"version"]unsignedIntegerValue];
    object->_mineFault=NO;object->_mineInaccessibleFault=NO;
    if(!registered)registerObject(context,object,key);
    if([object respondsToSelector:@selector(awakeFromFetch)])[object performSelector:@selector(awakeFromFetch)];
    return object;
}


/* A fetch already has a store snapshot. Prefetch resolves IDs from that same
 * cache instead of issuing another full SQLite read for every relationship. */
static BOOL prefetchObject(NSManagedObjectContext *context,NSManagedObject *object,
                           NSMutableSet *loadedStores,NSError **error) {
    if(!object->_mineFault)return YES;
    NSPersistentStore *store=nil;
    for(NSPersistentStore *candidate in context->_coordinator->_stores)
        if(MineCDObjectIDBelongsToStore(object.objectID,candidate)){store=candidate;break;}
    if(!store)return errorResult(error,133000,@"Prefetch object belongs to a detached persistent store",nil);
    if(![loadedStores containsObject:store]){
        if(!reloadStore(store,error))return NO;
        [loadedStores addObject:store];
    }
    NSDictionary *record=store->_records[object.objectID->_token];
    if(!record)return errorResult(error,133000,@"Prefetch relationship refers to a missing object",nil);
    return loadObject(context,store,object.objectID->_token,record,error)!=nil;
}

static NSDictionary *changeInfo(NSSet *inserted,NSSet *updated,NSSet *deleted) {
    return @{NSInsertedObjectsKey:inserted,NSUpdatedObjectsKey:updated,NSDeletedObjectsKey:deleted};
}
static BOOL belongs(NSManagedObjectContext *context,NSManagedObject *object) {
    return object && object->_context==context;
}
/* A temporary ID remains temporary after assignment. Keep the routing decision
 * on the object until the store commits and a permanent ID is published. */
static NSPersistentStore *assignedStore(NSManagedObjectContext *context,NSManagedObject *object) {
    NSPersistentStore *store=object->_mineAssignedStore?:object.objectID.persistentStore;
    if(!store&&!object.objectID.isTemporaryID)
        for(NSPersistentStore *candidate in context->_coordinator->_stores)
            if(MineCDObjectIDBelongsToStore(object.objectID,candidate))return candidate;
    if(store||!object.objectID.isTemporaryID)return store;
    NSPersistentStore *writable=nil;
    for(NSPersistentStore *candidate in context->_coordinator->_stores)if(!candidate.isReadOnly){
        if(writable)return nil;
        writable=candidate;
    }
    return writable;
}
/* Restoring one side of a relationship must discard the corresponding local
 * edge on the inverse. Other dirty properties on that object are left alone. */
static NSSet *edgeSet(id stored) {
    if ([stored isKindOfClass:NSSet.class]) return stored;
    if ([stored isKindOfClass:NSArray.class]) return [NSSet setWithArray:stored];
    return [NSSet set];
}
static BOOL setRestoredEdge(NSMutableDictionary *relationships, NSRelationshipDescription *inverse,
                            NSManagedObjectID *sourceID, BOOL present, NSError **error) {
    id current = [relationships objectForKey:inverse.name];
    if ([edgeSet(current) containsObject:sourceID] == present) return YES;
    if (present && !inverse.isToMany && edgeSet(current).count)
        return errorResult(error, NSPersistentStoreSaveConflictsError,
                           @"Restored inverse overlaps another to-one relationship", nil);
    if (inverse.isOrdered) {
        NSMutableArray *next = [NSMutableArray arrayWithArray:[current isKindOfClass:NSArray.class] ? current : @[]];
        if (present) { if (![next containsObject:sourceID]) [next addObject:sourceID]; }
        else [next removeObject:sourceID];
        if (next.count) [relationships setObject:[NSArray arrayWithArray:next] forKey:inverse.name];
        else [relationships removeObjectForKey:inverse.name];
        return YES;
    }
    NSMutableSet *next = [NSMutableSet setWithSet:[current isKindOfClass:NSSet.class] ? current : [NSSet set]];
    if (present) [next addObject:sourceID];
    else [next removeObject:sourceID];
    if (next.count) [relationships setObject:[NSSet setWithSet:next] forKey:inverse.name];
    else [relationships removeObjectForKey:inverse.name];
    return YES;
}

static BOOL prepareInverseRepairs(NSManagedObjectContext *context, NSDictionary *restored,
                                  NSMutableDictionary *repairs, BOOL adding, NSError **error) {
    for (NSManagedObjectID *sourceID in restored) {
        NSDictionary *row = [restored objectForKey:sourceID];
        NSManagedObject *source = [row objectForKey:@"object"];
        NSDictionary *desired = [row objectForKey:@"relationships"];
        for (NSRelationshipDescription *relation in source.entity.relationshipsByName.allValues) {
            NSRelationshipDescription *inverse = relation.inverseRelationship;
            if (!inverse) continue;
            NSSet *newEdges = edgeSet([desired objectForKey:relation.name]);
            NSMutableSet *affected = [NSMutableSet setWithSet:newEdges];
            [affected unionSet:edgeSet([source->_relationships objectForKey:relation.name])];
            [affected unionSet:edgeSet([source->_committedRelationships objectForKey:relation.name])];
            for (NSManagedObjectID *targetID in affected) {
                BOOL present = [newEdges containsObject:targetID];
                if (present != adding || [restored objectForKey:targetID]) continue;
                NSDictionary *repair = [repairs objectForKey:targetID];
                if (!repair) {
                    NSManagedObject *target = MineCDCopyRegisteredObject(context, MineCDIdentityKey(targetID));
                    if (!target) continue;
                    repair = @{
                        @"object": target,
                        @"local": [NSMutableDictionary dictionaryWithDictionary:target->_relationships],
                        @"committed": [NSMutableDictionary dictionaryWithDictionary:target->_committedRelationships]
                    };
                    [repairs setObject:repair forKey:targetID];
                    [target release];
                }
                if (!setRestoredEdge([repair objectForKey:@"local"], inverse, sourceID, present, error) ||
                    !setRestoredEdge([repair objectForKey:@"committed"], inverse, sourceID, present, error))
                    return NO;
            }
        }
    }
    return YES;
}

static void applyRestoredObject(NSManagedObjectContext *context, NSDictionary *row) {
    NSManagedObject *object = [row objectForKey:@"object"];
    NSDictionary *values = [row objectForKey:@"values"];
    NSDictionary *relationships = [row objectForKey:@"relationships"];
    object->_updated = NO;
    object->_deleted = NO;
    object->_mineInaccessibleFault=NO;object->_mineFault=values==nil;
    [context->_updated removeObject:object];
    [context->_deleted removeObject:object];
    [context->_pendingUpdated removeObject:object];
    [context->_pendingDeleted removeObject:object];
    if (!values) {
        [context->_pendingRefreshed removeObject:object];
        [context->_pendingInvalidated addObject:object];
        object->_context = nil;
        removeRegistration(context, MineCDIdentityKey(object.objectID));
        [object->_values removeAllObjects];
        [object->_relationships removeAllObjects];
        [object->_committed release];
        object->_committed = [NSDictionary new];
        [object->_committedRelationships release];
        object->_committedRelationships = [NSDictionary new];
        ++object->_relationshipMutation;
        return;
    }
    [object->_values setDictionary:values];
    [object->_committed release];
    object->_committed = [values copy];
    [object->_relationships setDictionary:relationships];
    [object->_committedRelationships release];
    object->_committedRelationships = [relationships copy];
    ++object->_relationshipMutation;
    object->_version = [[row objectForKey:@"version"] unsignedIntegerValue];
    [context->_pendingRefreshed addObject:object];
}

static BOOL restoreObjects(NSManagedObjectContext *context, NSArray *objects, NSPersistentStore *store,
                           BOOL allowMissing, NSError **error) {
    NSMutableDictionary *restored = [NSMutableDictionary dictionary];
    for (NSManagedObject *object in objects) {
        if (!belongs(context, object) || object->_inserted || object.objectID.persistentStore != store)
            return errorResult(error, NSPersistentStoreSaveError, @"Object is not persistent in this context", nil);
        NSDictionary *record = [store->_records objectForKey:object.objectID->_token];
        if (!record) {
            if (!allowMissing)
                return errorResult(error, NSPersistentStoreSaveError, @"Persistent object no longer exists", nil);
            [restored setObject:@{@"object": object} forKey:object.objectID];
            continue;
        }
        if (![[record objectForKey:@"entity"] isEqualToString:object.entity.name])
            return errorResult(error, NSPersistentStoreSaveError, @"Persistent object entity changed", nil);
        NSDictionary *values = MineCDDecodedValues(object.entity, [record objectForKey:@"values"], error);
        if (!values) return NO;
        NSDictionary *relationships = MineCDRelationshipSnapshot(object.entity, [record objectForKey:@"relationships"], store);
        [restored setObject:@{@"object": object, @"values": values, @"relationships": relationships,
                              @"version": [record objectForKey:@"version"]} forKey:object.objectID];
    }

    NSMutableDictionary *repairs = [NSMutableDictionary dictionary];
    // Remove abandoned edges before filling a to-one inverse from a new source.
    if (!prepareInverseRepairs(context, restored, repairs, NO, error) ||
        !prepareInverseRepairs(context, restored, repairs, YES, error)) return NO;
    for (NSDictionary *row in restored.allValues)
        applyRestoredObject(context, row);
    for (NSDictionary *repair in repairs.allValues) {
        NSManagedObject *object = [repair objectForKey:@"object"];
        NSDictionary *relationships = [repair objectForKey:@"local"];
        NSDictionary *committed = [repair objectForKey:@"committed"];
        BOOL changed = ![object->_relationships isEqual:relationships];
        if (changed) {
            [object->_relationships setDictionary:relationships];
            ++object->_relationshipMutation;
        }
        [object->_committedRelationships release];
        object->_committedRelationships = [committed copy];
        if (!object->_inserted && !object->_deleted) {
            object->_updated = ![object->_values isEqual:object->_committed] ||
                               ![object->_relationships isEqual:object->_committedRelationships];
            if (object->_updated) [context->_updated addObject:object];
            else {
                [context->_updated removeObject:object];
                [context->_pendingUpdated removeObject:object];
                if (changed) [context->_pendingRefreshed addObject:object];
            }
        }
    }
    return YES;
}

static NSArray *optimisticConflicts(NSManagedObjectContext *context, NSPersistentStore *store, NSError **error) {
    NSMutableArray *conflicts = [NSMutableArray array];
    for (NSManagedObject *object in [context->_updated setByAddingObjectsFromArray:context->_deleted.allObjects]) {
        NSDictionary *record = [store->_records objectForKey:object.objectID->_token];
        NSUInteger version = [[record objectForKey:@"version"] unsignedIntegerValue];
        if (record && version == object->_version) continue;
        if (!record && object->_mineInaccessibleFault &&
            MineCDObjectIDBelongsToStore(object.objectID,store)) continue;
        NSDictionary *persisted = record ? MineCDDecodedValues(object.entity, [record objectForKey:@"values"], error) : nil;
        if (record && !persisted) return nil;
        NSMergeConflict *conflict = [[[NSMergeConflict alloc] initWithSource:object newVersion:version
            oldVersion:object->_version cachedSnapshot:object->_committed persistedSnapshot:persisted] autorelease];
        [conflicts addObject:conflict];
    }
    return conflicts;
}

static BOOL reportConflicts(NSArray *conflicts, NSError **error) {
    return errorResult(error, NSPersistentStoreSaveConflictsError, @"Optimistic locking conflict",
                       @{NSPersistentStoreSaveConflictsErrorKey: conflicts});
}

@interface NSMergePolicy () {
    NSMergePolicyType _mergeType;
}
@end

/* The constants are real immutable Objective-C objects available during +load. */
extern char mergePolicyClass __asm__("_OBJC_CLASS_$_NSMergePolicy");
static struct { void *isa; NSMergePolicyType mergeType; } errorPolicyStorage = {&mergePolicyClass, NSErrorMergePolicyType},
                                                       rollbackPolicyStorage = {&mergePolicyClass, NSRollbackMergePolicyType};
id const NSErrorMergePolicy = (id)&errorPolicyStorage;
id const NSRollbackMergePolicy = (id)&rollbackPolicyStorage;

@implementation NSMergePolicy
- (instancetype)init {
    return [self initWithMergeType:NSErrorMergePolicyType];
}
- (instancetype)initWithMergeType:(NSMergePolicyType)type {
    if (type != NSErrorMergePolicyType && type != NSRollbackMergePolicyType) {
        [self release];
        fail(@"Only error and rollback merge policies are supported");
        return nil;
    }
    if ((self = [super init])) _mergeType = type;
    return self;
}
- (NSMergePolicyType)mergeType { return _mergeType; }
+ (NSMergePolicy *)errorMergePolicy { return NSErrorMergePolicy; }
+ (NSMergePolicy *)rollbackMergePolicy { return NSRollbackMergePolicy; }
- (instancetype)retain {
    return self == NSErrorMergePolicy || self == NSRollbackMergePolicy ? self : [super retain];
}
- (oneway void)release {
    if (self != NSErrorMergePolicy && self != NSRollbackMergePolicy) [super release];
}
- (instancetype)autorelease {
    return self == NSErrorMergePolicy || self == NSRollbackMergePolicy ? self : [super autorelease];
}
- (NSUInteger)retainCount {
    return self == NSErrorMergePolicy || self == NSRollbackMergePolicy ? NSUIntegerMax : [super retainCount];
}
- (BOOL)resolveConflicts:(NSArray *)conflicts error:(NSError **)error {
    return [self resolveOptimisticLockingVersionConflicts:conflicts error:error];
}
- (BOOL)resolveOptimisticLockingVersionConflicts:(NSArray<NSMergeConflict *> *)conflicts error:(NSError **)error {
    if (error) *error = nil;
    if (![conflicts isKindOfClass:NSArray.class])
        return errorResult(error, NSPersistentStoreSaveConflictsError, @"Expected an array of optimistic conflicts", nil);
    if (!conflicts.count) return YES;
    for (id conflict in conflicts) {
        if (![conflict isKindOfClass:NSMergeConflict.class])
            return errorResult(error, NSPersistentStoreSaveConflictsError, @"Unsupported conflict type", nil);
    }
    if (_mergeType == NSErrorMergePolicyType) return reportConflicts(conflicts, error);
    NSManagedObjectContext *context = [conflicts.firstObject sourceObject].managedObjectContext;
    if (!context)
        return errorResult(error, NSPersistentStoreSaveConflictsError, @"Conflict object has no context", nil);
    return [context mineResolveRollbackConflicts:conflicts error:error];
}
@end

@interface NSBatchDeleteResult () {
@public
    id _result;
    NSBatchDeleteRequestResultType _resultType;
}
@end
@implementation NSManagedObjectContext

- (void)mineSealInitialConfiguration {
    // After the first operational entry this is one acquire load, not a lock
    // on every managed-object access.
    if (__atomic_load_n(&_mineInitialConfigurationClosed,__ATOMIC_ACQUIRE)) return;
    [_lock lock];
    __atomic_store_n(&_mineInitialConfigurationClosed,YES,__ATOMIC_RELEASE);
    [_lock unlock];
}
- (void)mineBeginConfiguration {
    [_lock lock];
    BOOL creatingPrivateContext=_concurrencyType==NSPrivateQueueConcurrencyType &&
        !__atomic_load_n(&_mineInitialConfigurationClosed,__ATOMIC_RELAXED) &&
        pthread_equal(_owner,pthread_self());
    if (![self mineOnQueue] && !creatingPrivateContext) {
        [_lock unlock];
        fail(@"Use the context on its designated thread or through performBlock:");
    }
    // The caller keeps the recursive lock through its complete configuration
    // mutation. Concurrent performBlock submission cannot publish partial state.
}
- (instancetype)init {return [self initWithConcurrencyType:NSConfinementConcurrencyType];}
- (instancetype)initWithConcurrencyType:(NSManagedObjectContextConcurrencyType)type {
    if(type>NSMainQueueConcurrencyType)fail(@"Invalid context concurrency type");
    if((self=[super init])) {
        _mineDeleteInaccessibleFaults=YES;_owner=pthread_self();_concurrencyType=type;_lock=[NSRecursiveLock new];_registered=[NSMutableDictionary new];
        if(type==NSPrivateQueueConcurrencyType){_queue=dispatch_queue_create("org.mine.CoreData.context",DISPATCH_QUEUE_SERIAL);dispatch_queue_set_specific(_queue,self,self,NULL);}
        else if(type==NSMainQueueConcurrencyType){_queue=dispatch_get_main_queue();dispatch_retain(_queue);}
        _inserted=[NSMutableSet new];_updated=[NSMutableSet new];_deleted=[NSMutableSet new];
        _pendingInserted=[NSMutableSet new];_pendingUpdated=[NSMutableSet new];_pendingDeleted=[NSMutableSet new];
        _pendingRefreshed = [NSMutableSet new];
        _pendingInvalidated = [NSMutableSet new];
        _mergePolicy = [NSErrorMergePolicy retain];
    }
    return self;
}
- (BOOL)mineOnQueue {
    if(_concurrencyType==NSPrivateQueueConcurrencyType)return dispatch_get_specific(self)==self;
    if(_concurrencyType==NSMainQueueConcurrencyType)return [NSThread isMainThread];
    return pthread_equal(_owner,pthread_self());
}
- (void)mineCheckThread {[self mineSealInitialConfiguration];if(![self mineOnQueue])fail(@"Use the context on its designated thread or through performBlock:");}
- (NSManagedObjectContextConcurrencyType)concurrencyType {return _concurrencyType;}
- (void)mineInvokeBlock:(void (^)(void))block {
    @autoreleasepool {
        ++_performDepth;BOOL success=NO;
        @try {block();success=YES;}
        @finally {--_performDepth;if(success&&!_performDepth)[self processPendingChanges];}
    }
}
- (void)performBlock:(void (^)(void))block {
    if(!block||!_queue)fail(@"performBlock requires a block and a queue-based context");
    [self mineSealInitialConfiguration];
    dispatch_async(_queue,^{[self mineInvokeBlock:block];});
}
- (void)performBlockAndWait:(void (^)(void))block {
    if(!block||!_queue)fail(@"performBlockAndWait requires a block and a queue-based context");
    [self mineSealInitialConfiguration];
    if([self mineOnQueue]){[self mineInvokeBlock:block];return;}
    __block id exception=nil;
    dispatch_sync(_queue,^{@try{[self mineInvokeBlock:block];}@catch(id e){exception=[e retain];}});
    if(exception)@throw [exception autorelease];
}
- (NSPersistentStoreCoordinator *)persistentStoreCoordinator {return _coordinator;}
- (void)setPersistentStoreCoordinator:(NSPersistentStoreCoordinator *)coordinator {
    [self mineBeginConfiguration];
    @try {
        
        if(coordinator==_coordinator)return;
        if(_parent)fail(@"A child context uses its parent's coordinator");
        if(_registered.count || (_coordinator && _coordinator!=coordinator))fail(@"Cannot replace an active context's coordinator");
        [coordinator retain];[_coordinator release];_coordinator=coordinator;
    } @finally { [_lock unlock]; }
}
- (NSManagedObjectContext *)parentContext {return _parent;}
- (void)setParentContext:(NSManagedObjectContext *)parent {
    [self mineBeginConfiguration];
    @try {
        
        if(parent==_parent)return;
        if(parent==self)fail(@"A context cannot be its own parent");
        if(_registered.count||_inserted.count||_updated.count||_deleted.count)fail(@"Cannot reparent a context that has objects");
        NSManagedObjectContext *scan=parent;
        while(scan){if(scan==self)fail(@"Context parent cycle");scan=scan->_parent;}
        [_parent release];_parent=[parent retain];
        if(parent){
            NSPersistentStoreCoordinator *coordinator=parent.persistentStoreCoordinator;
            [_coordinator release];_coordinator=[coordinator retain];
        }
        if(_automaticallyMergesChangesFromParent){
            _automaticallyMergesChangesFromParent=NO;
            [self setAutomaticallyMergesChangesFromParent:YES];
        }
    } @finally { [_lock unlock]; }
}
- (BOOL)automaticallyMergesChangesFromParent {return _automaticallyMergesChangesFromParent;}
- (void)setAutomaticallyMergesChangesFromParent:(BOOL)flag {
    [self mineBeginConfiguration];
    @try {
        
        if(flag==_automaticallyMergesChangesFromParent)return;
        _automaticallyMergesChangesFromParent=flag;
        NSNotificationCenter *center=[NSNotificationCenter defaultCenter];
        [center removeObserver:self name:NSManagedObjectContextDidSaveNotification object:nil];
        if(flag)[center addObserver:self selector:@selector(mergeChangesFromContextDidSaveNotification:) name:NSManagedObjectContextDidSaveNotification object:_parent];
    } @finally { [_lock unlock]; }
}
- (void)mergeChangesFromContextDidSaveNotification:(NSNotification *)note {
    if(_queue&&![self mineOnQueue]){
        [self performBlock:^{ [self mergeChangesFromContextDidSaveNotification:note]; }];
        return;
    }
    [self mineCheckThread];
    NSManagedObjectContext *source=note.object;
    if(![note.name isEqual:NSManagedObjectContextDidSaveNotification]||source==self)return;
    if(![source isKindOfClass:NSManagedObjectContext.class])return;
    if(_parent && source!=_parent)return;
    if(!_parent && source.persistentStoreCoordinator!=_coordinator)return;
    NSDictionary *info=note.userInfo;
    for(NSManagedObject *object in [info objectForKey:NSDeletedObjectsKey]){
        NSManagedObject *local=MineCDCopyRegisteredObject(self,MineCDIdentityKey(object.objectID));
        if(!local)continue;
        [_inserted removeObject:local];[_updated removeObject:local];[_deleted removeObject:local];
        local->_context=nil;removeRegistration(self,MineCDIdentityKey(local.objectID));[local release];
    }
    for(NSManagedObject *object in [info objectForKey:NSUpdatedObjectsKey]){
        NSManagedObject *local=MineCDCopyRegisteredObject(self,MineCDIdentityKey(object.objectID));
        if(!local)continue;
        @try{[self refreshObject:local mergeChanges:NO];}
        @finally{[local release];}
    }
    for(NSManagedObject *object in [info objectForKey:NSInsertedObjectsKey])
        [self existingObjectWithID:object.objectID error:NULL];
    [self processPendingChanges];
}
- (NSUndoManager *)undoManager {
    [self mineBeginConfiguration];
    @try {
    return _undoManager;
    } @finally { [_lock unlock]; }
}
- (void)setUndoManager:(NSUndoManager *)manager {[self mineSetUndoManager:manager];}
- (id)mergePolicy {
    [self mineBeginConfiguration];
    @try {
        
        return _mergePolicy;
    } @finally { [_lock unlock]; }
}
- (void)setMergePolicy:(id)policy {
    [self mineBeginConfiguration];
    @try {
        
        if (![policy isMemberOfClass:NSMergePolicy.class])
            fail(@"Expected an implemented NSMergePolicy");
        [policy retain];
        [_mergePolicy release];
        _mergePolicy = policy;
    } @finally { [_lock unlock]; }
}
- (BOOL)hasChanges {[self mineCheckThread];return _mineRefreshChanges || _inserted.count || _updated.count || _deleted.count;}
- (NSSet *)insertedObjects {[self mineCheckThread];return [NSSet setWithSet:_inserted];}
- (NSSet *)updatedObjects {[self mineCheckThread];return [NSSet setWithSet:_updated];}
- (NSSet *)deletedObjects {[self mineCheckThread];return [NSSet setWithSet:_deleted];}
- (NSSet *)registeredObjects {
    [self mineCheckThread];NSArray *objects=copyRegisteredObjects(self);
    NSSet *result=[NSSet setWithArray:objects];[objects release];return result;
}
- (BOOL)retainsRegisteredObjects {
    [self mineBeginConfiguration];
    @try {
    return _retainsRegisteredObjects;
    } @finally { [_lock unlock]; }
}
- (void)setRetainsRegisteredObjects:(BOOL)flag {
    [self mineBeginConfiguration];
    @try {
        if(flag==_retainsRegisteredObjects)return;
        [_lock lock];
        @try {
            _retainsRegisteredObjects=flag;
            NSArray *entries=[[_registered allValues] copy];
            for(MineCDRegistration *entry in entries)[entry setPinned:flag];
            [entries release];
        } @finally {[_lock unlock];}
    } @finally { [_lock unlock]; }
}
- (void)mineUnregister:(MineCDRegistration *)registration {
    [_lock lock];
    @try {
        if([_registered objectForKey:registration->key]==registration) {
            registration->context=nil;[_registered removeObjectForKey:registration->key];
        }
    } @finally {[_lock unlock];}
}
- (void)insertObject:(NSManagedObject *)object {
    [self mineCheckThread];
    if(![object isKindOfClass:NSManagedObject.class] || (object->_context && object->_context!=self))fail(@"Managed object already belongs to another context");
    if(object->_context==self)return;
    if(!_coordinator || object.entity.managedObjectModel!=_coordinator.managedObjectModel)fail(@"Object entity does not belong to this context's model");
    if(_undoManager&&!object.objectID.isTemporaryID)fail(@"Use undo to restore a previously deleted permanent object");
    ++_mutationDepth;
    @try {
        [self mineCaptureUndo:object key:nil lifecycle:YES uninsert:YES];
        object->_context=self;object->_inserted=YES;object->_updated=NO;object->_deleted=NO;object->_mineFault=NO;object->_mineInaccessibleFault=NO;
        registerObject(self,object,MineCDIdentityKey(object.objectID));[_inserted addObject:object];[_pendingInserted addObject:object];
    } @finally {--_mutationDepth;}
}
- (void)mineChanged:(NSManagedObject *)object {
    [self mineCheckThread];if(!belongs(self,object))fail(@"Object is not registered in this context");
    if(!object->_inserted) {
        object->_updated=object.changedValues.count!=0;
        if(object->_updated){[_updated addObject:object];[_pendingUpdated addObject:object];}
        else {[_updated removeObject:object];[_pendingUpdated removeObject:object];}
    }
}
- (void)assignObject:(id)value toPersistentStore:(NSPersistentStore *)store {
    [self mineCheckThread];
    if(![value isKindOfClass:NSManagedObject.class]||!belongs(self,value))
        fail(@"Only an object inserted in this context can be assigned to a store");
    NSManagedObject *object=value;
    /* Native CoreData treats a nil destination as no additional routing choice
     * for a newly inserted object. It preserves any prior explicit choice. */
    if(!store){
        if(!object->_inserted||object->_deleted)
            fail(@"A saved object cannot be moved by assigning another persistent store");
        return;
    }
    if(![store isKindOfClass:NSPersistentStore.class]||!_coordinator)
        fail(@"Assignment requires a persistent store attached to the context's coordinator");
    [_coordinator lock];
    @try {
        if(![_coordinator->_stores containsObject:store])fail(@"The persistent store does not belong to this context's coordinator");
        if(object->_deleted)fail(@"A deleted object cannot be assigned to a store");
        if(!object.objectID.isTemporaryID){
            if(!MineCDObjectIDBelongsToStore(object.objectID,store))fail(@"A saved object cannot be moved by assigning another persistent store");
            return;
        }
        if(!object->_inserted)fail(@"Only newly inserted objects can be assigned to a store");
        [store retain];[object->_mineAssignedStore release];object->_mineAssignedStore=store;
    } @finally {[_coordinator unlock];}
}
- (void)deleteObject:(NSManagedObject *)object {
    [self mineCheckThread];if(!belongs(self,object))fail(@"Cannot delete an object from another context");
    [object willAccessValueForKey:nil];
    if(object->_deleted)return;
    ++_mutationDepth;
    @try {
        MineCDUndoBatch *origin=[self mineCaptureUndo:object key:nil lifecycle:YES uninsert:NO];
        if(origin)[_undoDeleteOrigins setObject:origin forKey:object];
        if(object->_inserted) {
            MineCDDisconnectInserted(object);
            [object retain];removeRegistration(self,MineCDIdentityKey(object.objectID));[_inserted removeObject:object];[_pendingInserted removeObject:object];
            [_undoDeleteOrigins removeObjectForKey:object];object->_context=nil;object->_inserted=NO;[object->_mineAssignedStore release];object->_mineAssignedStore=nil;[object release];return;
        }
        object->_deleted=YES;object->_updated=NO;[_updated removeObject:object];[_pendingUpdated removeObject:object];
        [_pendingRefreshed removeObject:object];[_deleted addObject:object];[_pendingDeleted addObject:object];
    } @finally {--_mutationDepth;}
}
- (NSArray *)executeFetchRequest:(NSFetchRequest *)request error:(NSError **)error {
    [self mineCheckThread];
    if(error)*error=nil;
    if(![request isKindOfClass:NSFetchRequest.class])fail(@"executeFetchRequest: requires an NSFetchRequest");
    if(!_coordinator){errorResult(error,NSPersistentStoreSaveError,@"Context has no persistent store coordinator",nil);return nil;}
    NSEntityDescription *entity=request.entity?:[_coordinator.managedObjectModel.entitiesByName objectForKey:request.entityName];
    if(!entity || entity.managedObjectModel!=_coordinator.managedObjectModel)fail(@"Unknown fetch request entity");
    NSMutableArray *prefetchPaths=[NSMutableArray array];
    for(NSString *path in request.relationshipKeyPathsForPrefetching){
        NSArray *parts=[path componentsSeparatedByString:@"."];
        NSEntityDescription *destination=entity;
        for(NSString *part in parts){
            NSRelationshipDescription *relationship=destination.relationshipsByName[part];
            if(!relationship)fail(@"Prefetch key path is not a relationship in the fetched entity");
            destination=relationship.destinationEntity;
        }
        [prefetchPaths addObject:parts];
    }
    NSArray *scope=request.affectedStores;
    NSMutableSet *candidates=[NSMutableSet set],*loadedStores=[NSMutableSet set];
    [_coordinator lock];
    @try {
        NSArray *stores=selectedStores(_coordinator,scope,error);if(!stores)return nil;
        BOOL allStoresSelected=YES;
        if(scope)for(NSPersistentStore *store in _coordinator->_stores)if(![scope containsObject:store]){allStoresSelected=NO;break;}
        for(NSManagedObject *object in _inserted){
            if(object.entity!=entity)continue;
            NSPersistentStore *assigned=assignedStore(self,object);
            if(assigned&&![_coordinator->_stores containsObject:assigned]){errorResult(error,NSPersistentStoreInvalidTypeError,@"A pending object's assigned persistent store was detached",nil);return nil;}
            if(assigned){if([stores containsObject:assigned])[candidates addObject:object];continue;}
            if(!object.objectID.isTemporaryID||(scope&&!stores.count))continue;
            /* Configuration-based store assignment is not implemented. Every
             * currently attached store uses the full model. A temporary object
             * with multiple candidate stores cannot be silently assigned to the
             * first one just to satisfy a restricted fetch. */
            if(!allStoresSelected){errorResult(error,NSPersistentStoreInvalidTypeError,@"The store of an unassigned pending object is ambiguous for this fetch range",nil);return nil;}
            [candidates addObject:object];
        }
        for(NSPersistentStore *store in stores){
            if(!reloadStore(store,error))return nil;
            [loadedStores addObject:store];
            BOOL lazy=request.returnsObjectsAsFaults && request.resultType==NSManagedObjectResultType && !request.predicate && !request.sortDescriptors.count;
            for(NSString *token in store->_records){NSDictionary *record=[store->_records objectForKey:token];if([[record objectForKey:@"entity"]isEqualToString:entity.name]){NSManagedObject *object=lazy?[self objectWithID:MineCDMakeID(entity,store,token)]:loadObject(self,store,token,record,error);if(!object)return nil;[candidates addObject:object];}}
        }
    } @finally {[_coordinator unlock];}
    NSMutableArray *result=[NSMutableArray array];
    for(NSManagedObject *object in candidates)
        if(object.entity==entity && !object->_deleted && (!request.predicate || [request.predicate evaluateWithObject:object]))[result addObject:object];
    if(request.sortDescriptors.count)[result sortUsingDescriptors:request.sortDescriptors];
    NSUInteger offset=request.fetchOffset<result.count?request.fetchOffset:result.count;
    NSUInteger count=result.count-offset;if(request.fetchLimit && request.fetchLimit<count)count=request.fetchLimit;
    NSArray *objects=[result subarrayWithRange:NSMakeRange(offset,count)];
    NSUInteger type=request.resultType;
    if(type==NSManagedObjectResultType){
        /* Traverse only the selected result page, resolving each relationship
         * against the already fetched row cache with the coordinator locked. */
        if(prefetchPaths.count){
            [_coordinator lock];
            @try {
                for(NSArray *parts in prefetchPaths){
                    NSSet *level=[NSSet setWithArray:objects];
                    for(NSString *part in parts){
                        NSMutableSet *next=[NSMutableSet set];
                        for(NSManagedObject *source in level){
                            if(!prefetchObject(self,source,loadedStores,error))return nil;
                            for(NSManagedObjectID *oid in source->_relationships[part]){
                                NSManagedObject *target=[self objectWithID:oid];
                                if(!prefetchObject(self,target,loadedStores,error))return nil;
                                [next addObject:target];
                            }
                        }
                        level=next;
                    }
                }
            } @finally {[_coordinator unlock];}
        }
        return objects;
    }
    if(type==NSManagedObjectIDResultType){
        NSMutableArray *ids=[NSMutableArray arrayWithCapacity:objects.count];
        for(NSManagedObject *object in objects)[ids addObject:object.objectID];
        return ids;
    }
    if(type==NSDictionaryResultType){
        NSMutableArray *rows=[NSMutableArray arrayWithCapacity:objects.count];
        for(NSManagedObject *object in objects){
            NSMutableDictionary *row=[NSMutableDictionary dictionary];
            for(NSString *name in entity.attributesByName){
                id value=[object valueForKey:name];
                [row setObject:value?:NSNull.null forKey:name];
            }
            [rows addObject:row];
        }
        return rows;
    }
    if(type==NSCountResultType)return @[@(objects.count)];
    errorResult(error,NSPersistentStoreInvalidTypeError,@"Unsupported fetch request result type",nil);
    return nil;
}
- (NSUInteger)countForFetchRequest:(NSFetchRequest *)request error:(NSError **)error {
    NSUInteger saved=request.resultType;request.resultType=NSManagedObjectResultType;
    @try{NSArray *result=[self executeFetchRequest:request error:error];return result?result.count:NSNotFound;}
    @finally{request.resultType=saved;}
}
- (NSPersistentStoreResult *)executeRequest:(NSPersistentStoreRequest *)request error:(NSError **)error {
    [self mineCheckThread];
    if (![request isKindOfClass:NSPersistentStoreRequest.class])
        fail(@"executeRequest: requires an NSPersistentStoreRequest");
    if ([request isKindOfClass:NSBatchDeleteRequest.class])
        return [self mineExecuteBatchDelete:(NSBatchDeleteRequest *)request error:error];
    errorResult(error, NSPersistentStoreInvalidTypeError, @"Unsupported persistent store request", nil);
    return nil;
}
- (NSPersistentStoreResult *)mineExecuteBatchDelete:(NSBatchDeleteRequest *)request error:(NSError **)error {
    if(!_coordinator){errorResult(error,NSPersistentStoreSaveError,@"Context has no persistent store coordinator",nil);return nil;}
    if(_coordinator.persistentStores.count>1){errorResult(error,NSPersistentStoreSaveError,@"Writing to multiple persistent stores is not implemented",nil);return nil;}
    NSArray *scope=request.affectedStores,*stores=nil;
    [_coordinator lock];
    @try{
        NSArray *selected=selectedStores(_coordinator,scope,error);if(!selected)return nil;
        stores=[[selected copy]autorelease];
        if(request.fetchRequest.affectedStores&&!selectedStores(_coordinator,request.fetchRequest.affectedStores,error))return nil;
    }@finally{[_coordinator unlock];}
    NSMutableArray *objects = [NSMutableArray array];
    if (request.fetchRequest) {
        NSFetchRequest *fetch=[[request.fetchRequest copy]autorelease];
        if(scope){
            NSMutableArray *intersection=[NSMutableArray array];
            for(NSPersistentStore *store in stores)if(!fetch.affectedStores||[fetch.affectedStores containsObject:store])[intersection addObject:store];
            fetch.affectedStores=intersection;
        }
        NSArray *rows = [self executeFetchRequest:fetch error:error];
        if (!rows) return nil;
        [objects addObjectsFromArray:rows];
    } else {
        for (NSManagedObjectID *objectID in request.objectIDs) {
            if(scope){
                BOOL included=NO;
                for(NSPersistentStore *store in stores)if(MineCDObjectIDBelongsToStore(objectID,store)){included=YES;break;}
                if(!included)continue;
            }
            NSError *loadError = nil;
            NSManagedObject *object = [self existingObjectWithID:objectID error:&loadError];
            if (object) [objects addObject:object];
        }
    }
    NSMutableArray *ids = [NSMutableArray array];
    for (id object in objects) {
        if (![object isKindOfClass:NSManagedObject.class]) continue;
        NSManagedObjectID *objectID = ((NSManagedObject *)object).objectID;
        if (objectID) [ids addObject:objectID];
        [self deleteObject:object];
    }
    [self processPendingChanges];
    NSBatchDeleteResult *result = [[[NSBatchDeleteResult alloc] init] autorelease];
    result->_resultType = request.resultType;
    if (request.resultType == NSBatchDeleteResultTypeObjectIDs) result->_result = [ids copy];
    else if (request.resultType == NSBatchDeleteResultTypeCount) result->_result = [[NSNumber numberWithUnsignedInteger:ids.count] retain];
    else result->_result = [[NSNumber numberWithBool:YES] retain];
    return result;
}
- (BOOL)shouldDeleteInaccessibleFaults {
    [self mineBeginConfiguration];@try{return _mineDeleteInaccessibleFaults;}@finally{[_lock unlock];}
}
- (void)setShouldDeleteInaccessibleFaults:(BOOL)value {
    [self mineBeginConfiguration];@try{_mineDeleteInaccessibleFaults=value;}@finally{[_lock unlock];}
}
- (NSManagedObject *)objectWithID:(NSManagedObjectID *)objectID {
    [self mineCheckThread];
    if(![objectID isKindOfClass:NSManagedObjectID.class])fail(@"Expected a managed object ID");
    NSManagedObject *object=[MineCDCopyRegisteredObject(self,MineCDIdentityKey(objectID)) autorelease];
    if(object)return object;
    if(objectID.isTemporaryID)fail(@"An unknown temporary object ID cannot be used by another context");
    NSEntityDescription *entity=_coordinator ? _coordinator.managedObjectModel.entitiesByName[objectID.entity.name] : objectID.entity;
    Class cls=NSClassFromString(entity.managedObjectClassName);
    if(!entity||!cls||![cls isSubclassOfClass:NSManagedObject.class])fail(@"Invalid managed object entity or class");
    object=[[[cls alloc]initWithEntity:entity insertIntoManagedObjectContext:nil]autorelease];
    object->_context=self;[object->_objectID release];object->_objectID=[objectID retain];
    [object->_values removeAllObjects];[object->_relationships removeAllObjects];
    object->_mineFault=YES;
    registerObject(self,object,MineCDIdentityKey(objectID));
    return object;
}
- (BOOL)mineRealizeFault:(NSManagedObject *)object missing:(BOOL *)missing error:(NSError **)error {
    [self mineCheckThread];if(missing)*missing=NO;if(error)*error=nil;
    if(object->_context!=self)fail(@"Fault belongs to another context");
    if(!object->_mineFault)return YES;
    /* A refreshed insertion retains its temporary identity and context, but
     * has no persistent record to fetch. Fulfill that empty fault locally. */
    if(object.objectID.isTemporaryID && !object->_inserted) {
        [object->_values removeAllObjects];[object->_relationships removeAllObjects];
        object->_mineFault=NO;object->_mineInaccessibleFault=NO;
        return YES;
    }
    if(!_coordinator)return errorResult(error,133000,@"The fault has no persistent store coordinator",nil);
    [_coordinator lock];
    @try {
        NSPersistentStore *store=nil;
        for(NSPersistentStore *candidate in _coordinator->_stores)
            if(MineCDObjectIDBelongsToStore(object.objectID,candidate)){store=candidate;break;}
        if(!store)return errorResult(error,133000,@"The fault's persistent store is no longer attached",nil);
        if(!reloadStore(store,error))return NO;
        NSDictionary *record=store->_records[object.objectID->_token];
        if(!record){if(missing)*missing=YES;return errorResult(error,133000,@"No object exists for this ID",nil);}
        return loadObject(self,store,object.objectID->_token,record,error)!=nil;
    } @finally {[_coordinator unlock];}
}
- (void)mineDeleteInaccessibleFault:(NSManagedObject *)object {
    [self mineCheckThread];
    if(object->_context!=self || !object->_mineFault)fail(@"Expected an inaccessible fault in this context");
    [object->_values removeAllObjects];[object->_relationships removeAllObjects];
    [object->_committed release];object->_committed=[NSDictionary new];
    [object->_committedRelationships release];object->_committedRelationships=[NSDictionary new];
    ++object->_relationshipMutation;object->_mineFault=NO;object->_mineInaccessibleFault=YES;
    object->_inserted=NO;object->_updated=NO;object->_deleted=YES;
    [_inserted removeObject:object];[_updated removeObject:object];
    [_pendingInserted removeObject:object];[_pendingUpdated removeObject:object];
    [_deleted addObject:object];[_pendingDeleted addObject:object];
}
- (NSManagedObject *)existingObjectWithID:(NSManagedObjectID *)objectID error:(NSError **)error {
    [self mineCheckThread];NSManagedObject *object=MineCDCopyRegisteredObject(self,MineCDIdentityKey(objectID));
    if(object){
        if(!object->_deleted){
            if(object->_mineFault){BOOL missing=NO;if(![self mineRealizeFault:object missing:&missing error:error]){[object release];return nil;}}
            return [object autorelease];
        }
        [object release];errorResult(error,NSPersistentStoreSaveError,@"Object is deleted in this context",nil);return nil;
    }
    [_coordinator lock];@try{NSPersistentStore *store=nil;for(NSPersistentStore *candidate in _coordinator->_stores)if(MineCDObjectIDBelongsToStore(objectID,candidate)){store=candidate;break;}
        if(!store){errorResult(error,NSPersistentStoreSaveError,@"Object ID does not belong to an attached store",nil);return nil;}
        if(!reloadStore(store,error))return nil;
        NSDictionary *record=[store->_records objectForKey:objectID->_token];
        if(!record){errorResult(error,NSPersistentStoreSaveError,@"No object exists for this ID",nil);return nil;}
        return loadObject(self,store,objectID->_token,record,error);
    }@finally{[_coordinator unlock];}
}
- (void)refreshObject:(NSManagedObject *)object mergeChanges:(BOOL)flag {
    [self mineCheckThread];if(_undoReplayBatch||_mutationDepth)fail(@"Cannot refresh during managed graph mutation");
    if(!belongs(self,object))fail(@"Refresh requires an object registered in this context");
    if(object->_inserted && object.objectID.isTemporaryID && !flag) {
        [object retain];
        @try {
            [object willTurnIntoFault];
            MineCDDisconnectInserted(object);
            [_inserted removeObject:object];[_updated removeObject:object];[_deleted removeObject:object];
            [_pendingInserted removeObject:object];[_pendingUpdated removeObject:object];[_pendingDeleted removeObject:object];
            [object->_values removeAllObjects];[object->_relationships removeAllObjects];
            [object->_committed release];object->_committed=[NSDictionary new];
            [object->_committedRelationships release];object->_committedRelationships=[NSDictionary new];
            ++object->_relationshipMutation;
            object->_inserted=NO;object->_updated=NO;object->_deleted=NO;
            object->_mineFault=YES;object->_mineInaccessibleFault=NO;
            _mineRefreshChanges=YES;
            [_pendingInvalidated removeObject:object];[_pendingRefreshed addObject:object];
            [self mineClearUndoHistory];
            [object didTurnIntoFault];
        } @finally {[object release];}
        return;
    }
    if (object->_inserted || flag)
        fail(@"Refresh requires a persistent object and mergeChanges:NO");
    NSError *error = nil;
    [_coordinator lock];
    @try {
        NSPersistentStore *store = object.objectID.persistentStore;
        if (!store || ![_coordinator->_stores containsObject:store] ||
            !reloadStore(store, &error) || !restoreObjects(self, @[object], store, NO, &error))
            fail(error.localizedDescription ?: @"Store is not attached");
        [self mineClearUndoHistory];
    } @finally {
        [_coordinator unlock];
    }
}

- (BOOL)mineResolveRollbackConflicts:(NSArray<NSMergeConflict *> *)conflicts error:(NSError **)error {
    [self mineCheckThread];if(_undoReplayBatch||_mutationDepth)return errorResult(error,NSPersistentStoreSaveConflictsError,@"Cannot resolve conflicts during managed graph mutation",nil);
    [_coordinator lock];
    @try {
        NSPersistentStore *store = [_coordinator->_stores firstObject];
        if (!store)
            return errorResult(error, NSPersistentStoreSaveError, @"Coordinator has no persistent store", nil);
        if (!reloadStore(store, error)) return NO;
        NSMutableArray *objects = [NSMutableArray array];
        for (NSMergeConflict *conflict in conflicts) {
            NSManagedObject *object = conflict.sourceObject;
            if (!belongs(self, object) || object->_version != conflict.oldVersionNumber ||
                [[[store->_records objectForKey:object.objectID->_token] objectForKey:@"version"] unsignedIntegerValue] != conflict.newVersionNumber)
                return errorResult(error, NSPersistentStoreSaveConflictsError, @"Conflict is stale or belongs to another context", nil);
            [objects addObject:object];
        }
        BOOL restored=restoreObjects(self, objects, store, YES, error);if(restored)[self mineClearUndoHistory];return restored;
    } @finally {
        [_coordinator unlock];
    }
}

- (void)processPendingChanges {
    [self mineCheckThread];
    if(_mutationDepth||_undoInstalling||_undoProcessing)return;
    _undoProcessing=YES;
    @try {
        if(_undoManager&&_deleted.count){NSError *error=nil;if(![self minePropagateDeletes:NO error:&error])fail(error.localizedDescription);}
        [self mineCloseUndoBatch];
    } @finally {_undoProcessing=NO;}
    if (!_pendingInserted.count && !_pendingUpdated.count && !_pendingDeleted.count &&
        !_pendingRefreshed.count && !_pendingInvalidated.count) return;
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:
        changeInfo([NSSet setWithSet:_pendingInserted], [NSSet setWithSet:_pendingUpdated], [NSSet setWithSet:_pendingDeleted])];
    if (_pendingRefreshed.count)
        [info setObject:[NSSet setWithSet:_pendingRefreshed] forKey:NSRefreshedObjectsKey];
    if (_pendingInvalidated.count)
        [info setObject:[NSSet setWithSet:_pendingInvalidated] forKey:NSInvalidatedObjectsKey];
    [_pendingInserted removeAllObjects]; [_pendingUpdated removeAllObjects]; [_pendingDeleted removeAllObjects];
    [_pendingRefreshed removeAllObjects]; [_pendingInvalidated removeAllObjects];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSManagedObjectContextObjectsDidChangeNotification
                                                        object:self userInfo:info];
}
- (BOOL)save:(NSError **)error {
    [self mineCheckThread];
    if(_undoReplayBatch||_mutationDepth)return errorResult(error,NSPersistentStoreSaveError,@"Cannot save during managed graph mutation",nil);
    if (error) *error = nil;
    [self processPendingChanges];
    if (!_coordinator) return errorResult(error, NSPersistentStoreSaveError, @"Context has no coordinator", nil);
    [[NSNotificationCenter defaultCenter] postNotificationName:NSManagedObjectContextWillSaveNotification object:self];
    BOOL rollbackPolicy = _mergePolicy.mergeType == NSRollbackMergePolicyType;
    if (!rollbackPolicy) {
        if (![self minePrepareDeletes:error]) return NO;
        for (NSManagedObject *object in _inserted) if (![object validateForInsert:error]) return NO;
        for (NSManagedObject *object in _updated) if (![object validateForUpdate:error]) return NO;
    }
    NSDictionary *changes = nil;
    BOOL resolved = NO;
    [_coordinator lock]; NSPersistentStore *store = nil;
    @try {
        if(!_coordinator->_stores.count)return errorResult(error,NSPersistentStoreSaveError,@"Coordinator has no persistent store",nil);
        NSMutableSet *targets=[NSMutableSet set];
        for(NSManagedObject *object in [[_inserted setByAddingObjectsFromArray:_updated.allObjects]setByAddingObjectsFromArray:_deleted.allObjects]){
            NSPersistentStore *target=assignedStore(self,object);
            if(!target||![_coordinator->_stores containsObject:target])
                return errorResult(error,NSPersistentStoreSaveError,@"A changed object has no unambiguous attached persistent store",@{NSAffectedObjectsErrorKey:@[object]});
            [targets addObject:target];
        }
        for(NSPersistentStore *candidate in _coordinator->_stores)if(candidate->_mineMetadataDirty)[targets addObject:candidate];
        if(!targets.count){_mineRefreshChanges=NO;return YES;}
        if(targets.count>1)return errorResult(error,NSPersistentStoreSaveError,@"A save that changes multiple persistent stores is not implemented",@{NSAffectedStoresErrorKey:targets.allObjects});
        store=targets.anyObject;
        if (!self.hasChanges&&!store->_mineMetadataDirty) return YES;
        if (store.isReadOnly) return errorResult(error, NSPersistentStoreSaveError, @"Cannot save changes to a read-only persistent store", nil);
        if (store->_backend) {
            NSDictionary *fresh = [store->_backend beginWrite:error];
            if (!fresh) return NO;
            [store->_records setDictionary:fresh];
        }
        if (rollbackPolicy) {
            NSArray *conflicts = optimisticConflicts(self, store, error);
            if (!conflicts) return NO;
            if (conflicts.count) {
                NSMutableArray *objects = [NSMutableArray array];
                for (NSMergeConflict *conflict in conflicts) [objects addObject:conflict.sourceObject];
                if (!restoreObjects(self, objects, store, YES, error)) return NO;
                resolved = YES;
                if (!self.hasChanges&&!store->_mineMetadataDirty) return YES;
            }
            if (![self minePrepareDeletes:error]) return NO;
            for (NSManagedObject *object in _inserted) if (![object validateForInsert:error]) return NO;
            for (NSManagedObject *object in _updated) if (![object validateForUpdate:error]) return NO;
        }
        NSArray *conflicts = optimisticConflicts(self, store, error);
        if (!conflicts) return NO;
        if (conflicts.count) return reportConflicts(conflicts, error);
        changes = changeInfo(self.insertedObjects, self.updatedObjects, self.deletedObjects);
        NSMutableDictionary *assigned=[NSMutableDictionary dictionary];
        for(NSManagedObject *o in _inserted) {
            NSManagedObjectID *identity=o.objectID;
            if(!identity.isTemporaryID&&(!MineCDObjectIDBelongsToStore(identity,store)||store->_records[identity->_token]))
                return errorResult(error,NSPersistentStoreSaveConflictsError,@"A restored permanent object identity already exists or belongs to another store",@{NSAffectedObjectsErrorKey:@[o]});
            NSString *token=identity.isTemporaryID?[store->_backend tokenForNewObjectInEntity:o.entity.name error:error]:nil;
            if(identity.isTemporaryID&&!token)return NO;
            assigned[MineCDIdentityKey(identity)]=identity.isTemporaryID?MineCDMakeID(o.entity,store,token):identity;
        }
        NSMutableDictionary *next=[NSMutableDictionary dictionaryWithDictionary:store->_records];
        for(NSManagedObject *o in [_inserted setByAddingObjectsFromArray:_updated.allObjects]){
            NSManagedObjectID *oid=[assigned objectForKey:MineCDIdentityKey(o.objectID)]?:o.objectID;
            NSDictionary *values=MineCDPersistentValues(o,error),*rels=MineCDStoreRelationships(o,assigned,error);if(!values||!rels)return NO;
            [next setObject:@{@"entity":o.entity.name,@"values":values,@"relationships":rels,@"version":@((o->_inserted&&o.objectID.isTemporaryID)?1:o->_version+1)}forKey:oid->_token];
        }
        for(NSManagedObject *o in _deleted)[next removeObjectForKey:o.objectID->_token];
        if(store->_backend){
            if(store->_mineMetadataDirty&&![store->_backend writeMetadata:store->_mineMetadata error:error])return NO;
            if(![store->_backend commitRecords:next previous:store->_records error:error])return NO;
        }
        if(store->_mineMetadataDirty){[store->_mineCommittedMetadata release];store->_mineCommittedMetadata=[store->_mineMetadata retain];store->_mineMetadataDirty=NO;}
        [store->_records setDictionary:next];
        NSArray *inserted=[_inserted.allObjects copy];
        for(NSManagedObject *o in inserted){NSString *oldKey=MineCDIdentityKey(o.objectID);NSManagedObjectID *oid=[assigned objectForKey:oldKey];[o retain];removeRegistration(self,oldKey);[o->_objectID release];o->_objectID=[oid retain];[o->_mineAssignedStore release];o->_mineAssignedStore=nil;registerObject(self,o,MineCDIdentityKey(oid));[o release];o->_inserted=NO;}
        NSArray *registered=copyRegisteredObjects(self);for(NSManagedObject *o in registered)MineCDRemapRelationshipIDs(o,assigned);[registered release];
        for(NSManagedObject *o in [NSSet setWithArray:[inserted arrayByAddingObjectsFromArray:_updated.allObjects]]){[o->_committed release];o->_committed=[o->_values copy];[o->_committedRelationships release];o->_committedRelationships=[o->_relationships copy];o->_version=[[[store->_records objectForKey:o.objectID->_token]objectForKey:@"version"]unsignedIntegerValue];o->_updated=NO;}
        [inserted release];
        for(NSManagedObject *o in _deleted.allObjects){[_undoDeleteOrigins removeObjectForKey:o];o->_context=nil;o->_deleted=NO;o->_mineFault=YES;o->_mineInaccessibleFault=NO;removeRegistration(self,MineCDIdentityKey(o.objectID));}
        [_inserted removeAllObjects];[_updated removeAllObjects];[_deleted removeAllObjects];
    } @finally {
        if (store && error && *error && !(*error).userInfo[NSAffectedStoresErrorKey]) {
            NSError *cause = *error;
            NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:cause.userInfo ?: @{}];
            info[NSAffectedStoresErrorKey] = @[store];
            *error = [NSError errorWithDomain:cause.domain code:cause.code userInfo:info];
        }
        if (store) [store->_backend rollback];
        [_coordinator unlock];
        if (resolved) {[self mineClearUndoHistory];[self processPendingChanges];}
    }
    _mineRefreshChanges=NO;
    [[NSNotificationCenter defaultCenter]postNotificationName:NSManagedObjectContextDidSaveNotification object:self userInfo:changes];return YES;
}
- (void)rollback {
    [self mineCheckThread];if(_undoReplayBatch||_mutationDepth)fail(@"Cannot roll back during managed graph mutation");[self mineClearUndoHistory];_mineRefreshChanges=NO;
    for(NSManagedObject *object in _inserted.allObjects) {
        object->_context=nil;object->_inserted=NO;[object->_mineAssignedStore release];object->_mineAssignedStore=nil;removeRegistration(self,MineCDIdentityKey(object.objectID));
    }
    for(NSManagedObject *object in [_updated setByAddingObjectsFromArray:_deleted.allObjects]) {
        if(object->_mineInaccessibleFault){object->_mineFault=YES;object->_mineInaccessibleFault=NO;}
        [object->_values setDictionary:object->_committed];[object->_relationships setDictionary:object->_committedRelationships];++object->_relationshipMutation;object->_updated=NO;object->_deleted=NO;
    }
    [_inserted removeAllObjects];[_updated removeAllObjects];[_deleted removeAllObjects];
    [_pendingInserted removeAllObjects];[_pendingUpdated removeAllObjects];[_pendingDeleted removeAllObjects];
    [_pendingRefreshed removeAllObjects];[_pendingInvalidated removeAllObjects];
}
- (void)reset {
    [self mineCheckThread];if(_undoReplayBatch||_mutationDepth)fail(@"Cannot reset during managed graph mutation");[self mineClearUndoHistory];_mineRefreshChanges=NO;
    clearRegistrations(self);
    [_inserted removeAllObjects];[_updated removeAllObjects];[_deleted removeAllObjects];
    [_pendingInserted removeAllObjects];[_pendingUpdated removeAllObjects];[_pendingDeleted removeAllObjects];
    [_pendingRefreshed removeAllObjects];[_pendingInvalidated removeAllObjects];
}
- (void)lock {[_lock lock];}
- (void)unlock {[_lock unlock];}
- (BOOL)tryLock {return [_lock tryLock];}
- (void)undo {[self mineCheckThread];[self processPendingChanges];[_undoManager undo];}
- (void)redo {[self mineCheckThread];[self processPendingChanges];[_undoManager redo];}
- (void)dealloc {
    [self mineClearUndoHistory];[NSNotificationCenter.defaultCenter removeObserver:self];[_undoManager release];[_undoBatches release];[_undoDeleteOrigins release];[_parent release];
    clearRegistrations(self);
    if(_queue){if(_concurrencyType==NSPrivateQueueConcurrencyType)dispatch_queue_set_specific(_queue,self,NULL,NULL);dispatch_release(_queue);}
    [_coordinator release];[_lock release];[_registered release];[_inserted release];[_updated release];[_deleted release];
    [_mergePolicy release];[_pendingRefreshed release];[_pendingInvalidated release];
    [_pendingInserted release];[_pendingUpdated release];[_pendingDeleted release];[super dealloc];
}
@end

@interface NSPersistentStoreRequest () {
    NSPersistentStoreRequestType _requestType;
    NSArray *_affectedStores;
}
@end
@implementation NSPersistentStoreRequest
- (NSPersistentStoreRequestType)requestType { return _requestType; }
- (void)setRequestType:(NSPersistentStoreRequestType)type { _requestType = type; }
- (NSArray *)affectedStores { return [[_affectedStores copy] autorelease]; }
- (void)setAffectedStores:(NSArray *)stores {
    if(stores&&![stores isKindOfClass:NSArray.class])fail(@"affectedStores requires an array of persistent stores");
    for(id store in stores)if(![store isKindOfClass:NSPersistentStore.class])fail(@"affectedStores requires persistent store instances");
    NSArray *copy = [stores copy];
    [_affectedStores release];
    _affectedStores = copy;
}
- (void)dealloc {
    [_affectedStores release];
    [super dealloc];
}
@end

@interface NSBatchDeleteRequest () {
    NSFetchRequest *_fetchRequest;
    NSArray *_objectIDs;
    NSBatchDeleteRequestResultType _resultType;
}
@end
@implementation NSBatchDeleteRequest
- (instancetype)initWithFetchRequest:(NSFetchRequest *)request {
    if (![request isKindOfClass:NSFetchRequest.class]) fail(@"NSBatchDeleteRequest requires a fetch request");
    if ((self = [super init])) {
        self.requestType = NSBatchDeleteRequestType;
        _fetchRequest = [request copy];
    }
    return self;
}
- (instancetype)initWithObjectIDs:(NSArray *)objectIDs {
    if (![objectIDs isKindOfClass:NSArray.class]) fail(@"NSBatchDeleteRequest requires object IDs");
    for (id objectID in objectIDs)
        if (![objectID isKindOfClass:NSManagedObjectID.class]) fail(@"Expected NSManagedObjectID");
    if ((self = [super init])) {
        self.requestType = NSBatchDeleteRequestType;
        _objectIDs = [objectIDs copy];
    }
    return self;
}
- (NSFetchRequest *)fetchRequest { return _fetchRequest; }
- (NSArray *)objectIDs { return _objectIDs; }
- (NSBatchDeleteRequestResultType)resultType { return _resultType; }
- (void)setResultType:(NSBatchDeleteRequestResultType)type { _resultType = type; }
- (void)dealloc {
    [_fetchRequest release];
    [_objectIDs release];
    [super dealloc];
}
@end

@implementation NSPersistentStoreResult
@end

@implementation NSBatchDeleteResult
- (id)result { return _result; }
- (NSBatchDeleteRequestResultType)resultType { return _resultType; }
- (void)dealloc {
    [_result release];
    [super dealloc];
}
@end

#include "CoreDataUndo.inc"
