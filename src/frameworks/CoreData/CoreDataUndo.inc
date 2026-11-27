/* SPDX-License-Identifier: MIT -- original graph undo journal over the existing store.
 * A journal batch owns only the changed graph while NSUndoManager owns the batch.
 * It keeps object references for edges, so temporary-to-permanent ID changes cannot
 * leave stale relationship IDs in undo/redo records.
 */
@interface MineCDUndoState : NSObject {
@public
    NSManagedObject *object;
    NSDictionary *values,*relationships;
    NSMutableSet *keys;
    BOOL active,lifecycle,uninsert;
}
- (instancetype)initWithObject:(NSManagedObject *)value context:(NSManagedObjectContext *)context;
@end
@interface MineCDUndoBatch : NSObject {
@public
    __weak NSManagedObjectContext *context;
    NSMutableDictionary *states;
}
- (void)apply;
- (void)prune;
@end
static NSValue *undoObjectKey(NSManagedObject *object) {return [NSValue valueWithPointer:object];}
static NSDictionary *undoRelationships(NSManagedObject *object,NSManagedObjectContext *context) {
    NSMutableDictionary *result=[NSMutableDictionary dictionary];
    if(object->_context!=context)return result;
    for(NSRelationshipDescription *relation in object.entity.relationshipsByName.allValues) {
        id value=MineCDRelationshipValue(object,relation);
        if(relation.isOrdered)result[relation.name]=value?[NSArray arrayWithArray:[(NSOrderedSet *)value array]]:@[];
        else{NSSet *objects=relation.isToMany?(value?:[NSSet set]):value?[NSSet setWithObject:value]:[NSSet set];result[relation.name]=[NSSet setWithSet:objects];}
    }
    return result;
}
@implementation MineCDUndoState
- (instancetype)initWithObject:(NSManagedObject *)value context:(NSManagedObjectContext *)context {
    if((self=[super init])) {
        object=[value retain];active=value->_context==context&&!value->_deleted;
        values=[value->_values copy];relationships=[undoRelationships(value,context)copy];keys=[NSMutableSet new];
    }
    return self;
}
- (void)dealloc {[object release];[values release];[relationships release];[keys release];[super dealloc];}
@end
static BOOL sameUndoValue(id a,id b) {return a==b||[a isEqual:b];}
@implementation MineCDUndoBatch
- (instancetype)init {if((self=[super init]))states=[NSMutableDictionary new];return self;}
- (void)apply {
    NSManagedObjectContext *owner=context;
    if(!owner)fail(@"The managed context for this undo operation was released");
    [owner mineApplyUndoBatch:self];
}
- (void)prune {
    NSManagedObjectContext *owner=context;if(!owner)return;
    for(NSValue *identity in [[states.allKeys copy]autorelease]) {
        MineCDUndoState *state=states[identity];NSManagedObject *object=state->object;
        BOOL active=object->_context==owner&&!object->_deleted;
        if(state->lifecycle) {
            if(active!=state->active)continue;
            if(!active){[states removeObjectForKey:identity];continue;}
            if(![state->values isEqual:object->_values]||![state->relationships isEqual:undoRelationships(object,owner)])continue;
            [states removeObjectForKey:identity];continue;
        }
        if(active!=state->active)continue;
        NSDictionary *currentRelationships=nil;
        for(NSString *key in [[state->keys.allObjects copy]autorelease]) {
            if(object.entity.attributesByName[key]) {
                if(sameUndoValue(state->values[key],object->_values[key]))[state->keys removeObject:key];
            } else {
                if(!currentRelationships)currentRelationships=undoRelationships(object,owner);
                NSRelationshipDescription *relation=object.entity.relationshipsByName[key];
                if(!relation){[state->keys removeObject:key];continue;}
                id before=state->relationships[key],now=currentRelationships[key];
                BOOL same=relation.isOrdered?[(before?:@[]) isEqual:(now?:@[])]:[(before?:[NSSet set]) isEqualToSet:(now?:[NSSet set])];
                if(same)[state->keys removeObject:key];
            }
        }
        if(!state->keys.count)[states removeObjectForKey:identity];
    }
}
- (void)dealloc {[states release];[super dealloc];}
@end
static MineCDUndoState *captureUndoState(MineCDUndoBatch *batch,NSManagedObject *object,BOOL lifecycle,BOOL uninsert,NSString *key) {
    NSValue *identity=undoObjectKey(object);MineCDUndoState *state=batch->states[identity];
    if(!state) {
        state=[[[MineCDUndoState alloc]initWithObject:object context:batch->context]autorelease];
        state->uninsert=uninsert;batch->states[identity]=state;
    }
    if(lifecycle)state->lifecycle=YES;
    if(key)[state->keys addObject:key];
    return state;
}
static void registerUndoBatch(NSManagedObjectContext *context,MineCDUndoBatch *batch) {
    batch->context=context;[context->_undoBatches addObject:batch];
    BOOL installing=context->_undoInstalling;context->_undoInstalling=YES;
    @try {
        /* The copied block owns the batch; the batch's context reference is weak.
           Reset can remove this precise target without touching another context. */
        [context->_undoManager registerUndoWithTarget:batch handler:^(id target){(void)target;[batch apply];}];
    } @finally {context->_undoInstalling=installing;}
}
static NSDictionary *undoRecord(NSManagedObjectContext *context,NSManagedObject *object,NSPersistentStore *store) {
    if(object.objectID.isTemporaryID)return nil;
    if(!MineCDObjectIDBelongsToStore(object.objectID,store))fail(@"Undo object belongs to another persistent store");
    return store->_records[object.objectID->_token];
}
@implementation NSManagedObjectContext (MineGraphUndo)
- (void)mineSetUndoManager:(NSUndoManager *)manager {
    [self mineBeginConfiguration];
    @try {
        if(manager==_undoManager)return;
        if(_undoReplayBatch||_mutationDepth)fail(@"Cannot replace the undo manager during graph mutation");
        if(manager&&![manager isKindOfClass:NSUndoManager.class])fail(@"A managed context requires NSUndoManager");
        [self mineClearUndoHistory];
        if(_undoManager)[NSNotificationCenter.defaultCenter removeObserver:self name:nil object:_undoManager];
        [manager retain];[_undoManager release];_undoManager=manager;
        if(manager) {
            if(!_undoBatches)_undoBatches=[[NSHashTable alloc]initWithOptions:NSHashTableWeakMemory|NSHashTableObjectPointerPersonality capacity:0];
            if(!_undoDeleteOrigins)_undoDeleteOrigins=[[NSMapTable strongToWeakObjectsMapTable]retain];
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(mineUndoCheckpoint:) name:NSUndoManagerCheckpointNotification object:manager];
            [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(mineUndoCheckpoint:) name:NSUndoManagerWillCloseUndoGroupNotification object:manager];
        }
    } @finally { [_lock unlock]; }
}
- (void)mineUndoCheckpoint:(NSNotification *)note {(void)note;if(!_undoInstalling&&!_undoProcessing&&!_mutationDepth)[self processPendingChanges];}
- (MineCDUndoBatch *)mineCaptureUndo:(NSManagedObject *)object key:(NSString *)key lifecycle:(BOOL)lifecycle uninsert:(BOOL)uninsert {
    if(!_undoManager)return nil;
    [self mineCheckThread];
    MineCDUndoBatch *batch=_undoReplayBatch;
    if(!batch&&_undoDeleteRouting) {
        batch=_undoRouteBatch;
        if(!batch)return nil; // This deletion began with undo registration disabled.
    }
    if(!batch&&!_undoManager.isUndoRegistrationEnabled){[self mineCloseUndoBatch];return nil;}
    if(!batch) {
        if(_concurrencyType==NSPrivateQueueConcurrencyType&&!_undoManager.groupingLevel)fail(@"Private-queue context undo requires an explicit undo group");
        if(!_undoPendingBatch) {
            _undoPendingBatch=[MineCDUndoBatch new];_undoPendingBatch->context=self;
            @try {registerUndoBatch(self,_undoPendingBatch);}
            @catch(id exception){[_undoPendingBatch release];_undoPendingBatch=nil;@throw exception;}
        }
        batch=_undoPendingBatch;
    }
    captureUndoState(batch,object,lifecycle,uninsert,key);
    return batch;
}
- (void)mineCloseUndoBatch {
    if(!_undoPendingBatch)return;
    MineCDUndoBatch *batch=_undoPendingBatch;_undoPendingBatch=nil;
    @try {[batch prune];if(!batch->states.count)[_undoManager removeAllActionsWithTarget:batch];}
    @finally {[batch release];}
}
- (void)mineClearUndoHistory {
    [_undoPendingBatch release];_undoPendingBatch=nil;
    for(MineCDUndoBatch *batch in _undoBatches.allObjects)[_undoManager removeAllActionsWithTarget:batch];
    [_undoBatches removeAllObjects];[_undoDeleteOrigins removeAllObjects];
}
- (void)mineApplyUndoBatch:(MineCDUndoBatch *)batch {
    [self mineCheckThread];
    if(!_undoManager||_undoReplayBatch||_mutationDepth)fail(@"Managed graph undo cannot be nested inside a mutation");
    [self processPendingChanges];
    if(!_coordinator||_coordinator->_stores.count!=1)fail(@"Managed graph undo requires one attached persistent store");
    [_coordinator lock];
    MineCDUndoBatch *inverse=[MineCDUndoBatch new];inverse->context=self;
    @try {
        NSPersistentStore *store=_coordinator->_stores.firstObject;NSError *error=nil;
        if(!reloadStore(store,&error))fail(error.localizedDescription);
        /* Validate all lifetimes/identities/edges before the first graph edit. */
        for(MineCDUndoState *state in batch->states.allValues) {
            NSManagedObject *object=state->object;
            if(object->_context&&object->_context!=self)fail(@"Undo object was moved into another context");
            NSDictionary *record=undoRecord(self,object,store);
            BOOL active=object->_context==self&&!object->_deleted;
            if(!state->lifecycle&&!active)fail(@"Undo property object's lifetime no longer matches");
            if(object->_context==self&&!object->_inserted&&!object.objectID.isTemporaryID&&!record)
                fail(@"Undo cannot resurrect an object removed by another store writer");
            if(object->_context==nil&&record)fail(@"Undo object identity was reused by another store writer");
            if(state->active) {
                NSArray *names=state->lifecycle?object.entity.relationshipsByName.allKeys:state->keys.allObjects;
                for(NSString *name in names)for(NSManagedObject *target in state->relationships[name]) {
                    MineCDUndoState *destination=batch->states[undoObjectKey(target)];
                    if(destination&&destination->lifecycle&&destination->active)continue;
                    if(target->_context!=self||target->_deleted)fail(@"Undo relationship destination is no longer available");
                }
            }
            MineCDUndoState *reverse=captureUndoState(inverse,object,state->lifecycle,state->uninsert,nil);
            [reverse->keys unionSet:state->keys];reverse->uninsert=state->uninsert;
        }
        if(!inverse->states.count)return;
        registerUndoBatch(self,inverse);_undoReplayBatch=inverse;
        /* First restore every active lifetime; no relationship can resolve an
           endpoint while only half of a deleted graph has been registered. */
        for(MineCDUndoState *state in batch->states.allValues)if(state->active&&state->lifecycle) {
            NSManagedObject *object=state->object;NSDictionary *record=undoRecord(self,object,store);
            BOOL detached=object->_context==nil;
            if(detached){object->_context=self;registerObject(self,object,MineCDIdentityKey(object.objectID));}
            object->_mineFault=NO;object->_mineInaccessibleFault=NO;object->_deleted=NO;[_deleted removeObject:object];[_pendingDeleted removeObject:object];[_undoDeleteOrigins removeObjectForKey:object];
            object->_inserted=!record;
            if(object->_inserted){[_inserted addObject:object];[_pendingInserted addObject:object];}
            else{[_inserted removeObject:object];[_pendingInserted removeObject:object];[_pendingRefreshed addObject:object];}
        }
        for(MineCDUndoState *state in batch->states.allValues)if(state->active||(state->uninsert&&state->object->_context==self&&!state->object->_deleted)) {
            NSManagedObject *object=state->object;
            NSArray *names=state->lifecycle?object.entity.attributesByName.allKeys:state->keys.allObjects;
            for(NSString *name in names)if(object.entity.attributesByName[name])[object setValue:state->values[name] forKey:name];
        }
        for(MineCDUndoState *state in batch->states.allValues)if(state->active||(state->uninsert&&state->object->_context==self&&!state->object->_deleted)) {
            NSManagedObject *object=state->object;
            NSArray *names=state->lifecycle?object.entity.relationshipsByName.allKeys:state->keys.allObjects;
            for(NSString *name in names) {
                NSRelationshipDescription *relation=object.entity.relationshipsByName[name];if(!relation)continue;
                id objects=state->relationships[name];
                if(relation.isOrdered)[object setValue:objects?:@[] forKey:name];
                else{NSSet *set=objects?:[NSSet set];[object setValue:relation.isToMany?set:set.anyObject forKey:name];}
            }
            if(!object->_inserted)[self mineChanged:object];
        }
        for(MineCDUndoState *state in batch->states.allValues)if(!state->active) {
            NSManagedObject *object=state->object;
            if(object->_context==self&&!object->_deleted)[self deleteObject:object];
        }
        for(MineCDUndoState *changed in inverse->states.allValues) {
            NSManagedObject *object=changed->object;
            if(object->_context==self&&!object->_inserted&&!object->_deleted&&![_pendingRefreshed containsObject:object])[_pendingUpdated addObject:object];
        }
        [self processPendingChanges];
        [inverse prune];if(!inverse->states.count)[_undoManager removeAllActionsWithTarget:inverse];
    } @finally {_undoReplayBatch=nil;[inverse release];[_coordinator unlock];}
}
@end
