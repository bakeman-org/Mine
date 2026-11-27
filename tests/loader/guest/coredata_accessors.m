/* SPDX-License-Identifier: MIT -- real dynamic accessors, graph mutation, KVO and persistence. */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <CoreData/CoreData.h>
#include <math.h>
@interface TypedRecord:NSManagedObject
@property(copy) NSString *word;
@property long long score;
@property double weight;
@property(getter=isEnabled) BOOL enabled;
@property(retain) TypedRecord *parent;
@property(retain) NSSet *children;
- (void)addChildrenObject:(TypedRecord *)child;
- (void)removeChildrenObject:(TypedRecord *)child;
- (void)addChildren:(NSSet *)children;
- (void)removeChildren:(NSSet *)children;
- (long long)primitiveScore;
- (void)setPrimitiveScore:(long long)value;
@end
@implementation TypedRecord
@dynamic word,score,weight,enabled,parent,children;
@end
@interface Observer:NSObject
@property NSUInteger calls;
@property(retain) NSDictionary *last;
@end
@implementation Observer
- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {(void)key;(void)object;(void)context;++_calls;self.last=change;}
- (void)dealloc {[_last release];[super dealloc];}
@end
static NSAttributeDescription *attribute(NSString *name,NSAttributeType type) {NSAttributeDescription *a=[[[NSAttributeDescription alloc]init]autorelease];a.name=name;a.attributeType=type;a.optional=YES;return a;}
static NSManagedObjectContext *contextFor(NSEntityDescription *entity) {NSManagedObjectModel *model=[[[NSManagedObjectModel alloc]init]autorelease];model.entities=@[entity];NSPersistentStoreCoordinator *coordinator=[[[NSPersistentStoreCoordinator alloc]initWithManagedObjectModel:model]autorelease];CHECK([coordinator addPersistentStoreWithType:NSInMemoryStoreType configuration:nil URL:nil options:nil error:NULL]);NSManagedObjectContext *context=[[[NSManagedObjectContext alloc]init]autorelease];context.persistentStoreCoordinator=coordinator;return context;}
int main(void) {@autoreleasepool {@try {
    /* A generic entity and a typed subclass receive isolated accessor classes.
       Their object-valued and scalar spellings must preserve the correct ABI. */
    NSEntityDescription *generic=[[[NSEntityDescription alloc]init]autorelease];generic.name=@"Generic";generic.managedObjectClassName=@"NSManagedObject";generic.properties=@[attribute(@"score",NSInteger64AttributeType)];
    NSManagedObjectContext *base=contextFor(generic);NSManagedObject *plain=[NSEntityDescription insertNewObjectForEntityForName:@"Generic" inManagedObjectContext:base];[plain setValue:@123 forKey:@"score"];CHECK([[plain valueForKey:@"score"]longLongValue]==123);CHECK([base save:NULL]);
    NSEntityDescription *entity=[[[NSEntityDescription alloc]init]autorelease];entity.name=@"TypedRecord";entity.managedObjectClassName=@"TypedRecord";
    NSRelationshipDescription *parent=[[[NSRelationshipDescription alloc]init]autorelease],*children=[[[NSRelationshipDescription alloc]init]autorelease];parent.name=@"parent";parent.destinationEntity=entity;parent.optional=YES;parent.minCount=0;parent.maxCount=1;parent.deleteRule=NSNullifyDeleteRule;children.name=@"children";children.destinationEntity=entity;children.optional=YES;children.minCount=0;children.maxCount=0;children.deleteRule=NSNullifyDeleteRule;parent.inverseRelationship=children;children.inverseRelationship=parent;
    entity.properties=@[attribute(@"word",NSStringAttributeType),attribute(@"score",NSInteger64AttributeType),attribute(@"weight",NSDoubleAttributeType),attribute(@"enabled",NSBooleanAttributeType),parent,children];
    NSManagedObjectContext *context=contextFor(entity);TypedRecord *one=(id)[NSEntityDescription insertNewObjectForEntityForName:@"TypedRecord" inManagedObjectContext:context],*two=(id)[NSEntityDescription insertNewObjectForEntityForName:@"TypedRecord" inManagedObjectContext:context];
    one.word=@"typed";one.score=-0x4000000000000001LL;one.weight=1.375;one.enabled=YES;two.word=@"second";two.score=17;
    CHECK([one.word isEqual:@"typed"]&&one.score==-0x4000000000000001LL&&fabs(one.weight-1.375)<1e-12&&one.isEnabled);
    [one addChildrenObject:two];CHECK([one.children containsObject:two]&&two.parent==one);[one removeChildrenObject:two];CHECK(!one.children.count&&!two.parent);[one addChildren:[NSSet setWithObject:two]];CHECK(two.parent==one);[one removeChildren:[NSSet setWithObject:two]];CHECK(!two.parent);two.parent=one;CHECK([one.children containsObject:two]);
    CHECK([context save:NULL]&&!context.hasChanges);NSManagedObjectID *identifier=[one.objectID retain];
    Observer *observer=[Observer new];[one addObserver:observer forKeyPath:@"score" options:NSKeyValueObservingOptionOld|NSKeyValueObservingOptionNew context:NULL];
    one.score=9223372036854775806LL;CHECK(observer.calls==1);CHECK([observer.last[NSKeyValueChangeOldKey]longLongValue]==-0x4000000000000001LL&&[observer.last[NSKeyValueChangeNewKey]longLongValue]==9223372036854775806LL);CHECK(one.isUpdated&&context.hasChanges);[one removeObserver:observer forKeyPath:@"score"];[observer release];
    CHECK([context save:NULL]);
    Observer *primitiveObserver=[Observer new];[one addObserver:primitiveObserver forKeyPath:@"score" options:NSKeyValueObservingOptionOld|NSKeyValueObservingOptionNew context:NULL];
    CHECK(one.primitiveScore==9223372036854775806LL);[one setPrimitiveScore:41];
    CHECK(one.primitiveScore==41&&primitiveObserver.calls==0&&!context.hasChanges);
    [one setPrimitiveScore:9223372036854775806LL];
    [one willChangeValueForKey:@"score"];[one setPrimitiveScore:42];[one didChangeValueForKey:@"score"];
    CHECK(primitiveObserver.calls==1&&one.isUpdated&&context.hasChanges);
    CHECK([primitiveObserver.last[NSKeyValueChangeOldKey]longLongValue]==9223372036854775806LL&&[primitiveObserver.last[NSKeyValueChangeNewKey]longLongValue]==42);
    /* Primitive relationship writes leave the inverse to the custom accessor. */
    [two setPrimitiveValue:nil forKey:@"parent"];CHECK(!two.parent&&[one.children containsObject:two]);
    [two setPrimitiveValue:one forKey:@"parent"];CHECK([two primitiveValueForKey:@"parent"]==one);
    [one removeObserver:primitiveObserver forKeyPath:@"score"];[primitiveObserver release];one.score=9223372036854775806LL;CHECK([context save:NULL]);
    NSManagedObjectContext *reader=[[[NSManagedObjectContext alloc]init]autorelease];reader.persistentStoreCoordinator=context.persistentStoreCoordinator;
    TypedRecord *fault=(id)[reader objectWithID:identifier];CHECK(fault.isFault&&fault.primitiveScore==0&&fault.isFault);
    TypedRecord *fetched=(id)[reader existingObjectWithID:identifier error:NULL];CHECK(fetched&&fetched.score==9223372036854775806LL&&[fetched.word isEqual:@"typed"]&&fetched.isEnabled&&fabs(fetched.weight-1.375)<1e-12);CHECK(fetched.children.count==1&&[(TypedRecord *)fetched.children.anyObject parent]==fetched);
    /* Frozen metadata dictionaries are shared immutable descriptors, not rebuilt on access. */
    CHECK(entity.propertiesByName==entity.propertiesByName&&entity.attributesByName==entity.attributesByName&&entity.relationshipsByName==entity.relationshipsByName);
    NSEntityDescription *other=[[[NSEntityDescription alloc]init]autorelease];other.name=@"Other";other.managedObjectClassName=@"NSManagedObject";other.properties=@[attribute(@"title",NSStringAttributeType)];NSManagedObjectContext *otherContext=contextFor(other);NSManagedObject *different=[NSEntityDescription insertNewObjectForEntityForName:@"Other" inManagedObjectContext:otherContext];BOOL unknown=NO;@try{[different valueForKey:@"score"];}@catch(NSException *exception){unknown=[exception.name isEqual:NSUndefinedKeyException];}CHECK(unknown);
    [identifier release];puts("coredata-accessors: typed object/int64/double/bool, inverse collections, KVO, persistence and immutable metadata cache ok");
} @catch(NSException *exception){fprintf(stderr,"exception: %s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);return 2;}return 0;}}
