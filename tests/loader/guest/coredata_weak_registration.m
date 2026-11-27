/* SPDX-License-Identifier: MIT -- same public API lifecycle fixture for Mine and native macOS. */
#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#include <stdio.h>
extern id objc_storeWeak(id *, id);
extern id objc_loadWeakRetained(id *);
extern void objc_destroyWeak(id *);
static unsigned checks,failures,deallocs;
#define CHECK(v,label) do {++checks;if(!(v)){++failures;fprintf(stderr,"FAIL %s\n",label);}}while(0)
@interface WeakRecord : NSManagedObject
@end
@implementation WeakRecord
- (void)dealloc {++deallocs;[super dealloc];}
@end
static BOOL alive(id *slot) {
    id object=objc_loadWeakRetained(slot);BOOL result=object!=nil;[object release];return result;
}
static BOOL emptyRegistry(NSManagedObjectContext *context) {
    @autoreleasepool {return context.registeredObjects.count==0;}
}
static NSManagedObjectContext *newContext(NSPersistentStoreCoordinator *coordinator) {
    NSManagedObjectContext *context=[[NSManagedObjectContext alloc]initWithConcurrencyType:NSConfinementConcurrencyType];
    context.persistentStoreCoordinator=coordinator;
    /* Undo history is an independent strong owner; isolate registration semantics. */
    context.undoManager=nil;return context;
}
static NSManagedObject *insert(NSManagedObjectContext *context) {
    return [NSEntityDescription insertNewObjectForEntityForName:@"WeakRecord" inManagedObjectContext:context];
}
int main(void) {
    @autoreleasepool {
        NSAttributeDescription *attribute=[NSAttributeDescription new];
        attribute.name=@"word";attribute.attributeType=NSStringAttributeType;
        attribute.optional=NO;attribute.defaultValue=@"default";
        NSEntityDescription *entity=[NSEntityDescription new];
        entity.name=@"WeakRecord";entity.managedObjectClassName=@"WeakRecord";entity.properties=@[attribute];
        NSManagedObjectModel *model=[NSManagedObjectModel new];model.entities=@[entity];
        NSPersistentStoreCoordinator *coordinator=[[NSPersistentStoreCoordinator alloc]initWithManagedObjectModel:model];
        NSError *error=nil;
        CHECK([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:&error]!=nil,"real in-memory store");
        CHECK(error==nil,"store error absent");
        NSManagedObjectContext *context=newContext(coordinator);
        BOOL option=[context respondsToSelector:@selector(retainsRegisteredObjects)] &&
                    [context respondsToSelector:@selector(setRetainsRegisteredObjects:)];
        CHECK(option,"retainsRegisteredObjects is implemented");
        if(option)CHECK(context.retainsRegisteredObjects==NO,"weak registration is the default");
        id weak=nil;NSManagedObjectID *identifier=nil;
        @autoreleasepool {
            NSManagedObject *object=insert(context);[object setValue:@"saved" forKey:@"word"];
            objc_storeWeak(&weak,object);
            CHECK([context save:&error],"save initial object");CHECK(error==nil,"save error absent");
            identifier=[object.objectID retain];CHECK(!identifier.isTemporaryID,"permanent ID after save");
            [context processPendingChanges];
        }
        BOOL cleanSavedAlive=alive(&weak);
        CHECK(!cleanSavedAlive,"saved clean object is not retained by default registry");
        CHECK(emptyRegistry(context),"dead object unregisters");
        @autoreleasepool {[context reset];}
        CHECK(!alive(&weak),"reset releases any old strong-registry negative control");
        @autoreleasepool {
            NSManagedObject *object=[context existingObjectWithID:identifier error:&error];
            CHECK(object!=nil && [[object valueForKey:@"word"]isEqual:@"saved"],"refetch real committed row");
            objc_storeWeak(&weak,object);[context processPendingChanges];
        }
        CHECK(!alive(&weak),"clean refetch has weak registration");
        CHECK(emptyRegistry(context),"clean refetch unregisters after release");
        @autoreleasepool {[context reset];}

        @autoreleasepool {
            NSManagedObject *object=insert(context);objc_storeWeak(&weak,object);[context processPendingChanges];
        }
        CHECK(alive(&weak),"unsaved insertion remains strongly owned by change set");
        CHECK(context.hasChanges,"insertion has changes");
        @autoreleasepool {[context rollback];[context processPendingChanges];}
        CHECK(!alive(&weak),"rolled-back insertion releases");
        CHECK(emptyRegistry(context),"rolled-back insertion is unregistered");

        @autoreleasepool {
            NSManagedObject *object=[context existingObjectWithID:identifier error:&error];
            [object setValue:@"dirty" forKey:@"word"];objc_storeWeak(&weak,object);[context processPendingChanges];
        }
        CHECK(alive(&weak),"unsaved update remains strongly owned by change set");
        CHECK(context.hasChanges,"update has changes");
        @autoreleasepool {[context rollback];[context processPendingChanges];}
        CHECK(!alive(&weak),"rolled-back clean update releases");
        CHECK(emptyRegistry(context),"rolled-back update no longer pinned");
        @autoreleasepool {
            NSManagedObject *object=[context existingObjectWithID:identifier error:&error];
            CHECK([[object valueForKey:@"word"]isEqual:@"saved"],"rollback preserved store snapshot");
            [context processPendingChanges];
        }

        if(option) {
            context.retainsRegisteredObjects=YES;
            CHECK(context.retainsRegisteredObjects,"explicit retention enabled");
            @autoreleasepool {
                NSManagedObject *object=[context existingObjectWithID:identifier error:&error];
                objc_storeWeak(&weak,object);[context processPendingChanges];
            }
            CHECK(alive(&weak),"explicit retain option keeps clean object");
            @autoreleasepool {context.retainsRegisteredObjects=NO;}
            CHECK(!alive(&weak),"turning retain option off releases clean object");
            CHECK(emptyRegistry(context),"turning retain option off unregisters dead object");
        }
        @autoreleasepool {
            NSManagedObject *object=[context existingObjectWithID:identifier error:&error];
            objc_storeWeak(&weak,object);[context deleteObject:object];[context processPendingChanges];
        }
        CHECK(alive(&weak),"pending deletion remains strongly owned");
        @autoreleasepool {CHECK([context save:&error],"commit deletion");[context processPendingChanges];}
        CHECK(!alive(&weak),"committed deletion releases object");
        CHECK(emptyRegistry(context),"committed deletion unregisters");
        @autoreleasepool {
            error=nil;CHECK([context existingObjectWithID:identifier error:&error]==nil,"deleted row is absent");
        }
        [identifier release];

        if(option) {
            NSManagedObjectContext *other=newContext(coordinator);other.retainsRegisteredObjects=YES;
            @autoreleasepool {
                NSManagedObject *object=insert(other);objc_storeWeak(&weak,object);
                error=nil;CHECK([other save:&error],"save retained object");[other processPendingChanges];
            }
            CHECK(alive(&weak),"retained object remains before context deallocation");
            [other release];
            CHECK(!alive(&weak),"context deallocation breaks pins without a cycle");
        }
        unsigned before=deallocs;
        for(unsigned i=0;i<64;i++) {
            @autoreleasepool {
                NSManagedObject *object=insert(context);objc_storeWeak(&weak,object);error=nil;
                CHECK([context save:&error],"repeated save");[context processPendingChanges];
            }
            CHECK(!alive(&weak),"repeated saved objects deallocate");
        }
        CHECK(emptyRegistry(context),"repeated release prunes registry");
        CHECK(deallocs>=before+64,"real managed-object dealloc callbacks");
        objc_destroyWeak(&weak);
        [context release];[coordinator release];[model release];[entity release];[attribute release];
        printf("{\"checks\":%u,\"failures\":%u,\"deallocs\":%u,\"clean_saved_alive\":%s,\"option\":%s}\n",
               checks,failures,deallocs,cleanSavedAlive?"true":"false",option?"true":"false");
    }
    return failures?1:0;
}
