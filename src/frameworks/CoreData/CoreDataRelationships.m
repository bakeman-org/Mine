/* SPDX-License-Identifier: MIT -- original Mine managed relationship state.
 * State stores object IDs, not strong object cycles. Unordered relationships stay
 * sets. Ordered to-many relationships are an ordered array of object IDs; destinations
 * fault through the context when an index is read. Not an Apple private schema. */
#import "CoreDataStorePrivate.h"
static void relationshipFailure(NSString *s){@throw [NSException exceptionWithName:NSInvalidArgumentException reason:s userInfo:nil];}
static BOOL relationshipError(NSManagedObject *o,NSRelationshipDescription *r,NSError **e,NSInteger code,NSString *s){if(e)*e=[NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:s,NSValidationObjectErrorKey:o,NSValidationKeyErrorKey:r.name}];return NO;}
static id storedIDs(NSManagedObject *o,NSString *key){if(o->_mineFault)[o willAccessValueForKey:key];return [o->_relationships objectForKey:key];}
static NSArray *orderedIDs(NSManagedObject *o,NSString *key){id value=storedIDs(o,key);return [value isKindOfClass:NSArray.class]?value:@[];}
static NSSet *ids(NSManagedObject *o,NSString *key){id value=storedIDs(o,key);if(!value)return [NSSet set];if([value isKindOfClass:NSSet.class])return value;if([value isKindOfClass:NSArray.class])return [NSSet setWithArray:value];relationshipFailure(@"Relationship storage is not an object-ID collection");return [NSSet set];}
static BOOL sameStored(NSRelationshipDescription *r,id old,id next){if(r.isOrdered)return [(old?:@[]) isEqual:(next?:@[])];return [(old?:[NSSet set]) isEqualToSet:(next?:[NSSet set])];}
static NSSet *asSet(NSRelationshipDescription *r,id value){if(!value)return [NSSet set];return r.isOrdered?[NSSet setWithArray:value]:value;}
static NSManagedObject *resolve(NSManagedObject *o,NSManagedObjectID *oid){
    if(!o->_context)relationshipFailure(@"A detached managed object cannot resolve a relationship");
    NSManagedObject *target=[o->_context objectWithID:oid];
    [target willAccessValueForKey:nil];return target;
}
static void requireDestination(NSManagedObject *o,NSRelationshipDescription *r,NSManagedObject *target){if(![target isKindOfClass:NSManagedObject.class]||target->_context!=o->_context||target->_deleted||target.entity!=r.destinationEntity)relationshipFailure(@"Invalid relationship object or cross-context assignment");}
/* Primitive access skips source/target fault realization, KVO and inverse
 * maintenance. Custom accessors bracket it with the public will/did methods. */
id MineCDPrimitiveRelationshipValue(NSManagedObject *o,NSRelationshipDescription *r){
    id stored=o->_relationships[r.name];
    if(!stored)return nil;
    if(!r.isToMany){NSManagedObjectID *oid=[stored anyObject];return oid?[o->_context objectWithID:oid]:nil;}
    NSMutableArray *objects=[NSMutableArray array];
    for(NSManagedObjectID *oid in stored)[objects addObject:[o->_context objectWithID:oid]];
    return r.isOrdered?(id)[NSOrderedSet orderedSetWithArray:objects]:(id)[NSSet setWithArray:objects];
}
void MineCDSetPrimitiveRelationship(NSManagedObject *o,NSRelationshipDescription *r,id value){
    NSArray *objects=nil;
    if(!r.isToMany)objects=value?@[value]:@[];
    else if(r.isOrdered){
        if(!value)objects=@[];
        else if([value isKindOfClass:NSOrderedSet.class])objects=[value array];
        else if([value isKindOfClass:NSArray.class])objects=value;
        else relationshipFailure(@"An ordered primitive relationship requires NSArray or NSOrderedSet");
    }else{
        if(value&&![value isKindOfClass:NSSet.class])relationshipFailure(@"A primitive to-many relationship requires NSSet");
        objects=[value allObjects]?:@[];
    }
    NSMutableArray *references=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
    for(NSManagedObject *target in objects){
        requireDestination(o,r,target);
        if([seen containsObject:target.objectID])relationshipFailure(@"A primitive relationship contains a duplicate object");
        [seen addObject:target.objectID];[references addObject:target.objectID];
    }
    if(references.count)o->_relationships[r.name]=r.isOrdered?(id)[NSArray arrayWithArray:references]:(id)[NSSet setWithArray:references];
    else [o->_relationships removeObjectForKey:r.name];
    ++o->_relationshipMutation;
}
static void commitIDs(NSManagedObject *o,NSRelationshipDescription *r,id next,BOOL deleting);
static void addInverse(NSManagedObject *target,NSRelationshipDescription *inverse,NSManagedObjectID *source,BOOL deleting){
    if(inverse.isOrdered){NSMutableArray *back=[NSMutableArray arrayWithArray:orderedIDs(target,inverse.name)];if(![back containsObject:source])[back addObject:source];commitIDs(target,inverse,back,deleting);return;}
    NSMutableSet *back=inverse.isToMany?[NSMutableSet setWithSet:ids(target,inverse.name)]:[NSMutableSet set];[back addObject:source];commitIDs(target,inverse,back,deleting);
}
static void removeInverse(NSManagedObject *target,NSRelationshipDescription *inverse,NSManagedObjectID *source,BOOL deleting){
    if(inverse.isOrdered){NSMutableArray *back=[NSMutableArray arrayWithArray:orderedIDs(target,inverse.name)];[back removeObject:source];commitIDs(target,inverse,back,deleting);return;}
    NSMutableSet *back=[NSMutableSet setWithSet:ids(target,inverse.name)];if(![back containsObject:source])return;[back removeObject:source];commitIDs(target,inverse,back,deleting);
}
static void commitIDs(NSManagedObject *o,NSRelationshipDescription *r,id next,BOOL deleting){
    id old=storedIDs(o,r.name);if(sameStored(r,old,next))return;
    if(!o->_context||(!deleting&&o->_deleted))relationshipFailure(@"Cannot change a detached or deleted object's relationships");
    [o->_context mineCheckThread];
    NSSet *oldSet=asSet(r,old),*nextSet=asSet(r,next);
    NSMutableDictionary *targets=[NSMutableDictionary dictionary];
    for(NSManagedObjectID *oid in [oldSet setByAddingObjectsFromSet:nextSet]){NSManagedObject *target=resolve(o,oid);if(target->_context!=o->_context||target.entity!=r.destinationEntity)relationshipFailure(@"Relationship destination/context mismatch");[targets setObject:target forKey:oid];}
    NSManagedObjectContext *context=o->_context;++context->_mutationDepth;[old retain];
    @try{
        [context mineCaptureUndo:o key:r.name lifecycle:NO uninsert:NO];
        [o willChangeValueForKey:r.name];
        id stored=nil;
        if([(NSArray *)next count])stored=r.isOrdered?[NSArray arrayWithArray:next]:[NSSet setWithSet:next];
        if(stored)[o->_relationships setObject:stored forKey:r.name];else[o->_relationships removeObjectForKey:r.name];
        ++o->_relationshipMutation;
        NSRelationshipDescription *inverse=r.inverseRelationship;
        if(inverse){
            for(NSManagedObjectID *oid in oldSet)if(![nextSet containsObject:oid])removeInverse([targets objectForKey:oid],inverse,o.objectID,deleting);
            for(NSManagedObjectID *oid in nextSet)if(![oldSet containsObject:oid])addInverse([targets objectForKey:oid],inverse,o.objectID,deleting);
        }
        [o didChangeValueForKey:r.name];
    }@finally{--context->_mutationDepth;[old release];}
}
id MineCDRelationshipValue(NSManagedObject *o,NSRelationshipDescription *r){
    [o willAccessValueForKey:r.name];
    if(r.isOrdered){NSMutableArray *objects=[NSMutableArray array];for(NSManagedObjectID *oid in orderedIDs(o,r.name))[objects addObject:resolve(o,oid)];return [NSOrderedSet orderedSetWithArray:objects];}
    NSSet *references=ids(o,r.name);
    if(!r.isToMany)return references.count?resolve(o,references.anyObject):nil;
    NSMutableSet *result=[NSMutableSet set];for(NSManagedObjectID *oid in references)[result addObject:resolve(o,oid)];return [NSSet setWithSet:result];
}
/* Insert keeps object IDs in array order. An existing member moves; a new member faults only when later read. */
static void insertOrdered(NSManagedObject *o,NSRelationshipDescription *r,NSManagedObject *object,NSUInteger index){
    if(!r.isOrdered||!r.isToMany)relationshipFailure(@"insert at index requires an ordered to-many relationship");
    requireDestination(o,r,object);
    NSMutableArray *next=[NSMutableArray arrayWithArray:orderedIDs(o,r.name)];
    if(index>next.count)relationshipFailure(@"Ordered relationship index is out of range");
    NSUInteger existing=[next indexOfObject:object.objectID];
    if(existing!=NSNotFound){
        if(existing==index||existing+1==index)return;
        [next removeObjectAtIndex:existing];
        if(existing<index)index--;
    }
    [next insertObject:object.objectID atIndex:index];
    commitIDs(o,r,next,NO);
}
static void removeOrderedAt(NSManagedObject *o,NSRelationshipDescription *r,NSUInteger index){
    if(!r.isOrdered||!r.isToMany)relationshipFailure(@"remove at index requires an ordered to-many relationship");
    NSMutableArray *next=[NSMutableArray arrayWithArray:orderedIDs(o,r.name)];
    if(index>=next.count)relationshipFailure(@"Ordered relationship index is out of range");
    [next removeObjectAtIndex:index];
    commitIDs(o,r,next,NO);
}
static void replaceOrderedAt(NSManagedObject *o,NSRelationshipDescription *r,NSUInteger index,NSManagedObject *object){
    if(!r.isOrdered||!r.isToMany)relationshipFailure(@"replace at index requires an ordered to-many relationship");
    requireDestination(o,r,object);
    NSMutableArray *next=[NSMutableArray arrayWithArray:orderedIDs(o,r.name)];
    if(index>=next.count)relationshipFailure(@"Ordered relationship index is out of range");
    NSManagedObjectID *identifier=object.objectID;
    if([[next objectAtIndex:index] isEqual:identifier])return;
    if([next containsObject:identifier])relationshipFailure(@"Ordered relationship already contains that object");
    [next replaceObjectAtIndex:index withObject:identifier];
    commitIDs(o,r,next,NO);
}
void MineCDSetRelationship(NSManagedObject *o,NSRelationshipDescription *r,id value){
    [o willAccessValueForKey:r.name];
    if(r.isOrdered){
        if(!r.isToMany)relationshipFailure(@"Only a to-many relationship can be ordered");
        NSArray *objects=nil;
        if(!value)objects=@[];
        else if([value isKindOfClass:NSOrderedSet.class])objects=[(NSOrderedSet *)value array];
        else if([value isKindOfClass:NSArray.class])objects=value;
        else relationshipFailure(@"An ordered to-many relationship requires NSArray or NSOrderedSet");
        NSMutableArray *references=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
        for(NSManagedObject *target in objects){requireDestination(o,r,target);if([seen containsObject:target.objectID])relationshipFailure(@"Ordered relationship contains a duplicate object");[seen addObject:target.objectID];[references addObject:target.objectID];}
        commitIDs(o,r,references,NO);return;
    }
    NSArray *objects=nil;
    if(r.isToMany){if(value&&![value isKindOfClass:NSSet.class])relationshipFailure(@"A to-many relationship requires NSSet");objects=[value allObjects]?:@[];}
    else objects=value?@[value]:@[];
    NSMutableSet *references=[NSMutableSet set];
    for(NSManagedObject *target in objects){requireDestination(o,r,target);[references addObject:target.objectID];}
    commitIDs(o,r,references,NO);
}
NSDictionary *MineCDStoreRelationships(NSManagedObject *o,NSDictionary *assigned,NSError **error){
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    NSManagedObjectID *source=[assigned objectForKey:MineCDIdentityKey(o.objectID)]?:o.objectID;
    for(NSRelationshipDescription *r in o.entity.relationshipsByName.allValues){if(r.isTransient)continue;NSMutableArray *tokens=[NSMutableArray array];
        NSArray *sequence=r.isOrdered?orderedIDs(o,r.name):nil;
        id members=sequence?:ids(o,r.name);
        for(NSManagedObjectID *oid in members){NSManagedObjectID *permanent=[assigned objectForKey:MineCDIdentityKey(oid)]?:oid;if(permanent.isTemporaryID){relationshipError(o,r,error,NSPersistentStoreSaveError,@"Relationship destination has no persistent identity");return nil;}
            NSPersistentStore *sourceStore=source.persistentStore,*targetStore=permanent.persistentStore;
            BOOL sameStore=sourceStore?MineCDObjectIDBelongsToStore(permanent,sourceStore):
                targetStore?MineCDObjectIDBelongsToStore(source,targetStore):[source->_storeIdentifier isEqual:permanent->_storeIdentifier];
            if(!sameStore){relationshipError(o,r,error,NSPersistentStoreSaveError,@"Core Data cannot save a relationship between different persistent stores");return nil;}[tokens addObject:permanent->_token];}
        if(!r.isOrdered&&tokens.count)tokens=[[[tokens sortedArrayUsingSelector:@selector(compare:)] mutableCopy] autorelease];
        if(tokens.count)[result setObject:tokens forKey:r.name];
    }return result;
}
NSDictionary *MineCDRelationshipSnapshot(NSEntityDescription *entity, NSDictionary *record, NSPersistentStore *store) {
    NSMutableDictionary *relationships = [NSMutableDictionary dictionary];
    for (NSString *name in record) {
        NSRelationshipDescription *description = [entity.relationshipsByName objectForKey:name];
        if (!description) relationshipFailure(@"Store contains an unknown relationship");
        if (description.isOrdered) {
            NSMutableArray *ordered = [NSMutableArray array];
            for (NSString *token in [record objectForKey:name])
                [ordered addObject:MineCDMakeID(description.destinationEntity, store, token)];
            if (ordered.count) [relationships setObject:[NSArray arrayWithArray:ordered] forKey:name];
            continue;
        }
        NSMutableSet *references = [NSMutableSet set];
        for (NSString *token in [record objectForKey:name])
            [references addObject:MineCDMakeID(description.destinationEntity, store, token)];
        if (references.count)
            [relationships setObject:[NSSet setWithSet:references] forKey:name];
    }
    return relationships;
}
void MineCDLoadRelationships(NSManagedObject *object, NSDictionary *record, NSPersistentStore *store) {
    NSDictionary *relationships = MineCDRelationshipSnapshot(object.entity, record, store);
    [object->_relationships setDictionary:relationships];
    [object->_committedRelationships release];
    object->_committedRelationships = [relationships copy];
    ++object->_relationshipMutation;
}
void MineCDRemapRelationshipIDs(NSManagedObject *o,NSDictionary *assigned){
    if(!assigned.count)return;BOOL changed=NO;
    NSArray *names=[[o->_relationships allKeys]copy];
    for(NSString *name in names){
        NSRelationshipDescription *relation=[o.entity.relationshipsByName objectForKey:name];
        id stored=storedIDs(o,name);
        if(relation.isOrdered||[stored isKindOfClass:NSArray.class]){
            NSMutableArray *updated=[NSMutableArray array];
            for(NSManagedObjectID *oid in stored)[updated addObject:[assigned objectForKey:MineCDIdentityKey(oid)]?:oid];
            if(![updated isEqual:stored]){[o->_relationships setObject:[NSArray arrayWithArray:updated] forKey:name];changed=YES;}
        }else{
            NSMutableSet *updated=[NSMutableSet set];
            for(NSManagedObjectID *oid in ids(o,name))[updated addObject:[assigned objectForKey:MineCDIdentityKey(oid)]?:oid];
            if(![updated isEqualToSet:ids(o,name)]){[o->_relationships setObject:[NSSet setWithSet:updated] forKey:name];changed=YES;}
        }
    }
    [names release];
    if(changed)++o->_relationshipMutation;
}
void MineCDDisconnectInserted(NSManagedObject *o){for(NSRelationshipDescription *r in o.entity.relationshipsByName.allValues)commitIDs(o,r,r.isOrdered?(id)@[]:(id)[NSSet set],YES);}
@implementation NSManagedObject (MineRelationships)
- (BOOL)mineValidateRelationships:(NSError **)error{
    for(NSRelationshipDescription *r in self.entity.relationshipsByName.allValues){if(r.isTransient)continue;NSUInteger n=ids(self,r.name).count;if((!n&&!r.isOptional)||(n&&n<r.minCount))return relationshipError(self,r,error,NSValidationRelationshipLacksMinimumCountError,@"Relationship has fewer than the required objects");if(r.maxCount&&n>r.maxCount)return relationshipError(self,r,error,NSValidationRelationshipExceedsMaximumCountError,@"Relationship exceeds its maximum count");}
    return YES;
}
- (BOOL)validateForDelete:(NSError **)error{if(_mineInaccessibleFault)return YES;for(NSRelationshipDescription *r in self.entity.relationshipsByName.allValues)if(r.deleteRule==NSDenyDeleteRule&&ids(self,r.name).count)return relationshipError(self,r,error,NSValidationRelationshipDeniedDeleteError,@"A deny relationship still has destination objects");return YES;}
@end
@implementation NSManagedObjectContext (MineRelationshipDeletes)
- (BOOL)minePrepareDeletes:(NSError **)error{return [self minePropagateDeletes:YES error:error];}
- (BOOL)minePropagateDeletes:(BOOL)validate error:(NSError **)error {
    NSMutableSet *planned=[NSMutableSet setWithSet:_deleted];NSMutableArray *pending=[NSMutableArray arrayWithArray:_deleted.allObjects];
    NSMapTable *origins=[NSMapTable strongToStrongObjectsMapTable];
    for(NSManagedObject *object in pending)[origins setObject:[_undoDeleteOrigins objectForKey:object]?:NSNull.null forKey:object];
    for(NSUInteger i=0;i<pending.count;i++) {
        NSManagedObject *object=pending[i];id origin=[origins objectForKey:object];
        for(NSRelationshipDescription *relation in object.entity.relationshipsByName.allValues) {
            NSSet *references=ids(object,relation.name);
            if(validate&&relation.deleteRule==NSDenyDeleteRule&&references.count)return relationshipError(object,relation,error,NSValidationRelationshipDeniedDeleteError,@"A deny relationship still has destination objects");
            if(relation.deleteRule==NSCascadeDeleteRule)for(NSManagedObjectID *identity in references) {
                NSManagedObject *target=resolve(object,identity);id existing=[origins objectForKey:target];
                if(_undoManager&&existing&&existing!=origin)return relationshipError(object,relation,error,NSManagedObjectValidationError,@"Overlapping cascade deletions span independent undo batches");
                if(![planned containsObject:target]){[planned addObject:target];[pending addObject:target];[origins setObject:origin forKey:target];}
            }
        }
    }
    BOOL routing=_undoDeleteRouting;MineCDUndoBatch *previous=_undoRouteBatch;
    @try {
        _undoDeleteRouting=YES;
        for(NSManagedObject *object in pending) {
            id origin=[origins objectForKey:object];_undoRouteBatch=origin==NSNull.null?nil:origin;
            for(NSRelationshipDescription *relation in object.entity.relationshipsByName.allValues)
                if(relation.deleteRule!=NSNoActionDeleteRule&&relation.deleteRule!=NSDenyDeleteRule)commitIDs(object,relation,relation.isOrdered?(id)@[]:(id)[NSSet set],YES);
        }
        for(NSManagedObject *object in pending)if(!object->_deleted) {
            id origin=[origins objectForKey:object];_undoRouteBatch=origin==NSNull.null?nil:origin;[self deleteObject:object];
        }
    } @finally {_undoDeleteRouting=routing;_undoRouteBatch=previous;}
    return YES;
}
@end
@interface MineCDRelationshipSet : NSMutableSet {NSManagedObject *_owner;NSString *_key;}
- (instancetype)initWithOwner:(NSManagedObject *)owner key:(NSString *)key;
@end
@implementation MineCDRelationshipSet
- (instancetype)initWithOwner:(NSManagedObject *)o key:(NSString *)k{if((self=[super init])){_owner=[o retain];_key=[k copy];}return self;}
- (NSSet *)mineSnapshot{return [_owner valueForKey:_key];}
- (NSUInteger)count{return [self mineSnapshot].count;}
- (id)member:(id)o{return [[self mineSnapshot]member:o];}
- (id)anyObject{return [self mineSnapshot].anyObject;}
- (NSArray *)allObjects{return [self mineSnapshot].allObjects;}
- (NSEnumerator *)objectEnumerator{return [[self mineSnapshot]objectEnumerator];}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id *)buffer count:(NSUInteger)n{NSUInteger count=[[self mineSnapshot]countByEnumeratingWithState:s objects:buffer count:n];s->mutationsPtr=&_owner->_relationshipMutation;return count;}
- (void)addObject:(id)o{NSMutableSet *s=[NSMutableSet setWithSet:[self mineSnapshot]];[s addObject:o];[_owner setValue:s forKey:_key];}
- (void)removeObject:(id)o{NSMutableSet *s=[NSMutableSet setWithSet:[self mineSnapshot]];[s removeObject:o];[_owner setValue:s forKey:_key];}
- (void)removeAllObjects{[_owner setValue:[NSSet set]forKey:_key];}
- (void)addObjectsFromArray:(NSArray *)a{NSMutableSet *s=[NSMutableSet setWithSet:[self mineSnapshot]];[s addObjectsFromArray:a];[_owner setValue:s forKey:_key];}
- (void)unionSet:(NSSet *)v{NSMutableSet *s=[NSMutableSet setWithSet:[self mineSnapshot]];[s unionSet:v];[_owner setValue:s forKey:_key];}
- (void)minusSet:(NSSet *)v{NSMutableSet *s=[NSMutableSet setWithSet:[self mineSnapshot]];[s minusSet:v];[_owner setValue:s forKey:_key];}
- (void)intersectSet:(NSSet *)v{NSMutableSet *s=[NSMutableSet setWithSet:[self mineSnapshot]];[s intersectSet:v];[_owner setValue:s forKey:_key];}
- (void)setSet:(NSSet *)v{[_owner setValue:v forKey:_key];}
- (id)copyWithZone:(NSZone *)z{(void)z;return [[self mineSnapshot]copy];}
- (id)mutableCopyWithZone:(NSZone *)z{(void)z;return [[self mineSnapshot]mutableCopy];}
- (void)dealloc{[_owner release];[_key release];[super dealloc];}
@end
@interface MineCDRelationshipOrderedSet : NSMutableOrderedSet {NSManagedObject *_owner;NSString *_key;}
- (instancetype)initWithOwner:(NSManagedObject *)owner key:(NSString *)key;
@end
@implementation MineCDRelationshipOrderedSet
- (instancetype)initWithOwner:(NSManagedObject *)o key:(NSString *)k{if((self=[super init])){_owner=[o retain];_key=[k copy];}return self;}
- (NSRelationshipDescription *)mineRelation{NSRelationshipDescription *relation=[_owner.entity.relationshipsByName objectForKey:_key];if(!relation||!relation.isOrdered)relationshipFailure(@"mutableOrderedSetValueForKey requires an ordered to-many relationship");return relation;}
- (NSUInteger)count{return orderedIDs(_owner,_key).count;}
- (id)objectAtIndex:(NSUInteger)index{NSArray *identifiers=orderedIDs(_owner,_key);if(index>=identifiers.count)relationshipFailure(@"Ordered relationship index is out of range");return resolve(_owner,[identifiers objectAtIndex:index]);}
- (id)objectAtIndexedSubscript:(NSUInteger)index{return [self objectAtIndex:index];}
- (NSUInteger)indexOfObject:(id)object{NSUInteger index=[orderedIDs(_owner,_key) indexOfObject:[object isKindOfClass:NSManagedObject.class]?[(NSManagedObject *)object objectID]:object];return index;}
- (BOOL)containsObject:(id)object{return [self indexOfObject:object]!=NSNotFound;}
- (id)firstObject{return self.count?[self objectAtIndex:0]:nil;}
- (id)lastObject{return self.count?[self objectAtIndex:self.count-1]:nil;}
- (NSArray *)mineObjects{NSMutableArray *objects=[NSMutableArray array];for(NSUInteger i=0;i<self.count;i++)[objects addObject:[self objectAtIndex:i]];return objects;}
- (NSEnumerator *)objectEnumerator{return [[self mineObjects] objectEnumerator];}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id *)buffer count:(NSUInteger)n{NSUInteger count=[[self mineObjects] countByEnumeratingWithState:s objects:buffer count:n];s->mutationsPtr=&_owner->_relationshipMutation;return count;}
- (void)insertObject:(id)object atIndex:(NSUInteger)index{insertOrdered(_owner,[self mineRelation],object,index);}
- (void)removeObjectAtIndex:(NSUInteger)index{removeOrderedAt(_owner,[self mineRelation],index);}
- (void)replaceObjectAtIndex:(NSUInteger)index withObject:(id)object{replaceOrderedAt(_owner,[self mineRelation],index,object);}
- (void)addObject:(id)object{[self insertObject:object atIndex:self.count];}
- (void)removeObject:(id)object{NSUInteger index=[self indexOfObject:object];if(index!=NSNotFound)[self removeObjectAtIndex:index];}
- (void)removeAllObjects{[_owner setValue:@[] forKey:_key];}
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)indexes{if(objects.count!=indexes.count)relationshipFailure(@"Ordered relationship insertion counts differ");NSMutableArray *next=[NSMutableArray arrayWithArray:[self mineObjects]];NSUInteger source=0;for(NSUInteger index=indexes.firstIndex;index!=NSNotFound;index=[indexes indexGreaterThanIndex:index]){if(index>next.count)relationshipFailure(@"Ordered relationship index is out of range");[next insertObject:[objects objectAtIndex:source++] atIndex:index];}[_owner setValue:next forKey:_key];}
- (void)removeObjectsAtIndexes:(NSIndexSet *)indexes{NSMutableArray *next=[NSMutableArray arrayWithArray:[self mineObjects]];for(NSUInteger index=indexes.lastIndex;index!=NSNotFound;index=[indexes indexLessThanIndex:index]){if(index>=next.count)relationshipFailure(@"Ordered relationship index is out of range");[next removeObjectAtIndex:index];}[_owner setValue:next forKey:_key];}
- (id)copyWithZone:(NSZone *)z{(void)z;return [[NSOrderedSet alloc] initWithArray:[self mineObjects]];}
- (id)mutableCopyWithZone:(NSZone *)z{(void)z;return [[NSMutableOrderedSet alloc] initWithArray:[self mineObjects]];}
- (void)dealloc{[_owner release];[_key release];[super dealloc];}
@end
@implementation NSManagedObject (MineRelationshipMutation)
- (NSMutableSet *)mutableSetValueForKey:(NSString *)key{NSRelationshipDescription *r=[self.entity.relationshipsByName objectForKey:key];if(!r||!r.isToMany||r.isOrdered)relationshipFailure(@"mutableSetValueForKey requires an unordered to-many relationship");[_context mineCheckThread];return [[[MineCDRelationshipSet alloc]initWithOwner:self key:key]autorelease];}
- (NSMutableOrderedSet *)mutableOrderedSetValueForKey:(NSString *)key{NSRelationshipDescription *r=[self.entity.relationshipsByName objectForKey:key];if(!r||!r.isToMany||!r.isOrdered)relationshipFailure(@"mutableOrderedSetValueForKey requires an ordered to-many relationship");[_context mineCheckThread];return [[[MineCDRelationshipOrderedSet alloc]initWithOwner:self key:key]autorelease];}
@end
