/* SPDX-License-Identifier: MIT -- public Core Data API semantic fixture. */
#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#include <pthread.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>
#define CHECK(x) do {if(!(x)){fprintf(stderr,"coredata-memory:%d: %s\n",__LINE__,#x);abort();}}while(0)
static NSManagedObjectModel *makeModel(void) {
    NSAttributeDescription *title=[NSAttributeDescription new];title.name=@"title";title.attributeType=NSStringAttributeType;title.optional=NO;
    NSAttributeDescription *count=[NSAttributeDescription new];count.name=@"count";count.attributeType=NSInteger16AttributeType;count.defaultValue=@1;count.optional=NO;
    NSAttributeDescription *note=[NSAttributeDescription new];note.name=@"note";note.attributeType=NSStringAttributeType;note.optional=YES;
    NSEntityDescription *entity=[NSEntityDescription new];entity.name=@"Record";entity.managedObjectClassName=@"NSManagedObject";entity.properties=@[title,count,note];
    NSManagedObjectModel *model=[NSManagedObjectModel new];model.entities=@[entity];
    [title release];[count release];[note release];[entity release];return [model autorelease];
}
static NSManagedObjectContext *makeContext(NSPersistentStoreCoordinator *coordinator) {
    NSManagedObjectContext *context=[NSManagedObjectContext new];context.persistentStoreCoordinator=coordinator;return [context autorelease];
}
static NSFetchRequest *allRecords(void) {return [NSFetchRequest fetchRequestWithEntityName:@"Record"];}
static NSManagedObject *insert(NSManagedObjectContext *context,NSString *title,NSInteger count) {
    NSManagedObject *object=[NSEntityDescription insertNewObjectForEntityForName:@"Record" inManagedObjectContext:context];
    [object setValue:title forKey:@"title"];[object setValue:[NSNumber numberWithInteger:count] forKey:@"count"];return object;
}
@interface Observer : NSObject { @public NSUInteger changed,saved;NSSet *lastInserted,*lastUpdated,*lastDeleted; }
- (void)changed:(NSNotification *)note;
- (void)saved:(NSNotification *)note;
@end
@implementation Observer
- (void)changed:(NSNotification *)note {(void)note;++changed;}
- (void)saved:(NSNotification *)note {
    ++saved;[lastInserted release];[lastUpdated release];[lastDeleted release];
    lastInserted=[[note.userInfo objectForKey:NSInsertedObjectsKey] retain];lastUpdated=[[note.userInfo objectForKey:NSUpdatedObjectsKey] retain];lastDeleted=[[note.userInfo objectForKey:NSDeletedObjectsKey] retain];
}
- (void)dealloc {[lastInserted release];[lastUpdated release];[lastDeleted release];[super dealloc];}
@end
@interface ValidatedRecord : NSManagedObject {NSUInteger _marker;}
@end
@implementation ValidatedRecord
- (instancetype)initWithEntity:(NSEntityDescription *)entity insertIntoManagedObjectContext:(NSManagedObjectContext *)context {
    if((self=[super initWithEntity:entity insertIntoManagedObjectContext:context]))_marker=0x5a18;
    return self;
}
- (BOOL)validateForInsert:(NSError **)error {
    CHECK(_marker==0x5a18);
    if(![super validateForInsert:error])return NO;
    if([[self valueForKey:@"title"] hasPrefix:@"forbidden"]) {
        if(error)*error=[NSError errorWithDomain:@"MineValidation" code:7 userInfo:nil];
        return NO;
    }
    return YES;
}
@end
static void subclassValidation(void) {
    NSManagedObjectModel *model=makeModel();NSEntityDescription *entity=[model.entities objectAtIndex:0];entity.managedObjectClassName=@"ValidatedRecord";
    NSPersistentStoreCoordinator *coordinator=[[[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model] autorelease];
    CHECK([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL]);
    NSManagedObjectContext *context=makeContext(coordinator);NSManagedObject *object=insert(context,@"forbidden record",1);CHECK([object isKindOfClass:ValidatedRecord.class]);
    NSError *error=nil;CHECK(![context save:&error] && [error.domain isEqualToString:@"MineValidation"] && error.code==7);
    CHECK([makeContext(coordinator) countForFetchRequest:allRecords() error:NULL]==0);
    [object setValue:@"allowed record" forKey:@"title"];CHECK([context save:&error]);
    NSManagedObject *loaded=[makeContext(coordinator) existingObjectWithID:object.objectID error:NULL];CHECK([loaded isKindOfClass:ValidatedRecord.class] && [[loaded valueForKey:@"title"] isEqualToString:@"allowed record"]);
}
static void lifetime(void) {
    NSManagedObjectID *kept;NSString *uri;
    @autoreleasepool {
        NSPersistentStoreCoordinator *coordinator=[[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:makeModel()];
        CHECK([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL]);
        NSManagedObjectContext *context=[NSManagedObjectContext new];context.persistentStoreCoordinator=coordinator;
        NSManagedObject *object=insert(context,@"lifetime",1);CHECK([context save:NULL]);
        kept=[object.objectID retain];uri=[[kept URIRepresentation].absoluteString copy];
        [context release];[coordinator release];
    }
    CHECK(!kept.isTemporaryID && kept.persistentStore==nil);
    CHECK([[[kept URIRepresentation] absoluteString] isEqualToString:uri]);
    [uri release];[kept release];
}
typedef struct {NSPersistentStoreCoordinator *coordinator;unsigned number;} Worker;
static void *parallelInsert(void *raw) {
    Worker *worker=raw;
    @autoreleasepool {
        NSManagedObjectContext *context=makeContext(worker->coordinator);
        for(unsigned i=0;i<10;++i)insert(context,[NSString stringWithFormat:@"worker-%u-%u",worker->number,i],(NSInteger)i);
        CHECK([context save:NULL]);CHECK(!context.hasChanges);
    }
    return NULL;
}
static void parallel(void) {
    NSPersistentStoreCoordinator *coordinator=[[[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:makeModel()] autorelease];
    CHECK([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL]);
    Worker inputs[4];pthread_t workers[4];
    for(unsigned i=0;i<4;++i){inputs[i]=(Worker){coordinator,i};CHECK(!pthread_create(&workers[i],NULL,parallelInsert,&inputs[i]));}
    for(unsigned i=0;i<4;++i)CHECK(!pthread_join(workers[i],NULL));
    NSManagedObjectContext *reader=makeContext(coordinator);NSArray *rows=[reader executeFetchRequest:allRecords() error:NULL];CHECK(rows.count==40);
    NSMutableSet *titles=[NSMutableSet set],*identities=[NSMutableSet set];
    for(NSManagedObject *object in rows){[titles addObject:[object valueForKey:@"title"]];[identities addObject:object.objectID];CHECK([[object valueForKey:@"count"] integerValue]>=0 && [[object valueForKey:@"count"] integerValue]<10);}
    CHECK(titles.count==40 && identities.count==40);
}

static BOOL rejectsQueueAccess(void (^block)(void)) {
    @try { block(); }
    @catch (NSException *exception) { return [exception.name isEqualToString:NSInvalidArgumentException]; }
    return NO;
}
typedef struct { NSManagedObjectContext *context;BOOL rejected; } InitialConfigWorker;
static void *foreignInitialConfiguration(void *raw) {
    InitialConfigWorker *worker=raw;
    @autoreleasepool { worker->rejected=rejectsQueueAccess(^{worker->context.mergePolicy=NSErrorMergePolicy;}); }
    return NULL;
}
static void initialPrivateConfiguration(void) {
    NSPersistentStoreCoordinator *coordinator=[[[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:makeModel()] autorelease];
    CHECK([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL]);
    NSManagedObjectContext *context=[[[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType] autorelease];
    context.persistentStoreCoordinator=coordinator;
    context.mergePolicy=NSRollbackMergePolicy;
    NSUndoManager *undo=[[[NSUndoManager alloc] init] autorelease];
    context.undoManager=undo;
    context.retainsRegisteredObjects=YES;
    context.automaticallyMergesChangesFromParent=NO;
    CHECK(context.persistentStoreCoordinator==coordinator&&context.parentContext==nil);
    CHECK(context.undoManager==undo&&context.mergePolicy==NSRollbackMergePolicy&&context.retainsRegisteredObjects);
    // Another thread cannot borrow the creator's initial configuration right.
    InitialConfigWorker worker={context,NO};pthread_t thread;
    CHECK(!pthread_create(&thread,NULL,foreignInitialConfiguration,&worker));
    CHECK(!pthread_join(thread,NULL)&&worker.rejected);
    context.undoManager=nil;
    CHECK(context.undoManager==nil);
    [context performBlockAndWait:^{
        CHECK(!context.hasChanges);
        NSManagedObject *object=insert(context,@"private initial setup",7);
        CHECK(object.managedObjectContext==context);
        CHECK([context save:NULL]);
        CHECK([context countForFetchRequest:allRecords() error:NULL]==1);
        CHECK([[object valueForKey:@"count"] integerValue]==7);
        context.retainsRegisteredObjects=NO;
        context.mergePolicy=NSErrorMergePolicy;
        CHECK(!context.retainsRegisteredObjects&&context.mergePolicy==NSErrorMergePolicy);
    }];
    // Even an idempotent configuration call on the original creator is now an
    // off-queue operation. Fetch, save, and object access keep the same contract.
    CHECK(rejectsQueueAccess(^{context.persistentStoreCoordinator=coordinator;}));
    CHECK(rejectsQueueAccess(^{context.mergePolicy=NSErrorMergePolicy;}));
    CHECK(rejectsQueueAccess(^{(void)context.undoManager;}));
    CHECK(rejectsQueueAccess(^{(void)context.hasChanges;}));
    CHECK(rejectsQueueAccess(^{(void)[context executeFetchRequest:allRecords() error:NULL];}));
    CHECK(rejectsQueueAccess(^{(void)[context save:NULL];}));

    NSManagedObjectContext *parent=[[[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType] autorelease];
    parent.persistentStoreCoordinator=coordinator;
    NSManagedObjectContext *child=[[[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType] autorelease];
    child.parentContext=parent;
    CHECK(child.parentContext==parent&&child.persistentStoreCoordinator==coordinator);
    [child performBlockAndWait:^{CHECK(!child.hasChanges);CHECK(child.parentContext==parent);}];
    CHECK(rejectsQueueAccess(^{child.parentContext=parent;}));

    // Submission closes configuration synchronously, before waiting for the
    // first block. The held block gives a deterministic check without polling.
    NSManagedObjectContext *submitted=[[[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType] autorelease];
    submitted.persistentStoreCoordinator=coordinator;
    dispatch_semaphore_t release=dispatch_semaphore_create(0);
    [submitted performBlock:^{dispatch_semaphore_wait(release,DISPATCH_TIME_FOREVER);}];
    CHECK(rejectsQueueAccess(^{submitted.retainsRegisteredObjects=YES;}));
    dispatch_semaphore_signal(release);
    [submitted performBlockAndWait:^{CHECK(!submitted.hasChanges);}];
    dispatch_release(release);

    // A managed graph entry does not gain initial-configuration permission.
    NSManagedObjectContext *accessed=[[[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType] autorelease];
    CHECK(rejectsQueueAccess(^{(void)accessed.hasChanges;}));
    CHECK(rejectsQueueAccess(^{accessed.persistentStoreCoordinator=coordinator;}));
    puts("coredata-initial-config:creator PSC parent undo merge retains; foreign/after-submit/graph access guarded");
}


@interface FaultRecord : NSManagedObject
@property(copy) NSString *title;
@property short count;
@property(retain) FaultRecord *friend;
@end
static NSUInteger faultFetchCallbacks;
@implementation FaultRecord
@dynamic title,count,friend;
- (void)awakeFromFetch { ++faultFetchCallbacks; }
@end
static BOOL inaccessibleException(void (^block)(void)) {
    @try { block(); }
    @catch(NSException *exception){return [exception.name isEqualToString:@"NSObjectInaccessibleException"];}
    return NO;
}
typedef struct {FaultRecord *object;BOOL rejected;} FaultReadWorker;
static void *foreignFaultRead(void *raw) {
    FaultReadWorker *worker=raw;
    @autoreleasepool {worker->rejected=rejectsQueueAccess(^{(void)worker->object.title;});}
    return NULL;
}
static void inaccessibleFaultLifecycle(void) {
    NSManagedObjectModel *model=makeModel();NSEntityDescription *entity=model.entities.firstObject;
    entity.managedObjectClassName=@"FaultRecord";
    NSRelationshipDescription *relation=[NSRelationshipDescription new];relation.name=@"friend";
    relation.destinationEntity=entity;relation.optional=YES;relation.minCount=0;relation.maxCount=1;relation.deleteRule=NSNoActionDeleteRule;
    entity.properties=[entity.properties arrayByAddingObject:relation];[relation release];
    NSPersistentStoreCoordinator *coordinator=[[[NSPersistentStoreCoordinator alloc]initWithManagedObjectModel:model]autorelease];
    NSPersistentStore *store=[coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL];CHECK(store);
    NSManagedObjectContext *writer=makeContext(coordinator);
    FaultRecord *child=(id)insert(writer,@"persistent child",7),*parent=(id)insert(writer,@"parent",2);parent.friend=child;
    CHECK([writer save:NULL]);NSManagedObjectID *childID=child.objectID,*parentID=parent.objectID;
    NSManagedObjectContext *reader=makeContext(coordinator);
    CHECK(reader.shouldDeleteInaccessibleFaults);
    NSUInteger before=faultFetchCallbacks;
    FaultRecord *fault=(id)[reader objectWithID:childID];
    CHECK([fault isFault]&&!fault.isDeleted&&fault.objectID==childID&&[fault isKindOfClass:FaultRecord.class]);
    CHECK([reader objectWithID:childID]==fault&&faultFetchCallbacks==before);
    FaultReadWorker worker={fault,NO};pthread_t thread;CHECK(!pthread_create(&thread,NULL,foreignFaultRead,&worker));
    CHECK(!pthread_join(thread,NULL)&&worker.rejected&&[fault isFault]);
    CHECK(fault.count==7&&[fault.title isEqual:@"persistent child"]);
    CHECK(![fault isFault]&&faultFetchCallbacks==before+1);
    CHECK([reader existingObjectWithID:childID error:NULL]==fault);

    NSManagedObjectContext *reject=makeContext(coordinator);reject.shouldDeleteInaccessibleFaults=NO;
    FaultRecord *unavailable=(id)[reject objectWithID:childID];CHECK([unavailable isFault]);
    [writer deleteObject:child];CHECK([writer save:NULL]);
    CHECK(inaccessibleException(^{(void)unavailable.title;}));
    CHECK([unavailable isFault]&&!unavailable.isDeleted&&reject.deletedObjects.count==0&&!reject.hasChanges);
    NSError *error=nil;CHECK([reject existingObjectWithID:childID error:&error]==nil&&error!=nil);
    CHECK([unavailable isFault]);

    NSManagedObjectContext *discard=makeContext(coordinator);
    NSUndoManager *undo=[[[NSUndoManager alloc]init]autorelease];discard.undoManager=undo;
    FaultRecord *missing=(id)[discard objectWithID:childID];
    CHECK([missing isFault]); // objectWithID did not verify the missing row.
    CHECK(missing.count==0&&missing.title==nil&&! [missing isFault]&&missing.isDeleted);
    CHECK([discard.deletedObjects containsObject:missing]&&discard.hasChanges&&!undo.canUndo);
    CHECK([missing validateForInsert:NULL]&&[missing validateForUpdate:NULL]&&[missing validateForDelete:NULL]);
    CHECK([discard save:&error]);CHECK(discard.deletedObjects.count==0&&!discard.hasChanges);
    CHECK(missing.managedObjectContext==nil&&[missing isFault]);
    CHECK(inaccessibleException(^{(void)missing.title;}));

    NSManagedObjectContext *reset=makeContext(coordinator);FaultRecord *resetFault=(id)[reset objectWithID:childID];
    CHECK(resetFault.title==nil&&resetFault.isDeleted);[reset reset];
    CHECK(reset.deletedObjects.count==0&&resetFault.managedObjectContext==nil&&[resetFault isFault]);
    CHECK(inaccessibleException(^{(void)resetFault.title;}));

    NSManagedObjectContext *traversal=makeContext(coordinator);
    FaultRecord *source=(id)[traversal existingObjectWithID:parentID error:NULL];
    FaultRecord *destination=source.friend;CHECK(destination&&destination.isDeleted&&destination.title==nil&&destination.count==0);
    CHECK([traversal.deletedObjects containsObject:destination]);CHECK([traversal save:NULL]);
    CHECK(!traversal.hasChanges&&destination.managedObjectContext==nil);
    NSManagedObjectContext *strictTraversal=makeContext(coordinator);strictTraversal.shouldDeleteInaccessibleFaults=NO;
    source=(id)[strictTraversal existingObjectWithID:parentID error:NULL];
    CHECK(inaccessibleException(^{(void)source.friend;}));CHECK(strictTraversal.deletedObjects.count==0);

    NSManagedObjectContext *rolled=makeContext(coordinator);FaultRecord *rolledFault=(id)[rolled objectWithID:childID];
    CHECK(rolledFault.title==nil&&rolledFault.isDeleted);[rolled rollback];
    CHECK([rolledFault isFault]&&!rolledFault.isDeleted&&!rolled.hasChanges);
    rolled.shouldDeleteInaccessibleFaults=NO;CHECK(inaccessibleException(^{(void)rolledFault.title;}));

    // Losing the store is an invalidation/I/O boundary, not a missing row. It
    // must not be silently converted into a deleted object by the YES policy.
    NSManagedObjectContext *detached=makeContext(coordinator);FaultRecord *detachedFault=(id)[detached objectWithID:parentID];
    CHECK([coordinator removePersistentStore:store error:NULL]);
    CHECK(inaccessibleException(^{(void)detachedFault.title;}));
    CHECK([detachedFault isFault]&&!detachedFault.isDeleted&&detached.deletedObjects.count==0);
    puts("coredata-faults:ID uniquing lazy typed fulfillment foreign queue; missing NO exception YES deleted zero nil validation save reset; relationship traversal rollback store invalidation");
}

int main(int argc,char **argv) {
    CHECK(argc<=2);
    @autoreleasepool {
        @try {
            NSString *title=argc==2?[NSString stringWithUTF8String:argv[1]]:@"Mine record";
            NSManagedObjectModel *model=makeModel();CHECK(model.entities.count==1 && model.entitiesByName.count==1);
            CHECK([model.entitiesByName objectForKey:@"RECORD"]==nil);
            NSEntityDescription *entity=[model.entitiesByName objectForKey:@"Record"];
            CHECK(entity.attributesByName.count==3 && [entity.attributesByName objectForKey:@"count"]!=nil);
            NSPersistentStoreCoordinator *coordinator=[[[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model] autorelease];
            NSError *error=nil;CHECK(![coordinator addPersistentStoreWithType:@"UnsupportedFixtureStore" configuration:nil URL:nil options:nil error:&error]);
            CHECK(error.code==NSPersistentStoreInvalidTypeError && coordinator.persistentStores.count==0);
            error=nil;CHECK(![coordinator addPersistentStoreWithType:NSSQLiteStoreType configuration:nil URL:nil options:nil error:&error]);
            CHECK(error.code==NSPersistentStoreSaveError && coordinator.persistentStores.count==0);
            error=nil;
            NSPersistentStore *store=[coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error];CHECK(store && coordinator.persistentStores.count==1);
            CHECK([[store.metadata objectForKey:NSStoreUUIDKey] isEqualToString:store.identifier]);
            BOOL frozen=NO;@try{entity.name=@"Changed";}@catch(NSException *exception){frozen=[exception.name isEqualToString:NSInvalidArgumentException];}CHECK(frozen);
            NSManagedObjectContext *context=makeContext(coordinator);CHECK(context.undoManager==nil && !context.hasChanges);
            Observer *observer=[Observer new];[[NSNotificationCenter defaultCenter] addObserver:observer selector:@selector(changed:) name:NSManagedObjectContextObjectsDidChangeNotification object:context];[[NSNotificationCenter defaultCenter] addObserver:observer selector:@selector(saved:) name:NSManagedObjectContextDidSaveNotification object:context];
            NSManagedObject *first=[NSEntityDescription insertNewObjectForEntityForName:@"Record" inManagedObjectContext:context];[first retain];
            CHECK(first.isInserted && first.objectID.isTemporaryID && first.objectID.persistentStore==nil);
            CHECK([[first valueForKey:@"count"] integerValue]==1);
            BOOL unknown=NO;@try{(void)[first valueForKey:@"absentProperty"];}@catch(NSException *exception){unknown=[exception.name isEqualToString:NSUndefinedKeyException];}CHECK(unknown);
            NSManagedObject *atomicCandidate=insert(context,@"atomic candidate",10);
            NSManagedObjectID *temporary=[first.objectID retain];CHECK(![context save:&error]);
            CHECK(error.code==NSValidationMissingMandatoryPropertyError && [[error.userInfo objectForKey:NSValidationKeyErrorKey] isEqualToString:@"title"]);
            CHECK(context.insertedObjects.count==2 && first.objectID==temporary);
            NSManagedObjectContext *other=makeContext(coordinator);CHECK([other countForFetchRequest:allRecords() error:NULL]==0);
            [context deleteObject:atomicCandidate];CHECK(context.insertedObjects.count==1);
            [first setValue:title forKey:@"title"];[first setValue:@3 forKey:@"count"];CHECK([context save:&error]);
            CHECK(!first.isInserted && !first.objectID.isTemporaryID && temporary.isTemporaryID && first.objectID!=temporary && first.objectID.persistentStore==store);
            [temporary release];CHECK([context existingObjectWithID:first.objectID error:NULL]==first);
            CHECK(!context.hasChanges && observer->saved==1 && observer->lastInserted.count==1 && observer->changed>0);
            NSManagedObjectContext *verification=makeContext(coordinator);NSFetchRequest *byTitle=allRecords();byTitle.predicate=[NSPredicate predicateWithFormat:@"title == %@",title];
            NSArray *verified=[verification executeFetchRequest:byTitle error:NULL];CHECK(verified.count==1 && [[[verified objectAtIndex:0] valueForKey:@"title"] isEqualToString:title]);
            NSManagedObjectID *permanent=[first.objectID retain];NSString *uri=[permanent.URIRepresentation.absoluteString copy];
            CHECK([uri hasPrefix:@"x-coredata:"]);
            NSManagedObject *second=insert(context,@"beta",9);[second retain];
            NSFetchRequest *request=allRecords();request.predicate=[NSPredicate predicateWithFormat:@"count >= 3"];request.sortDescriptors=@[[NSSortDescriptor sortDescriptorWithKey:@"count" ascending:YES]];
            NSArray *rows=[context executeFetchRequest:request error:NULL];CHECK(rows.count==2 && [rows objectAtIndex:0]==first);
            request.fetchOffset=1;request.fetchLimit=1;rows=[context executeFetchRequest:request error:NULL];CHECK(rows.count==1 && [rows objectAtIndex:0]==second);CHECK([context save:&error]);
            [first setValue:@4 forKey:@"count"];CHECK(first.isUpdated && [[first.changedValues objectForKey:@"count"] integerValue]==4 && [[[first committedValuesForKeys:nil] objectForKey:@"count"] integerValue]==3);CHECK([context save:&error]);
            CHECK(observer->lastUpdated.count==1 && !context.hasChanges);
            NSManagedObject *cached=[other existingObjectWithID:permanent error:&error];[cached retain];CHECK(cached && cached!=first && [cached.objectID isEqual:first.objectID] && [[cached valueForKey:@"count"] integerValue]==4);
            [first setValue:@5 forKey:@"count"];CHECK([context save:&error]);
            [cached setValue:@6 forKey:@"count"];CHECK(![other save:&error] && error.code==NSPersistentStoreSaveConflictsError && other.hasChanges);
            NSArray *conflicts=[error.userInfo objectForKey:NSPersistentStoreSaveConflictsErrorKey];CHECK(conflicts.count==1);NSMergeConflict *conflict=[conflicts objectAtIndex:0];
            CHECK(conflict.sourceObject==cached && conflict.newVersionNumber>conflict.oldVersionNumber && [[conflict.objectSnapshot objectForKey:@"count"] integerValue]==6 && [[conflict.persistedSnapshot objectForKey:@"count"] integerValue]==5);
            [other rollback];CHECK(!other.hasChanges);[other reset];CHECK(cached.managedObjectContext==nil);
            NSManagedObject *reloaded=[other existingObjectWithID:permanent error:NULL];CHECK(reloaded && [[reloaded valueForKey:@"count"] integerValue]==5 && [reloaded.objectID.URIRepresentation.absoluteString isEqualToString:uri]);
            [context deleteObject:first];CHECK(first.isDeleted);[context rollback];CHECK(!first.isDeleted && [[first valueForKey:@"count"] integerValue]==5);
            NSManagedObject *unsaved=insert(context,@"never committed",2);[unsaved retain];[context rollback];CHECK(unsaved.managedObjectContext==nil && !context.hasChanges);[unsaved release];
            [first setValue:@32768 forKey:@"count"];CHECK(![context save:&error] && error.code==NSValidationNumberTooLargeError);[context rollback];CHECK([[first valueForKey:@"count"] integerValue]==5);
            [context deleteObject:second];CHECK([context save:&error] && second.managedObjectContext==nil && observer->lastDeleted.count==1);
            [other reset];CHECK([other countForFetchRequest:allRecords() error:NULL]==1);
            [[NSNotificationCenter defaultCenter] removeObserver:observer];[observer release];
            [cached release];[second release];[first release];[uri release];[permanent release];
            subclassValidation();lifetime();parallel();initialPrivateConfiguration();inaccessibleFaultLifecycle();
            puts("coredata-memory:model freeze defaults validation identity KVC fetch sort transaction conflict rollback delete weak-store concurrency passed");
        } @catch(NSException *exception) {
            fprintf(stderr,"coredata-memory exception: %s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 90;
        }
    }
    return 0;
}
