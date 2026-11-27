/* SPDX-License-Identifier: MIT -- shared CoreData store/context state. */
#import "CoreDataModelPrivate.h"
#import "CoreDataSQLite.h"
#include <pthread.h>
#include <dispatch/dispatch.h>
@class MineCDRegistration,MineCDUndoBatch;
@interface NSManagedObjectID () {@public NSEntityDescription *_entity;__weak NSPersistentStore *_store;NSString *_token,*_storeIdentifier;BOOL _temporary;}
- (id)mineInitWithEntity:(NSEntityDescription *)entity store:(NSPersistentStore *)store token:(NSString *)token;
@end
@interface NSPersistentStore () {@public NSPersistentStoreCoordinator *_coordinator;NSString *_identifier;NSURL *_url;NSDictionary *_options;NSMutableDictionary *_records;NSString *_storeType;MineCDSQLiteBackend *_backend;BOOL _mineReadOnly;NSDictionary *_mineMetadata,*_mineCommittedMetadata;BOOL _mineMetadataDirty;NSString *_mineObjectIDNamespace;}
- (id)mineInitWithCoordinator:(NSPersistentStoreCoordinator *)coordinator URL:(NSURL *)url options:(NSDictionary *)options;
@end
@interface NSPersistentStoreCoordinator () {@public NSManagedObjectModel *_model;NSMutableArray *_stores;NSRecursiveLock *_lock;dispatch_queue_t _mineCoordinatorQueue;}
@end
@interface NSManagedObject () {@public NSEntityDescription *_entity;NSManagedObjectContext *_context;NSManagedObjectID *_objectID;NSMutableDictionary *_values,*_relationships;NSDictionary *_committed,*_committedRelationships;NSUInteger _relationshipMutation;NSUInteger _version;BOOL _inserted,_updated,_deleted,_mineFault,_mineInaccessibleFault;__weak MineCDRegistration *_registration;NSPersistentStore *_mineAssignedStore;}
- (BOOL)mineValidate:(NSError **)error;
- (BOOL)mineValidateRelationships:(NSError **)error;
@end
@interface NSMergeConflict () {NSManagedObject *_source;NSDictionary *_objectSnapshot,*_cached,*_persisted;NSUInteger _oldVersion,_newVersion;}
@end
@interface NSManagedObjectContext () {@public NSPersistentStoreCoordinator *_coordinator;NSManagedObjectContext *_parent;BOOL _automaticallyMergesChangesFromParent;NSRecursiveLock *_lock;pthread_t _owner;NSManagedObjectContextConcurrencyType _concurrencyType;dispatch_queue_t _queue;NSUInteger _performDepth;NSMutableDictionary *_registered;NSMutableSet *_inserted,*_updated,*_deleted,*_pendingInserted,*_pendingUpdated,*_pendingDeleted,*_pendingRefreshed,*_pendingInvalidated;NSMergePolicy *_mergePolicy;BOOL _retainsRegisteredObjects;NSUndoManager *_undoManager;MineCDUndoBatch *_undoPendingBatch,*_undoReplayBatch,*_undoRouteBatch;NSHashTable *_undoBatches;NSMapTable *_undoDeleteOrigins;NSUInteger _mutationDepth;BOOL _undoInstalling,_undoDeleteRouting,_undoProcessing;}
- (BOOL)mineRealizeFault:(NSManagedObject *)object missing:(BOOL *)missing error:(NSError **)error;
- (void)mineDeleteInaccessibleFault:(NSManagedObject *)object;
- (void)mineChanged:(NSManagedObject *)object;
- (MineCDUndoBatch *)mineCaptureUndo:(NSManagedObject *)object key:(NSString *)key lifecycle:(BOOL)lifecycle uninsert:(BOOL)uninsert;
- (void)mineSetUndoManager:(NSUndoManager *)manager;
- (void)mineCloseUndoBatch;
- (void)mineClearUndoHistory;
- (void)mineUndoCheckpoint:(NSNotification *)note;
- (void)mineApplyUndoBatch:(MineCDUndoBatch *)batch;
- (BOOL)minePropagateDeletes:(BOOL)validate error:(NSError **)error;
- (void)mineCheckThread;
- (BOOL)mineOnQueue;
- (void)mineInvokeBlock:(void (^)(void))block;
- (void)mineUnregister:(MineCDRegistration *)registration;
- (BOOL)minePrepareDeletes:(NSError **)error;
- (BOOL)mineResolveRollbackConflicts:(NSArray<NSMergeConflict *> *)conflicts error:(NSError **)error;
@end

#define MINE_CD_INTERNAL __attribute__((visibility("hidden")))
MINE_CD_INTERNAL NSManagedObjectID *MineCDMakeID(NSEntityDescription *,NSPersistentStore *,NSString *);
MINE_CD_INTERNAL NSString *MineCDIdentityKey(NSManagedObjectID *);
MINE_CD_INTERNAL BOOL MineCDObjectIDBelongsToStore(NSManagedObjectID *,NSPersistentStore *);
MINE_CD_INTERNAL NSManagedObject *MineCDCopyRegisteredObject(NSManagedObjectContext *,NSString *);
MINE_CD_INTERNAL id MineCDRelationshipValue(NSManagedObject *,NSRelationshipDescription *);
MINE_CD_INTERNAL id MineCDPrimitiveRelationshipValue(NSManagedObject *,NSRelationshipDescription *);
MINE_CD_INTERNAL void MineCDSetPrimitiveRelationship(NSManagedObject *,NSRelationshipDescription *,id);
MINE_CD_INTERNAL void MineCDSetRelationship(NSManagedObject *,NSRelationshipDescription *,id);
MINE_CD_INTERNAL NSDictionary *MineCDStoreRelationships(NSManagedObject *,NSDictionary *,NSError **);
MINE_CD_INTERNAL NSDictionary *MineCDRelationshipSnapshot(NSEntityDescription *, NSDictionary *, NSPersistentStore *);
MINE_CD_INTERNAL void MineCDLoadRelationships(NSManagedObject *,NSDictionary *,NSPersistentStore *);
MINE_CD_INTERNAL void MineCDRemapRelationshipIDs(NSManagedObject *,NSDictionary *);
MINE_CD_INTERNAL void MineCDDisconnectInserted(NSManagedObject *);
MINE_CD_INTERNAL NSDictionary *MineCDPersistentValues(NSManagedObject *,NSError **);
MINE_CD_INTERNAL NSDictionary *MineCDDecodedValues(NSEntityDescription *,NSDictionary *,NSError **);
MINE_CD_INTERNAL NSDictionary *MineCDModelDescriptor(NSManagedObjectModel *);
MINE_CD_INTERNAL NSManagedObjectModel *MineCDModelFromDescriptor(NSDictionary *);
MINE_CD_INTERNAL BOOL MineCDValidateAttributes(NSEntityDescription *, NSDictionary *, NSManagedObject *, NSError **);
