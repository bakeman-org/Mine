/* SPDX-License-Identifier: MIT -- object graph undo/redo with real in-memory/SQLite stores. */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#include <stdio.h>
#include <unistd.h>
static NSUInteger checks;
#define VERIFY(condition) do{++checks;CHECK(condition);}while(0)
@interface Record:NSManagedObject
@property(copy) NSString *name;
@property long long rank;
@property(retain) Record *parent;
@property(retain) NSSet *children;
@end
@implementation Record
@dynamic name,rank,parent,children;
@end
@interface Events:NSObject
@property NSUInteger changes;
@end
@implementation Events
- (void)changed:(NSNotification *)note {(void)note;++_changes;}
@end
@interface Counter:NSObject
@property NSInteger value;
@end
@implementation Counter
- (void)setBoxed:(NSNumber *)number {self.value=number.integerValue;}
@end
static NSManagedObjectModel *model(void) {
    NSAttributeDescription *name=[NSAttributeDescription new],*rank=[NSAttributeDescription new];name.name=@"name";name.attributeType=NSStringAttributeType;name.optional=YES;rank.name=@"rank";rank.attributeType=NSInteger64AttributeType;rank.defaultValue=@0;rank.optional=YES;
    NSEntityDescription *entity=[NSEntityDescription new];entity.name=@"Record";entity.managedObjectClassName=@"Record";
    NSRelationshipDescription *parent=[NSRelationshipDescription new],*children=[NSRelationshipDescription new];parent.name=@"parent";parent.destinationEntity=entity;parent.maxCount=1;parent.minCount=0;parent.optional=YES;parent.deleteRule=NSNullifyDeleteRule;children.name=@"children";children.destinationEntity=entity;children.maxCount=0;children.minCount=0;children.optional=YES;children.deleteRule=NSCascadeDeleteRule;parent.inverseRelationship=children;children.inverseRelationship=parent;
    entity.properties=@[name,rank,parent,children];NSManagedObjectModel *model=[NSManagedObjectModel new];model.entities=@[entity];[name release];[rank release];[parent release];[children release];[entity release];return[model autorelease];
}
static NSManagedObjectContext *context(NSPersistentStoreCoordinator *coordinator) {NSManagedObjectContext *context=[[[NSManagedObjectContext alloc]init]autorelease];context.persistentStoreCoordinator=coordinator;return context;}
static Record *insert(NSManagedObjectContext *context,NSString *name) {Record *record=(id)[NSEntityDescription insertNewObjectForEntityForName:@"Record" inManagedObjectContext:context];record.name=name;return record;}
static void save(NSManagedObjectContext *context) {NSError *error=nil;VERIFY([context save:&error]);VERIFY(!error);}
static void begin(NSManagedObjectContext *context) {[context.undoManager beginUndoGrouping];}
static void end(NSManagedObjectContext *context) {[context processPendingChanges];[context.undoManager endUndoGrouping];}
static void purge(NSManagedObjectContext *context) {[context processPendingChanges];[context.undoManager removeAllActions];}
static NSUInteger count(NSManagedObjectContext *context) {return[context countForFetchRequest:[NSFetchRequest fetchRequestWithEntityName:@"Record"]error:NULL];}
static Record *fresh(NSPersistentStoreCoordinator *coordinator,NSManagedObjectID *identity) {return(id)[context(coordinator)existingObjectWithID:identity error:NULL];}
static void graph(NSPersistentStoreCoordinator *coordinator) {
    NSManagedObjectContext *ctx=context(coordinator);VERIFY(!ctx.undoManager);
    Record *root=[insert(ctx,@"root")retain],*child=[insert(ctx,@"child")retain];child.parent=root;save(ctx);NSManagedObjectID *rootID=[root.objectID retain],*childID=[child.objectID retain];
    NSUndoManager *undo=[NSUndoManager new];undo.groupsByEvent=NO;ctx.undoManager=undo;VERIFY(ctx.undoManager==undo);
    Events *events=[Events new];[NSNotificationCenter.defaultCenter addObserver:events selector:@selector(changed:) name:NSManagedObjectContextObjectsDidChangeNotification object:ctx];
    begin(ctx);root.name=@"changed";root.rank=23;end(ctx);NSUInteger before=events.changes;VERIFY(undo.canUndo&&ctx.hasChanges);
    [ctx undo];VERIFY([root.name isEqual:@"root"]&&root.rank==0&&!ctx.hasChanges&&undo.canRedo);VERIFY(events.changes>before);
    [ctx redo];VERIFY([root.name isEqual:@"changed"]&&root.rank==23&&ctx.hasChanges);save(ctx);
    [ctx undo];VERIFY([root.name isEqual:@"root"]&&ctx.hasChanges);save(ctx);VERIFY([fresh(coordinator,rootID).name isEqual:@"root"]);
    [ctx redo];save(ctx);VERIFY([fresh(coordinator,rootID).name isEqual:@"changed"]);purge(ctx);
    /* Temporary-to-permanent IDs never appear in the snapshots: edges own objects. */
    begin(ctx);Record *added=[insert(ctx,@"added")retain];added.parent=root;end(ctx);save(ctx);NSManagedObjectID *addedID=[added.objectID retain];VERIFY(root.children.count==2);
    [ctx undo];VERIFY(added.isDeleted&&root.children.count==1&&child.parent==root);save(ctx);VERIFY(added.managedObjectContext==nil&&count(context(coordinator))==2);
    [ctx redo];VERIFY(added.isInserted&&added.objectID==addedID&&root.children.count==2&&added.parent==root);save(ctx);VERIFY([fresh(coordinator,addedID).name isEqual:@"added"]);purge(ctx);
    /* Delete/undo works before a save and after a real row has been removed. */
    begin(ctx);[ctx deleteObject:child];end(ctx);VERIFY(child.isDeleted&&root.children.count==1);
    [ctx undo];VERIFY(!child.isDeleted&&child.parent==root&&root.children.count==2&&!ctx.hasChanges);
    [ctx redo];save(ctx);VERIFY(child.managedObjectContext==nil&&count(context(coordinator))==2);
    [ctx undo];VERIFY(child.isInserted&&child.objectID==childID&&child.parent==root);save(ctx);VERIFY(fresh(coordinator,childID).parent.objectID!=nil);purge(ctx);
    /* One cascade operation is one batch; all lifetimes return before edges. */
    begin(ctx);[ctx deleteObject:root];end(ctx);VERIFY(root.isDeleted&&child.isDeleted&&added.isDeleted&&ctx.deletedObjects.count==3);
    [ctx undo];VERIFY(!root.isDeleted&&!child.isDeleted&&!added.isDeleted&&root.children.count==2&&child.parent==root&&added.parent==root&&!ctx.hasChanges);
    [ctx redo];save(ctx);VERIFY(root.managedObjectContext==nil&&child.managedObjectContext==nil&&added.managedObjectContext==nil&&count(context(coordinator))==0);
    [ctx undo];VERIFY(ctx.insertedObjects.count==3&&root.objectID==rootID&&child.objectID==childID&&added.objectID==addedID);save(ctx);VERIFY(count(context(coordinator))==3&&fresh(coordinator,rootID).children.count==2);purge(ctx);
    /* Changed fields are journaled separately from unregistered unrelated edits. */
    [undo disableUndoRegistration];root.rank=99;[undo enableUndoRegistration];[ctx processPendingChanges];VERIFY(!undo.canUndo);save(ctx);
    begin(ctx);root.rank=100;[undo disableUndoRegistration];root.name=@"untracked";[undo enableUndoRegistration];end(ctx);[ctx undo];VERIFY(root.rank==99&&[root.name isEqual:@"untracked"]);save(ctx);purge(ctx);
    begin(ctx);root.rank=101;[ctx processPendingChanges];root.rank=102;[ctx processPendingChanges];end(ctx);[ctx undo];VERIFY(root.rank==99);[ctx redo];VERIFY(root.rank==102);save(ctx);purge(ctx);
    begin(ctx);root.rank=500;root.rank=102;end(ctx);VERIFY(!undo.canUndo); // A coalesced no-op does not leave an undo action.
    /* Store conflicts remain conflicts after undo; external writes are preserved. */
    begin(ctx);root.name=@"local";end(ctx);save(ctx);Record *external=fresh(coordinator,rootID);external.name=@"external";save(external.managedObjectContext);
    [ctx undo];NSError *error=nil;VERIFY(![ctx save:&error]&&error.code==NSPersistentStoreSaveConflictsError);VERIFY([fresh(coordinator,rootID).name isEqual:@"external"]);[ctx rollback];VERIFY(!undo.canUndo&&!undo.canRedo&&[root.name isEqual:@"local"]); // rollback uses the local committed snapshot.
    /* Reset removes only this context's targets from a manager shared with UI. */
    Counter *counter=[Counter new];counter.value=7;[undo beginUndoGrouping];[undo registerUndoWithTarget:counter selector:@selector(setBoxed:) object:@3];[undo endUndoGrouping];
    begin(ctx);root.rank=103;end(ctx);[ctx reset];VERIFY(root.managedObjectContext==nil&&undo.canUndo);[undo undo];VERIFY(counter.value==3&&!undo.canUndo);[counter release];
    [NSNotificationCenter.defaultCenter removeObserver:events];[events release];ctx.undoManager=nil;[undo release];[rootID release];[childID release];[addedID release];[root release];[child release];[added release];
}
extern id objc_storeWeak(id *,id);extern id objc_loadWeakRetained(id *);extern void objc_destroyWeak(id *);
static BOOL alive(id *slot) {id value=objc_loadWeakRetained(slot);BOOL result=value!=nil;[value release];return result;}
static void lifetime(NSPersistentStoreCoordinator *coordinator) {
    NSManagedObjectContext *ctx=[NSManagedObjectContext new];ctx.persistentStoreCoordinator=coordinator;NSUndoManager *undo=[NSUndoManager new];undo.groupsByEvent=NO;ctx.undoManager=undo;id slot=nil;
    @autoreleasepool {begin(ctx);Record *object=insert(ctx,@"history-owner");save(ctx);objc_storeWeak(&slot,object);end(ctx);}
    VERIFY(alive(&slot));@autoreleasepool{[ctx reset];}VERIFY(!alive(&slot));VERIFY(!undo.canUndo&&!undo.canRedo);objc_destroyWeak(&slot);ctx.undoManager=nil;[undo release];[ctx release];
}
static void privateQueue(NSPersistentStoreCoordinator *coordinator) {
    NSManagedObjectContext *ctx=[[NSManagedObjectContext alloc]initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    [ctx performBlockAndWait:^{
        ctx.persistentStoreCoordinator=coordinator;NSUndoManager *undo=[NSUndoManager new];undo.groupsByEvent=NO;ctx.undoManager=undo;
        begin(ctx);Record *object=[insert(ctx,@"private-queue")retain];end(ctx);save(ctx);NSManagedObjectID *identity=[object.objectID retain];
        [ctx undo];save(ctx);VERIFY(object.managedObjectContext==nil);[ctx redo];save(ctx);VERIFY(object.objectID==identity&&[fresh(coordinator,identity).name isEqual:@"private-queue"]);
        [ctx reset];VERIFY(!undo.canUndo&&!undo.canRedo);ctx.undoManager=nil;[undo release];[identity release];[object release];
    }];
    [ctx release];
}
static void deniedDelete(void) {
    NSManagedObjectModel *description=model();NSEntityDescription *entity=description.entities[0];((NSRelationshipDescription *)entity.relationshipsByName[@"children"]).deleteRule=NSDenyDeleteRule;
    NSPersistentStoreCoordinator *coordinator=[[[NSPersistentStoreCoordinator alloc]initWithManagedObjectModel:description]autorelease];VERIFY([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL]);
    NSManagedObjectContext *ctx=context(coordinator);Record *root=insert(ctx,@"deny"),*child=insert(ctx,@"denied-child");child.parent=root;save(ctx);NSUndoManager *undo=[NSUndoManager new];undo.groupsByEvent=NO;ctx.undoManager=undo;
    begin(ctx);[ctx deleteObject:root];end(ctx);NSError *error=nil;VERIFY(![ctx save:&error]&&error.code==NSValidationRelationshipDeniedDeleteError);VERIFY(count(context(coordinator))==2&&!child.isDeleted&&child.parent==root);
    [ctx undo];VERIFY(!root.isDeleted&&!ctx.hasChanges&&child.parent==root);ctx.undoManager=nil;[undo release];
}
static void rejectedLifetimes(NSPersistentStoreCoordinator *coordinator) {
    NSManagedObjectContext *ctx=context(coordinator);BOOL invalid=NO;
    id wrong=[NSObject new];@try{ctx.undoManager=wrong;}@catch(NSException *exception){invalid=[exception.name isEqual:NSInvalidArgumentException];}@finally{[wrong release];}VERIFY(invalid&&!ctx.undoManager);
    NSUndoManager *undo=[NSUndoManager new];undo.groupsByEvent=NO;ctx.undoManager=undo;
    begin(ctx);Record *object=[insert(ctx,@"foreign-lifetime")retain];end(ctx);save(ctx);purge(ctx);begin(ctx);[ctx deleteObject:object];end(ctx);save(ctx);
    NSManagedObjectContext *other=context(coordinator);[other insertObject:object];VERIFY(object.managedObjectContext==other);
    BOOL rejected=NO;@try{[ctx undo];}@catch(NSException *exception){rejected=[exception.name isEqual:NSInvalidArgumentException];}VERIFY(rejected&&object.managedObjectContext==other&&[object.name isEqual:@"foreign-lifetime"]);
    [other reset];[ctx reset];BOOL permanent=NO;@try{[ctx insertObject:object];}@catch(NSException *exception){permanent=[exception.name isEqual:NSInvalidArgumentException];}VERIFY(permanent&&ctx.insertedObjects.count==0);ctx.undoManager=nil;[undo release];[object release];
}
static void automaticGroup(NSPersistentStoreCoordinator *coordinator) {
    NSManagedObjectContext *ctx=context(coordinator);NSUndoManager *undo=[NSUndoManager new];ctx.undoManager=undo;Record *object=[insert(ctx,@"automatic-event")retain];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
    VERIFY(undo.groupingLevel==0&&undo.canUndo);[ctx undo];VERIFY(object.managedObjectContext==nil&&undo.canRedo);[ctx reset];ctx.undoManager=nil;[undo release];[object release];
}
static void unsupportedConfigurations(NSPersistentStoreCoordinator *coordinator) {
    NSUndoManager *undo=[NSUndoManager new];NSManagedObjectContext *setup=[NSManagedObjectContext new];setup.undoManager=undo;setup.persistentStoreCoordinator=coordinator;VERIFY(setup.undoManager==undo);setup.undoManager=nil;[setup release];[undo release];
    NSManagedObjectContext *queue=[[NSManagedObjectContext alloc]initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    [queue performBlockAndWait:^{
        queue.persistentStoreCoordinator=coordinator;NSUndoManager *manager=[NSUndoManager new];queue.undoManager=manager;
        Record *detached=[[Record alloc]initWithEntity:coordinator.managedObjectModel.entities[0] insertIntoManagedObjectContext:nil];BOOL rejected=NO;
        @try{[queue insertObject:detached];}@catch(NSException *exception){rejected=[exception.name isEqual:NSInvalidArgumentException];}
        VERIFY(rejected&&!detached.managedObjectContext&&queue.insertedObjects.count==0);[detached release];queue.undoManager=nil;[manager release];
    }];[queue release];

}
int main(int argc,char **argv) {@autoreleasepool {@try {
    NSPersistentStoreCoordinator *coordinator=[[[NSPersistentStoreCoordinator alloc]initWithManagedObjectModel:model()]autorelease];NSString *type=argc>1?NSSQLiteStoreType:NSInMemoryStoreType;NSURL *url=argc>1?[NSURL fileURLWithPath:[NSString stringWithUTF8String:argv[1]]]:nil;NSError *error=nil;VERIFY([coordinator addPersistentStoreWithType:type configuration:nil URL:url options:nil error:&error]);VERIFY(!error);
    graph(coordinator);lifetime(coordinator);privateQueue(coordinator);deniedDelete();rejectedLifetimes(coordinator);automaticGroup(coordinator);unsupportedConfigurations(coordinator);printf("coredata-undo: %lu checks; attributes inverse graph insertion deletion cascade, save redo reset ownership and conflicts (%s)\n",(unsigned long)checks,type.UTF8String);
} @catch(NSException *exception){fprintf(stderr,"coredata-undo exception: %s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 2;}return 0;}}
