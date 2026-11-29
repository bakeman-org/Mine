/* SPDX-License-Identifier: MIT -- currently implemented Core Data interfaces. */
#pragma once
#import <Foundation/Foundation.h>
@class NSEntityDescription, NSManagedObjectModel, NSManagedObject, NSManagedObjectContext;
@class NSManagedObjectID, NSPersistentStore, NSPersistentStoreCoordinator, NSFetchRequest;
@class NSRelationshipDescription, NSFetchIndexDescription, NSFetchIndexElementDescription;
@class NSMergePolicy;
@class NSMappingModel, NSMigrationManager;
@class NSPersistentStoreDescription, NSPersistentContainer, NSFetchedResultsController;
@class NSPersistentStoreRequest, NSPersistentStoreResult, NSBatchDeleteRequest, NSBatchDeleteResult;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, NSAttributeType) {
    NSUndefinedAttributeType NS_SWIFT_NAME(undefinedAttributeType)=0, NSInteger16AttributeType NS_SWIFT_NAME(integer16AttributeType)=100, NSInteger32AttributeType NS_SWIFT_NAME(integer32AttributeType)=200,
    NSInteger64AttributeType NS_SWIFT_NAME(integer64AttributeType)=300, NSDoubleAttributeType NS_SWIFT_NAME(doubleAttributeType)=500, NSFloatAttributeType NS_SWIFT_NAME(floatAttributeType)=600,
    NSDecimalAttributeType NS_SWIFT_NAME(decimalAttributeType)=400, NSStringAttributeType NS_SWIFT_NAME(stringAttributeType)=700, NSBooleanAttributeType NS_SWIFT_NAME(booleanAttributeType)=800, NSDateAttributeType NS_SWIFT_NAME(dateAttributeType)=900,
    NSBinaryDataAttributeType NS_SWIFT_NAME(binaryDataAttributeType)=1000, NSUUIDAttributeType NS_SWIFT_NAME(UUIDAttributeType)=1100, NSURIAttributeType NS_SWIFT_NAME(URIAttributeType)=1200,
    NSTransformableAttributeType NS_SWIFT_NAME(transformableAttributeType)=1800, NSObjectIDAttributeType NS_SWIFT_NAME(objectIDAttributeType)=2000
};
typedef NS_ENUM(NSUInteger, NSDeleteRule) {
    NSNoActionDeleteRule NS_SWIFT_NAME(noAction)=0, NSNullifyDeleteRule NS_SWIFT_NAME(nullify)=1, NSCascadeDeleteRule NS_SWIFT_NAME(cascade)=2, NSDenyDeleteRule NS_SWIFT_NAME(deny)=3
};
typedef NS_ENUM(NSUInteger, NSFetchIndexElementType) {
    NSFetchIndexElementTypeBinary=0, NSFetchIndexElementTypeRTree=1
};
typedef NS_ENUM(NSUInteger, NSManagedObjectContextConcurrencyType) {
    NSConfinementConcurrencyType NS_SWIFT_NAME(confinement)=0, NSPrivateQueueConcurrencyType NS_SWIFT_NAME(privateQueue)=1, NSMainQueueConcurrencyType NS_SWIFT_NAME(mainQueue)=2
};
typedef NS_OPTIONS(NSUInteger, NSFetchRequestResultType) {
    NSManagedObjectResultType NS_SWIFT_NAME(managedObject)=0x00, NSManagedObjectIDResultType NS_SWIFT_NAME(managedObjectID)=0x01,
    NSDictionaryResultType NS_SWIFT_NAME(dictionary)=0x02, NSCountResultType NS_SWIFT_NAME(count)=0x04
};
enum { NSManagedObjectValidationError=1550, NSValidationMissingMandatoryPropertyError=1570, NSValidationRelationshipLacksMinimumCountError=1580, NSValidationRelationshipExceedsMaximumCountError=1590, NSValidationRelationshipDeniedDeleteError=1600,
 NSValidationNumberTooLargeError=1610, NSValidationNumberTooSmallError=1620,
 NSPersistentStoreInvalidTypeError=134000, NSPersistentStoreSaveError=134030,
 NSPersistentStoreSaveConflictsError=134050,
 NSMigrationError=134110, NSMigrationCancelledError=134120, NSMigrationMissingMappingModelError=134140,
 NSMigrationManagerSourceStoreError=134150, NSMigrationManagerDestinationStoreError=134160,
 NSInferredMappingModelError=134190 };
FOUNDATION_EXPORT NSString *const NSInMemoryStoreType;
FOUNDATION_EXPORT NSString *const NSSQLiteStoreType, *const NSXMLStoreType, *const NSSQLitePragmasOption, *const NSSQLiteManualVacuumOption;
FOUNDATION_EXPORT NSString *const NSReadOnlyPersistentStoreOption;
FOUNDATION_EXPORT NSString *const NSMigratePersistentStoresAutomaticallyOption, *const NSInferMappingModelAutomaticallyOption;
FOUNDATION_EXPORT NSString *const NSPersistentStoreConnectionPoolMaxSizeKey;
FOUNDATION_EXPORT NSString *const NSStoreUUIDKey;
FOUNDATION_EXPORT NSString *const NSStoreTypeKey;
FOUNDATION_EXPORT NSString *const NSInsertedObjectsKey;
FOUNDATION_EXPORT NSString *const NSUpdatedObjectsKey;
FOUNDATION_EXPORT NSString *const NSDeletedObjectsKey;
FOUNDATION_EXPORT NSString *const NSRefreshedObjectsKey;
FOUNDATION_EXPORT NSString *const NSInvalidatedObjectsKey;
FOUNDATION_EXPORT id const NSErrorMergePolicy;
FOUNDATION_EXPORT id const NSRollbackMergePolicy;
FOUNDATION_EXPORT NSString *const NSManagedObjectContextObjectsDidChangeNotification;
FOUNDATION_EXPORT NSString *const NSManagedObjectContextWillSaveNotification;
FOUNDATION_EXPORT NSString *const NSManagedObjectContextDidSaveNotification;
FOUNDATION_EXPORT NSString *const NSValidationObjectErrorKey;
FOUNDATION_EXPORT NSString *const NSValidationKeyErrorKey;
FOUNDATION_EXPORT NSString *const NSValidationValueErrorKey;
FOUNDATION_EXPORT NSString *const NSAffectedObjectsErrorKey;
FOUNDATION_EXPORT NSString *const NSAffectedStoresErrorKey;
FOUNDATION_EXPORT NSString *const NSValidationPredicateErrorKey;
FOUNDATION_EXPORT NSString *const NSPersistentStoreSaveConflictsErrorKey;

@interface NSPropertyDescription : NSObject <NSCoding>
- (instancetype)init;
@property(copy) NSString *name;
@property(getter=isOptional) BOOL optional;
@property(readonly, assign, nullable) NSEntityDescription *entity;
@property(getter=isTransient) BOOL transient;
@property(getter=isIndexed) BOOL indexed;
@property(copy, nullable) NSDictionary *userInfo;
@property(copy, nullable) NSString *renamingIdentifier;
@property(copy, nullable) NSString *versionHashModifier;
@property(readonly, copy) NSArray *validationPredicates, *validationWarnings;
- (void)setValidationPredicates:(NSArray *)predicates withValidationWarnings:(NSArray *)warnings;
@end
@interface NSAttributeDescription : NSPropertyDescription
- (instancetype)init;
@property NSAttributeType attributeType;
@property(retain, nullable) id defaultValue;
@property(copy, nullable) NSString *attributeValueClassName;
@property(copy, nullable) NSString *valueTransformerName;
@end
@interface NSRelationshipDescription : NSPropertyDescription
- (instancetype)init;
@property(weak, nullable) NSEntityDescription *destinationEntity;
@property(weak, nullable) NSRelationshipDescription *inverseRelationship;
@property NSUInteger minCount, maxCount;
@property NSDeleteRule deleteRule;
@property(getter=isOrdered) BOOL ordered;
@property(readonly, getter=isToMany) BOOL toMany;
@end
@interface NSFetchIndexElementDescription : NSObject <NSCoding>
- (instancetype)initWithProperty:(NSPropertyDescription *)property collationType:(NSFetchIndexElementType)type;
@property(readonly, retain) NSPropertyDescription *property;
@property(readonly, copy) NSString *propertyName;
@property(readonly) NSFetchIndexElementType collationType;
@property(getter=isAscending) BOOL ascending;
@property(readonly, assign, nullable) NSFetchIndexDescription *indexDescription;
@end
@interface NSFetchIndexDescription : NSObject <NSCoding>
- (instancetype)initWithName:(NSString *)name elements:(NSArray *)elements;
@property(copy) NSString *name;
@property(copy) NSArray *elements;
@property(retain, nullable) NSPredicate *partialIndexPredicate;
@property(readonly, assign, nullable) NSEntityDescription *entity;
@end
@interface NSEntityDescription : NSObject <NSCoding>
- (instancetype)init;
@property(copy) NSString *name;
@property(copy, nullable) NSString *managedObjectClassName;
@property(copy) NSArray *properties;
@property(readonly, copy) NSDictionary *propertiesByName;
@property(readonly, copy) NSDictionary *attributesByName;
@property(readonly, copy) NSDictionary *relationshipsByName;
@property(copy) NSArray *indexes;
@property(copy) NSDictionary *userInfo;
@property(copy) NSString *renamingIdentifier;
@property(copy) NSString *versionHashModifier;
@property(readonly, assign, nullable) NSEntityDescription *superentity;
@property(copy) NSArray *subentities;
@property(readonly, assign, nullable) NSManagedObjectModel *managedObjectModel;
+ (NSEntityDescription *)entityForName:(NSString *)name inManagedObjectContext:(NSManagedObjectContext *)context NS_SWIFT_NAME(entity(forEntityName:in:));
+ (NSManagedObject *)insertNewObjectForEntityForName:(NSString *)name inManagedObjectContext:(NSManagedObjectContext *)context NS_SWIFT_NAME(insertNewObject(forEntityName:into:));
@end
@interface NSManagedObjectModel : NSObject <NSCoding, NSCopying>
- (instancetype)init;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url;
+ (nullable NSManagedObjectModel *)mergedModelFromBundles:(nullable NSArray *)bundles;
+ (nullable NSManagedObjectModel *)modelByMergingModels:(NSArray *)models;
@property(copy) NSArray *entities;
@property(readonly, copy) NSDictionary *entitiesByName;
@property(copy) NSSet *versionIdentifiers;
@property(readonly, copy) NSDictionary *fetchRequestTemplatesByName;
- (void)setFetchRequestTemplate:(NSFetchRequest *)request forName:(NSString *)name;
- (nullable NSFetchRequest *)fetchRequestTemplateForName:(NSString *)name;
- (nullable NSFetchRequest *)fetchRequestFromTemplateWithName:(NSString *)name substitutionVariables:(NSDictionary *)variables;
@end
typedef NSUInteger NSPersistentStoreRequestType;
enum { NSFetchRequestType = 1, NSSaveRequestType = 2, NSBatchInsertRequestType = 5, NSBatchUpdateRequestType = 6, NSBatchDeleteRequestType = 7 };
@interface NSPersistentStoreRequest : NSObject
@property NSPersistentStoreRequestType requestType;
@property(copy) NSArray *affectedStores;
@end
@interface NSFetchRequest<__covariant ResultType: id> : NSPersistentStoreRequest <NSCoding, NSCopying>
+ (instancetype)fetchRequestWithEntityName:(NSString *)name;
- (instancetype)initWithEntityName:(NSString *)name;
@property(retain, nullable) NSEntityDescription *entity;
@property(readonly, copy) NSString *entityName;
@property(retain, nullable) NSPredicate *predicate;
@property(copy, nullable) NSArray<NSSortDescriptor *> *sortDescriptors;
@property NSUInteger fetchLimit;
@property NSUInteger fetchOffset;
@property NSUInteger fetchBatchSize;
@property BOOL returnsObjectsAsFaults;
@property(copy) NSArray<NSString *> *relationshipKeyPathsForPrefetching;
@property NSUInteger resultType;
@end
@interface NSManagedObjectID : NSObject <NSCopying>
@property(readonly, retain) NSEntityDescription *entity;
@property(readonly, weak, nullable) NSPersistentStore *persistentStore;
@property(readonly, getter=isTemporaryID) BOOL temporaryID;
- (NSURL *)URIRepresentation;
@end
@interface NSPersistentStore : NSObject
@property(getter=isReadOnly) BOOL readOnly;
@property(readonly, copy) NSString *type;
@property(retain) NSString *identifier;
@property(readonly, retain, nullable) NSURL *URL;
@property(readonly, copy) NSDictionary *options;
@property(copy) NSDictionary *metadata;
@property(readonly, assign, nullable) NSPersistentStoreCoordinator *persistentStoreCoordinator;
@end
@interface NSPersistentStoreCoordinator : NSObject <NSLocking>
+ (nullable NSDictionary *)metadataForPersistentStoreOfType:(NSString *)type URL:(NSURL *)url options:(nullable NSDictionary *)options error:(NSError **)error;
+ (nullable NSDictionary *)metadataForPersistentStoreOfType:(NSString *)type URL:(NSURL *)url error:(NSError **)error;
- (nullable NSDictionary *)metadataForPersistentStore:(NSPersistentStore *)store;
- (void)setMetadata:(NSDictionary *)metadata forPersistentStore:(NSPersistentStore *)store;
- (instancetype)initWithManagedObjectModel:(NSManagedObjectModel *)model;
- (void)performBlock:(void (^)(void))block;
- (void)performBlockAndWait:(void (^)(void))block;
@property(readonly, retain) NSManagedObjectModel *managedObjectModel;
@property(readonly, copy) NSArray *persistentStores;
- (nullable NSPersistentStore *)addPersistentStoreWithType:(NSString *)type configuration:(nullable NSString *)configuration
 URL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error;
- (BOOL)removePersistentStore:(NSPersistentStore *)store error:(NSError **)error;
- (nullable NSManagedObjectID *)managedObjectIDForURIRepresentation:(NSURL *)url;
- (void)lock;
- (void)unlock;
- (BOOL)tryLock;
@end
@interface NSManagedObject : NSObject
- (instancetype)initWithEntity:(NSEntityDescription *)entity insertIntoManagedObjectContext:(NSManagedObjectContext *)context;
@property(readonly, retain) NSEntityDescription *entity;
@property(readonly, assign, nullable) NSManagedObjectContext *managedObjectContext;
@property(readonly, retain) NSManagedObjectID *objectID;
@property(readonly, getter=isInserted) BOOL inserted;
@property(readonly, getter=isUpdated) BOOL updated;
@property(readonly, getter=isDeleted) BOOL deleted;
@property(readonly) BOOL hasChanges;
@property(readonly,getter=isFault) BOOL fault;
- (void)willTurnIntoFault;
- (void)didTurnIntoFault;
- (void)willAccessValueForKey:(NSString *)key;
- (void)didAccessValueForKey:(NSString *)key;
- (nullable id)primitiveValueForKey:(NSString *)key;
- (void)setPrimitiveValue:(nullable id)value forKey:(NSString *)key;
- (nullable NSMutableSet *)mutableSetValueForKey:(NSString *)key;
- (nullable NSMutableOrderedSet *)mutableOrderedSetValueForKey:(NSString *)key;
- (NSDictionary *)changedValues;
- (NSDictionary *)committedValuesForKeys:(NSArray *)keys;
- (BOOL)validateForInsert:(NSError **)error;
- (BOOL)validateForUpdate:(NSError **)error;
- (BOOL)validateForDelete:(NSError **)error;
@end
@interface NSMergeConflict : NSObject
- (instancetype)initWithSource:(NSManagedObject *)source newVersion:(NSUInteger)newVersion
 oldVersion:(NSUInteger)oldVersion cachedSnapshot:(NSDictionary *)cached persistedSnapshot:(NSDictionary *)persisted;
@property(readonly, retain) NSManagedObject *sourceObject;
@property(readonly) NSUInteger oldVersionNumber, newVersionNumber;
@property(readonly, copy) NSDictionary *objectSnapshot, *cachedSnapshot, *persistedSnapshot;
@end
typedef NSUInteger NSMergePolicyType;
enum {
    NSErrorMergePolicyType = 0,
    NSMergeByPropertyStoreTrumpMergePolicyType = 1,
    NSMergeByPropertyObjectTrumpMergePolicyType = 2,
    NSOverwriteMergePolicyType = 3,
    NSRollbackMergePolicyType = 4
};
@interface NSMergePolicy : NSObject
- (instancetype)initWithMergeType:(NSMergePolicyType)type;
@property(readonly) NSMergePolicyType mergeType;
+ (NSMergePolicy *)errorMergePolicy;
+ (NSMergePolicy *)rollbackMergePolicy;
- (BOOL)resolveConflicts:(NSArray *)list error:(NSError **)error;
- (BOOL)resolveOptimisticLockingVersionConflicts:(NSArray<NSMergeConflict *> *)list error:(NSError **)error;
@end

@interface NSManagedObjectContext : NSObject <NSLocking>
- (instancetype)initWithConcurrencyType:(NSManagedObjectContextConcurrencyType)type;
- (void)performBlock:(void (^)(void))block;
- (void)performBlockAndWait:(void (^)(void))block;
@property(retain, nullable) NSPersistentStoreCoordinator *persistentStoreCoordinator;
@property(retain, nullable) NSManagedObjectContext *parentContext;
@property BOOL automaticallyMergesChangesFromParent;
- (void)mergeChangesFromContextDidSaveNotification:(NSNotification *)notification;
@property(readonly) NSManagedObjectContextConcurrencyType concurrencyType;
@property(readonly) BOOL hasChanges;
@property(readonly, copy) NSSet *insertedObjects, *updatedObjects, *deletedObjects, *registeredObjects;
@property BOOL retainsRegisteredObjects;
@property BOOL shouldDeleteInaccessibleFaults;
@property(retain, nullable) NSUndoManager *undoManager;
@property(retain) id mergePolicy;
- (void)insertObject:(NSManagedObject *)object;
- (void)assignObject:(id)object toPersistentStore:(NSPersistentStore *)store;
- (void)deleteObject:(NSManagedObject *)object;
- (nullable NSArray *)executeFetchRequest:(NSFetchRequest *)request error:(NSError **)error NS_SWIFT_NAME(fetch(_:));
- (NSUInteger)countForFetchRequest:(NSFetchRequest *)request error:(NSError **)error NS_SWIFT_NAME(count(for:));
- (nullable NSPersistentStoreResult *)executeRequest:(NSPersistentStoreRequest *)request error:(NSError **)error NS_SWIFT_NAME(execute(_:));
- (NSManagedObject *)objectWithID:(NSManagedObjectID *)objectID;
- (nullable NSManagedObject *)existingObjectWithID:(NSManagedObjectID *)objectID error:(NSError **)error;
- (BOOL)save:(NSError **)error;
- (void)refreshObject:(NSManagedObject *)object mergeChanges:(BOOL)flag;
- (void)rollback;
- (void)reset;
- (void)processPendingChanges;
- (void)undo;
- (void)redo;
- (void)lock;
- (void)unlock;
- (BOOL)tryLock;
@end

@interface NSPersistentStoreDescription : NSObject <NSCopying>
+ (instancetype)persistentStoreDescriptionWithURL:(NSURL *)url;
- (instancetype)initWithURL:(NSURL *)url;
@property(copy) NSString *type;
@property(copy, nullable) NSString *configuration;
@property(copy, nullable) NSURL *URL;
@property(nonatomic) NSTimeInterval timeout;
@property(copy) NSDictionary *options;
@property(getter=isReadOnly) BOOL readOnly;
@property(copy) NSDictionary *sqlitePragmas;
@property BOOL shouldAddStoreAsynchronously;
@property BOOL shouldMigrateStoreAutomatically;
@property BOOL shouldInferMappingModelAutomatically;
- (void)setOption:(nullable NSObject *)option forKey:(NSString *)key;
- (void)setValue:(nullable NSObject *)value forPragmaNamed:(NSString *)name;
@end

@interface NSPersistentContainer : NSObject
+ (instancetype)persistentContainerWithName:(NSString *)name;
+ (instancetype)persistentContainerWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model;
+ (NSURL *)defaultDirectoryURL;
- (instancetype)initWithName:(NSString *)name;
- (instancetype)initWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model;
@property(readonly, copy) NSString *name;
@property(readonly, strong) NSManagedObjectContext *viewContext;
@property(readonly, strong) NSPersistentStoreCoordinator *persistentStoreCoordinator;
@property(readonly, strong) NSManagedObjectModel *managedObjectModel;
@property(copy) NSArray *persistentStoreDescriptions;
- (void)loadPersistentStoresWithCompletionHandler:(void (^)(NSPersistentStoreDescription *description, NSError * _Nullable error))block;
- (NSManagedObjectContext *)newBackgroundContext;
- (void)performBackgroundTask:(void (^)(NSManagedObjectContext *context))block;
@end

@protocol NSFetchedResultsSectionInfo
@property(nonatomic, readonly) NSString *name;
@property(nonatomic, readonly) NSString *indexTitle;
@property(nonatomic, readonly) NSUInteger numberOfObjects;
@property(nonatomic, readonly) NSArray *objects;
@end

typedef NSUInteger NSFetchedResultsChangeType;
enum {
    NSFetchedResultsChangeInsert = 1,
    NSFetchedResultsChangeDelete = 2,
    NSFetchedResultsChangeMove = 3,
    NSFetchedResultsChangeUpdate = 4
};

@protocol NSFetchedResultsControllerDelegate <NSObject>
@optional
- (void)controllerWillChangeContent:(NSFetchedResultsController *)controller;
- (void)controllerDidChangeContent:(NSFetchedResultsController *)controller;
- (void)controller:(NSFetchedResultsController *)controller didChangeSection:(id<NSFetchedResultsSectionInfo>)sectionInfo
           atIndex:(NSUInteger)sectionIndex forChangeType:(NSFetchedResultsChangeType)type;
- (void)controller:(NSFetchedResultsController *)controller didChangeObject:(id)anObject
       atIndexPath:(NSIndexPath *)indexPath forChangeType:(NSFetchedResultsChangeType)type
      newIndexPath:(NSIndexPath *)newIndexPath;
@end

@interface NSFetchedResultsController : NSObject
- (instancetype)initWithFetchRequest:(NSFetchRequest *)fetchRequest
                managedObjectContext:(NSManagedObjectContext *)context
                  sectionNameKeyPath:(nullable NSString *)sectionNameKeyPath
                           cacheName:(nullable NSString *)name;
- (BOOL)performFetch:(NSError **)error;
@property(nonatomic, readonly) NSFetchRequest *fetchRequest;
@property(nonatomic, readonly) NSManagedObjectContext *managedObjectContext;
@property(nonatomic, readonly, nullable) NSString *sectionNameKeyPath;
@property(nonatomic, readonly, nullable) NSString *cacheName;
@property(nonatomic, weak, nullable) id<NSFetchedResultsControllerDelegate> delegate;
@property(nonatomic, readonly, nullable) NSArray *fetchedObjects;
@property(nonatomic, readonly, nullable) NSArray *sections;
@property(nonatomic, readonly, nullable) NSArray *sectionIndexTitles;
- (nullable id)objectAtIndexPath:(NSIndexPath *)indexPath;
- (nullable NSIndexPath *)indexPathForObject:(id)object;
- (nullable NSString *)sectionIndexTitleForSectionName:(nullable NSString *)sectionName;
- (NSInteger)sectionForSectionIndexTitle:(NSString *)title atIndex:(NSInteger)index;
+ (void)deleteCacheWithName:(NSString *)name;
@end

@interface NSIndexPath (NSFetchedResultsController)
+ (NSIndexPath *)indexPathForItem:(NSInteger)item inSection:(NSInteger)section;
@property(nonatomic, readonly) NSInteger item;
@property(nonatomic, readonly) NSInteger section;
@end

typedef NSUInteger NSBatchDeleteRequestResultType;
enum {
    NSBatchDeleteResultTypeStatusOnly = 0,
    NSBatchDeleteResultTypeObjectIDs = 1,
    NSBatchDeleteResultTypeCount = 2
};
@interface NSPersistentStoreResult : NSObject
@end
@interface NSBatchDeleteRequest : NSPersistentStoreRequest
- (instancetype)initWithFetchRequest:(NSFetchRequest *)request;
- (instancetype)initWithObjectIDs:(NSArray *)objectIDs;
@property(readonly, copy) NSFetchRequest *fetchRequest;
@property(readonly, copy) NSArray *objectIDs;
@property NSBatchDeleteRequestResultType resultType;
@end
@interface NSBatchDeleteResult : NSPersistentStoreResult
@property(readonly, strong, nullable) id result;
@property(readonly) NSBatchDeleteRequestResultType resultType;
@end

NS_ASSUME_NONNULL_END

#import <CoreData/NSMappingModel.h>
#import <CoreData/NSMigrationManager.h>
#import <CoreData/MineObservation.h>
