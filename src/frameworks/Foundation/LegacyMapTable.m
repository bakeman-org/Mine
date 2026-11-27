/* SPDX-License-Identifier: MIT -- original callback map built over the shared ObjC runtime. */
#import <Foundation/Foundation.h>
#import "FoundationPrivate.h"
#include <stdlib.h>
#include <stdint.h>
#include <string.h>
static NSUInteger pointerHash(NSMapTable *table,const void *p){(void)table;uintptr_t x=(uintptr_t)p;x^=x>>33;x*=UINT64_C(0xff51afd7ed558ccd);x^=x>>33;return x;}
static BOOL pointerEqual(NSMapTable *table,const void *a,const void *b){(void)table;return a==b;}
static NSUInteger objectHash(NSMapTable *table,const void *p){(void)table;return [(id)p hash];}
static BOOL objectEqual(NSMapTable *table,const void *a,const void *b){(void)table;return a==b||[(id)a isEqual:(id)b];}
static void objectRetain(NSMapTable *table,const void *p){(void)table;[(id)p retain];}
static void objectRelease(NSMapTable *table,void *p){(void)table;[(id)p release];}
static void pointerRelease(NSMapTable *table,void *p){(void)table;free(p);}
static NSString *objectDescription(NSMapTable *table,const void *p){(void)table;return [(id)p description];}
static NSString *pointerDescription(NSMapTable *table,const void *p){(void)table;return [NSString stringWithFormat:@"%p",p];}
static NSString *integerDescription(NSMapTable *table,const void *p){(void)table;return [NSString stringWithFormat:@"%ld",(long)(intptr_t)p];}
const NSMapTableKeyCallBacks NSIntegerMapKeyCallBacks={pointerHash,pointerEqual,NULL,NULL,integerDescription,NSNotAnIntegerMapKey};
const NSMapTableKeyCallBacks NSIntMapKeyCallBacks={pointerHash,pointerEqual,NULL,NULL,integerDescription,NSNotAnIntMapKey};
const NSMapTableKeyCallBacks NSNonOwnedPointerMapKeyCallBacks={pointerHash,pointerEqual,NULL,NULL,pointerDescription,NSNotAPointerMapKey};
const NSMapTableKeyCallBacks NSNonOwnedPointerOrNullMapKeyCallBacks={pointerHash,pointerEqual,NULL,NULL,pointerDescription,(const void *)UINTPTR_MAX};
const NSMapTableKeyCallBacks NSNonRetainedObjectMapKeyCallBacks={objectHash,objectEqual,NULL,NULL,objectDescription,NULL};
const NSMapTableKeyCallBacks NSObjectMapKeyCallBacks={objectHash,objectEqual,objectRetain,objectRelease,objectDescription,NULL};
const NSMapTableKeyCallBacks NSOwnedPointerMapKeyCallBacks={pointerHash,pointerEqual,NULL,pointerRelease,pointerDescription,NULL};
const NSMapTableValueCallBacks NSIntegerMapValueCallBacks={NULL,NULL,integerDescription},NSIntMapValueCallBacks={NULL,NULL,integerDescription},NSNonOwnedPointerMapValueCallBacks={NULL,NULL,pointerDescription},NSNonRetainedObjectMapValueCallBacks={NULL,NULL,objectDescription},NSObjectMapValueCallBacks={objectRetain,objectRelease,objectDescription},NSOwnedPointerMapValueCallBacks={NULL,pointerRelease,pointerDescription};
typedef struct MineLegacyMapEntry {struct MineLegacyMapEntry *next;NSUInteger hash;const void *key,*value;} MineLegacyMapEntry;
@interface MineLegacyMapTable:NSMapTable {
@public NSMapTableKeyCallBacks keyCallbacks;NSMapTableValueCallBacks valueCallbacks;MineLegacyMapEntry **buckets;NSUInteger capacity,itemCount,mutation;
    NSHashTable *hashOwner;
}
- (instancetype)initWithKeys:(NSMapTableKeyCallBacks)keys values:(NSMapTableValueCallBacks)values capacity:(NSUInteger)requested;
@end
@interface NSMapTable (MineCMapOperations)
- (BOOL)mineMapMemberForKey:(const void *)key storedKey:(void **)storedKey value:(void **)value;
- (NSMapTable *)mineCopyMapTableWithZone:(NSZone *)zone;
- (NSString *)mineMapDescription;
@end
static MineLegacyMapTable *legacy(NSMapTable *table){if(![table isKindOfClass:MineLegacyMapTable.class])mineRaise(NSInvalidArgumentException,@"Legacy callback map API needs a callback-configured NSMapTable");return (MineLegacyMapTable *)table;}
static NSUInteger hash(MineLegacyMapTable *table,const void *key){return table->keyCallbacks.hash?table->keyCallbacks.hash(table,key):pointerHash(table,key);}
static MineLegacyMapEntry **find(MineLegacyMapTable *table,const void *key,NSUInteger h){MineLegacyMapEntry **link=table->buckets+(h&(table->capacity-1));while(*link){if((*link)->hash==h&&(table->keyCallbacks.isEqual?table->keyCallbacks.isEqual(table,(*link)->key,key):(*link)->key==key))break;link=&(*link)->next;}return link;}
static void resize(MineLegacyMapTable *table,NSUInteger capacity){if(capacity>SIZE_MAX/sizeof(MineLegacyMapEntry *))mineRaise(NSMallocException,@"Map capacity exceeds address space");MineLegacyMapEntry **buckets=calloc(capacity,sizeof(*buckets));if(!buckets)mineRaise(NSMallocException,@"Map allocation failed");for(NSUInteger i=0;i<table->capacity;++i){MineLegacyMapEntry *entry=table->buckets[i];while(entry){MineLegacyMapEntry *next=entry->next;NSUInteger slot=entry->hash&(capacity-1);entry->next=buckets[slot];buckets[slot]=entry;entry=next;}}free(table->buckets);table->buckets=buckets;table->capacity=capacity;}
static void releaseEntry(MineLegacyMapTable *table,MineLegacyMapEntry *entry){@try{if(table->keyCallbacks.release)table->keyCallbacks.release(table,(void *)entry->key);}@finally{if(table->valueCallbacks.release)table->valueCallbacks.release(table,(void *)entry->value);free(entry);}}
static void insert(MineLegacyMapTable *table,const void *key,const void *value,BOOL absent){if(key==table->keyCallbacks.notAKeyMarker)mineRaise(NSInvalidArgumentException,@"The not-a-key marker cannot be inserted");NSUInteger h=hash(table,key);MineLegacyMapEntry **link=find(table,key,h);if(*link){if(absent)mineRaise(NSInvalidArgumentException,@"Known-absent map insertion found an existing key");if(table->valueCallbacks.retain)table->valueCallbacks.retain(table,value);const void *old=(*link)->value;(*link)->value=value;++table->mutation;if(table->valueCallbacks.release)table->valueCallbacks.release(table,(void *)old);return;}if(table->itemCount>=table->capacity*3/4){if(table->capacity>SIZE_MAX/2)mineRaise(NSMallocException,@"Map capacity exceeds address space");resize(table,table->capacity*2);link=find(table,key,h);}MineLegacyMapEntry *entry=calloc(1,sizeof(*entry));if(!entry)mineRaise(NSMallocException,@"Map entry allocation failed");BOOL held=NO;@try{if(table->keyCallbacks.retain){table->keyCallbacks.retain(table,key);held=YES;}if(table->valueCallbacks.retain)table->valueCallbacks.retain(table,value);}@catch(id exception){if(held&&table->keyCallbacks.release)table->keyCallbacks.release(table,(void *)key);free(entry);@throw;}entry->key=key;entry->value=value;entry->hash=h;entry->next=*link;*link=entry;++table->itemCount;++table->mutation;}
@implementation MineLegacyMapTable
- (instancetype)initWithKeys:(NSMapTableKeyCallBacks)keys values:(NSMapTableValueCallBacks)values capacity:(NSUInteger)requested{if((self=[super initWithKeyOptions:0 valueOptions:0 capacity:0])){keyCallbacks=keys;valueCallbacks=values;NSUInteger size=16;while(size<requested){if(size>SIZE_MAX/2){[self release];mineRaise(NSMallocException,@"Map capacity exceeds address space");}size*=2;}@try{resize(self,size);}@catch(id exception){[self release];@throw;}}return self;}
- (NSUInteger)count{return itemCount;}
- (id)objectForKey:(id)key{return (id)NSMapGet(self,key);}
- (void)setObject:(id)value forKey:(id)key{if(value)NSMapInsert(self,key,value);else NSMapRemove(self,key);}
- (void)removeObjectForKey:(id)key{NSMapRemove(self,key);}
- (void)removeAllObjects{NSResetMapTable(self);}
- (NSEnumerator *)keyEnumerator{return [NSAllMapTableKeys(self) objectEnumerator];}
- (NSEnumerator *)objectEnumerator{return [NSAllMapTableValues(self) objectEnumerator];}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id [])objects count:(NSUInteger)limit{state->itemsPtr=objects;state->mutationsPtr=&mutation;NSUInteger out=0,bucket=state->state;MineLegacyMapEntry *entry=(MineLegacyMapEntry *)(uintptr_t)state->extra[0];while(out<limit){while(!entry&&bucket<capacity)entry=buckets[bucket++];if(!entry)break;objects[out++]=(id)entry->key;entry=entry->next;}state->state=bucket;state->extra[0]=(unsigned long)(uintptr_t)entry;return out;}
- (NSString *)description{return NSStringFromMapTable(self);}
- (void)dealloc{NSResetMapTable(self);free(buckets);[super dealloc];}
@end
NSMapTable *NSCreateMapTable(NSMapTableKeyCallBacks keys,NSMapTableValueCallBacks values,NSUInteger capacity){return [[MineLegacyMapTable alloc]initWithKeys:keys values:values capacity:capacity];}
NSMapTable *NSCreateMapTableWithZone(NSMapTableKeyCallBacks keys,NSMapTableValueCallBacks values,NSUInteger capacity,NSZone *zone){(void)zone;return NSCreateMapTable(keys,values,capacity);}
void NSFreeMapTable(NSMapTable *table){[table release];}
void NSResetMapTable(NSMapTable *raw){if(!raw)return;if(![raw isKindOfClass:MineLegacyMapTable.class]){[raw removeAllObjects];return;}MineLegacyMapTable *table=legacy(raw);for(NSUInteger i=0;i<table->capacity;++i){MineLegacyMapEntry *entry=table->buckets[i];table->buckets[i]=NULL;while(entry){MineLegacyMapEntry *next=entry->next;--table->itemCount;releaseEntry(table,entry);entry=next;}}++table->mutation;}
NSUInteger NSCountMapTable(NSMapTable *table){return [table count];}
void *NSMapGet(NSMapTable *raw,const void *key){if(!raw)return NULL;if(![raw isKindOfClass:MineLegacyMapTable.class])return (void *)[raw objectForKey:(id)key];MineLegacyMapTable *table=legacy(raw);MineLegacyMapEntry *entry=*find(table,key,hash(table,key));return entry?(void *)entry->value:NULL;}
BOOL NSMapMember(NSMapTable *raw,const void *key,void **storedKey,void **storedValue){if(!raw)return NO;if(![raw isKindOfClass:MineLegacyMapTable.class])return [raw mineMapMemberForKey:key storedKey:storedKey value:storedValue];MineLegacyMapTable *table=legacy(raw);MineLegacyMapEntry *entry=*find(table,key,hash(table,key));if(!entry)return NO;if(storedKey)*storedKey=(void *)entry->key;if(storedValue)*storedValue=(void *)entry->value;return YES;}
void NSMapInsert(NSMapTable *raw,const void *key,const void *value){if([raw isKindOfClass:MineLegacyMapTable.class])insert(legacy(raw),key,value,NO);else{if(!key)mineRaise(NSInvalidArgumentException,@"An object map cannot contain a null key");[raw setObject:(id)value forKey:(id)key];}}
void NSMapInsertKnownAbsent(NSMapTable *raw,const void *key,const void *value){if([raw isKindOfClass:MineLegacyMapTable.class])insert(legacy(raw),key,value,YES);else{if(NSMapMember(raw,key,NULL,NULL))mineRaise(NSInvalidArgumentException,@"Known-absent map insertion found an existing key");NSMapInsert(raw,key,value);}}
void *NSMapInsertIfAbsent(NSMapTable *raw,const void *key,const void *value){void *stored=NULL;if(NSMapMember(raw,key,NULL,&stored))return stored;NSMapInsertKnownAbsent(raw,key,value);return NULL;}
void NSMapRemove(NSMapTable *raw,const void *key){if(!raw)return;if(![raw isKindOfClass:MineLegacyMapTable.class]){[raw removeObjectForKey:(id)key];return;}MineLegacyMapTable *table=legacy(raw);MineLegacyMapEntry **link=find(table,key,hash(table,key));if(!*link)return;MineLegacyMapEntry *entry=*link;*link=entry->next;--table->itemCount;++table->mutation;releaseEntry(table,entry);}
NSMapTable *NSCopyMapTableWithZone(NSMapTable *raw,NSZone *zone){if(![raw isKindOfClass:MineLegacyMapTable.class])return [raw mineCopyMapTableWithZone:zone];MineLegacyMapTable *table=legacy(raw);NSMapTable *copy=NSCreateMapTableWithZone(table->keyCallbacks,table->valueCallbacks,table->itemCount,zone);@try{for(NSUInteger i=0;i<table->capacity;++i)for(MineLegacyMapEntry *entry=table->buckets[i];entry;entry=entry->next)NSMapInsert(copy,entry->key,entry->value);}@catch(id exception){NSFreeMapTable(copy);@throw;}return copy;}
BOOL NSCompareMapTables(NSMapTable *a,NSMapTable *b){if(a==b)return YES;if([a count]!=[b count])return NO;NSMapEnumerator iterator=NSEnumerateMapTable(a);void *key,*value;BOOL same=YES;while(NSNextMapEnumeratorPair(&iterator,&key,&value)){void *other;if(!NSMapMember(b,key,NULL,&other)||other!=value){same=NO;break;}}NSEndMapTableEnumeration(&iterator);return same;}
NSArray *NSAllMapTableKeys(NSMapTable *raw){if(![raw isKindOfClass:MineLegacyMapTable.class])return [[raw keyEnumerator] allObjects];MineLegacyMapTable *table=legacy(raw);NSMutableArray *items=[NSMutableArray array];for(NSUInteger i=0;i<table->capacity;++i)for(MineLegacyMapEntry *entry=table->buckets[i];entry;entry=entry->next)if(entry->key)[items addObject:(id)entry->key];return items;}
NSArray *NSAllMapTableValues(NSMapTable *raw){if(![raw isKindOfClass:MineLegacyMapTable.class])return [[raw objectEnumerator] allObjects];MineLegacyMapTable *table=legacy(raw);NSMutableArray *items=[NSMutableArray array];for(NSUInteger i=0;i<table->capacity;++i)for(MineLegacyMapEntry *entry=table->buckets[i];entry;entry=entry->next)if(entry->value)[items addObject:(id)entry->value];return items;}
NSString *NSStringFromMapTable(NSMapTable *raw){if(![raw isKindOfClass:MineLegacyMapTable.class])return [raw mineMapDescription];MineLegacyMapTable *table=legacy(raw);NSMutableString *description=[NSMutableString stringWithString:@"{\n"];for(NSUInteger i=0;i<table->capacity;++i)for(MineLegacyMapEntry *entry=table->buckets[i];entry;entry=entry->next){NSString *key=table->keyCallbacks.describe?table->keyCallbacks.describe(table,entry->key):pointerDescription(table,entry->key);NSString *value=table->valueCallbacks.describe?table->valueCallbacks.describe(table,entry->value):pointerDescription(table,entry->value);[description appendFormat:@"    %@ = %@;\n",key,value];}[description appendString:@"}"];return description;}

@interface NSMapTable (MineCMapEnumeration)
- (NSMapEnumerator)mineEnumerateMap;
- (BOOL)mineNextMapPair:(NSMapEnumerator *)enumerator key:(void **)key value:(void **)value;
@end
@interface NSHashTable (MineCHashEnumeration)
- (NSHashEnumerator)mineEnumerateHash;
- (void *)mineNextHashItem:(NSHashEnumerator *)enumerator;
- (NSHashTable *)mineCopyHashTableWithZone:(NSZone *)zone;
@end

@implementation MineLegacyMapTable (CEnumeration)
- (NSMapEnumerator)mineEnumerateMap {
    return (NSMapEnumerator){0, 0, self};
}
- (BOOL)mineNextMapPair:(NSMapEnumerator *)enumerator key:(void **)key value:(void **)value {
    MineLegacyMapEntry *entry = (MineLegacyMapEntry *)(uintptr_t)enumerator->_si;
    while (!entry && enumerator->_pi < capacity)
        entry = buckets[enumerator->_pi++];
    if (!entry) return NO;
    enumerator->_si = (NSUInteger)(uintptr_t)entry->next;
    if (key) *key = (void *)entry->key;
    if (value) *value = (void *)entry->value;
    return YES;
}
@end

NSMapEnumerator NSEnumerateMapTable(NSMapTable *table) {
    return table ? [table mineEnumerateMap] : (NSMapEnumerator){0};
}
BOOL NSNextMapEnumeratorPair(NSMapEnumerator *enumerator, void **key, void **value) {
    if (key) *key = NULL;
    if (value) *value = NULL;
    return enumerator && [(NSMapTable *)enumerator->_bs mineNextMapPair:enumerator key:key value:value];
}
void NSEndMapTableEnumeration(NSMapEnumerator *enumerator) {
    if (enumerator) *enumerator = (NSMapEnumerator){0};
}

static NSUInteger hashPointer(NSHashTable *table, const void *value) {
    return pointerHash(nil, value);
}
static BOOL equalPointers(NSHashTable *table, const void *first, const void *second) { return first == second; }
static NSUInteger hashObject(NSHashTable *table, const void *value) { return [(id)value hash]; }
static BOOL equalObjects(NSHashTable *table, const void *first, const void *second) {
    return first == second || [(id)first isEqual:(id)second];
}
static void holdObject(NSHashTable *table, const void *value) { [(id)value retain]; }
static void dropObject(NSHashTable *table, void *value) { [(id)value release]; }
static void dropPointer(NSHashTable *table, void *value) { free(value); }
static NSString *describeObject(NSHashTable *table, const void *value) { return [(id)value description]; }
static NSString *describePointer(NSHashTable *table, const void *value) { return pointerDescription(nil, value); }
static NSString *describeInteger(NSHashTable *table, const void *value) { return integerDescription(nil, value); }
static NSUInteger hashStruct(NSHashTable *table, const void *value) {
    int firstMember = 0;
    if (value) memcpy(&firstMember, value, sizeof(firstMember));
    return hashPointer(table, (const void *)(intptr_t)firstMember);
}
static BOOL equalStructs(NSHashTable *table, const void *first, const void *second) {
    return first == second || (first && second && !memcmp(first, second, sizeof(int)));
}
const NSHashTableCallBacks NSIntegerHashCallBacks = {hashPointer,equalPointers,NULL,NULL,describeInteger};
const NSHashTableCallBacks NSIntHashCallBacks = {hashPointer,equalPointers,NULL,NULL,describeInteger};
const NSHashTableCallBacks NSNonOwnedPointerHashCallBacks = {hashPointer,equalPointers,NULL,NULL,describePointer};
const NSHashTableCallBacks NSOwnedPointerHashCallBacks = {hashPointer,equalPointers,NULL,dropPointer,describePointer};
const NSHashTableCallBacks NSNonRetainedObjectHashCallBacks = {hashObject,equalObjects,NULL,NULL,describeObject};
const NSHashTableCallBacks NSObjectHashCallBacks = {hashObject,equalObjects,holdObject,dropObject,describeObject};
const NSHashTableCallBacks NSOwnedObjectIdentityHashCallBacks = {hashPointer,equalPointers,NULL,dropObject,describeObject};
const NSHashTableCallBacks NSPointerToStructHashCallBacks = {hashStruct,equalStructs,NULL,NULL,describePointer};

@interface MineLegacyHashTable : NSHashTable {
@public
    NSHashTableCallBacks callbacks;
    MineLegacyMapTable *map;
}
- (instancetype)initWithCallbacks:(NSHashTableCallBacks)callbacks capacity:(NSUInteger)capacity;
- (void *)mineInsertPointer:(const void *)pointer onlyIfAbsent:(BOOL)onlyIfAbsent knownAbsent:(BOOL)knownAbsent;
@end
static NSUInteger hashKey(NSMapTable *table, const void *key) {
    MineLegacyHashTable *owner = (MineLegacyHashTable *)((MineLegacyMapTable *)table)->hashOwner;
    return owner->callbacks.hash ? owner->callbacks.hash(owner, key) : hashPointer(owner, key);
}
static BOOL equalHashKeys(NSMapTable *table, const void *first, const void *second) {
    MineLegacyHashTable *owner = (MineLegacyHashTable *)((MineLegacyMapTable *)table)->hashOwner;
    return owner->callbacks.isEqual ? owner->callbacks.isEqual(owner,first,second) : first == second;
}
static void retainHashKey(NSMapTable *table, const void *key) {
    MineLegacyHashTable *owner = (MineLegacyHashTable *)((MineLegacyMapTable *)table)->hashOwner;
    if (owner->callbacks.retain) owner->callbacks.retain(owner,key);
}
static void releaseHashKey(NSMapTable *table, void *key) {
    MineLegacyHashTable *owner = (MineLegacyHashTable *)((MineLegacyMapTable *)table)->hashOwner;
    if (owner->callbacks.release) owner->callbacks.release(owner,key);
}
@implementation MineLegacyHashTable
- (instancetype)initWithCallbacks:(NSHashTableCallBacks)functions capacity:(NSUInteger)capacity {
    if ((self = [super initWithOptions:0 capacity:0])) {
        callbacks = functions;
        NSMapTableKeyCallBacks keys = {hashKey,equalHashKeys,retainHashKey,releaseHashKey,NULL,NULL};
        @try {
            map = (MineLegacyMapTable *)NSCreateMapTable(keys, NSNonOwnedPointerMapValueCallBacks, capacity);
            map->hashOwner = self;
        } @catch (id exception) {
            [self release];
            @throw;
        }
    }
    return self;
}
- (NSUInteger)count { return map->itemCount; }
- (id)member:(id)object { return (id)NSMapGet(map, object); }
- (BOOL)containsObject:(id)object { return NSMapGet(map, object) != NULL; }
- (void)removeObject:(id)object { NSMapRemove(map, object); }
- (void)removeAllObjects { NSResetMapTable(map); }
- (void)addObject:(id)object {
    if (object) [self mineInsertPointer:object onlyIfAbsent:YES knownAbsent:NO];
}
- (id)anyObject {
    NSHashEnumerator enumerator = NSEnumerateHashTable(self);
    return (id)NSNextHashEnumeratorItem(&enumerator);
}
- (NSArray *)allObjects { return NSAllMapTableKeys(map); }
- (NSEnumerator *)objectEnumerator { return [[self allObjects] objectEnumerator]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id [])objects count:(NSUInteger)count {
    return [map countByEnumeratingWithState:state objects:objects count:count];
}
- (NSHashEnumerator)mineEnumerateHash {
    return (NSHashEnumerator){0, 0, self};
}
- (void *)mineNextHashItem:(NSHashEnumerator *)enumerator {
    NSMapEnumerator mapEnumeration = {enumerator->_pi, enumerator->_si, map};
    void *pointer = NULL;
    [map mineNextMapPair:&mapEnumeration key:&pointer value:NULL];
    enumerator->_pi = mapEnumeration._pi;
    enumerator->_si = mapEnumeration._si;
    return pointer;
}
- (void *)mineInsertPointer:(const void *)pointer onlyIfAbsent:(BOOL)onlyIfAbsent knownAbsent:(BOOL)knownAbsent {
    NSUInteger h = hash(map,pointer);
    MineLegacyMapEntry *entry = *find(map,pointer,h);
    if (!entry) {
        insert(map,pointer,pointer,YES);
        return NULL;
    }
    if (knownAbsent) mineRaise(NSInvalidArgumentException, @"Known-absent hash insertion found an existing item");
    if (onlyIfAbsent || entry->key == pointer) return (void *)entry->key;
    retainHashKey(map,pointer);
    void *previous = (void *)entry->key;
    entry->key = entry->value = pointer;
    ++map->mutation;
    releaseHashKey(map,previous);
    return NULL;
}
- (NSHashTable *)mineCopyHashTableWithZone:(NSZone *)zone {
    (void)zone;
    NSHashTableCallBacks copiedCallbacks = callbacks;
    if (!copiedCallbacks.retain && copiedCallbacks.release == dropObject)
        copiedCallbacks.retain = holdObject;
    else if (!copiedCallbacks.retain)
        copiedCallbacks.release = NULL;
    MineLegacyHashTable *copy = [[MineLegacyHashTable alloc] initWithCallbacks:copiedCallbacks capacity:self.count];
    @try {
        NSHashEnumerator enumerator = NSEnumerateHashTable(self);
        for (void *pointer; (pointer = NSNextHashEnumeratorItem(&enumerator));)
            NSHashInsertKnownAbsent(copy, pointer);
    } @catch (id exception) {
        [copy release];
        @throw;
    }
    return copy;
}
- (NSString *)description {
    NSMutableString *output = [NSMutableString stringWithString:@"{\n"];
    NSHashEnumerator enumerator = NSEnumerateHashTable(self);
    for (void *pointer; (pointer = NSNextHashEnumeratorItem(&enumerator));) {
        NSString *item = callbacks.describe ? callbacks.describe(self,pointer) : describePointer(self,pointer);
        [output appendFormat:@"    %@\n",item];
    }
    [output appendString:@"}"];
    return output;
}
- (void)dealloc {
    [map release];
    [super dealloc];
}
@end

NSHashTable *NSCreateHashTableWithZone(NSHashTableCallBacks callbacks, NSUInteger capacity, NSZone *zone) {
    (void)zone;
    return [[MineLegacyHashTable alloc] initWithCallbacks:callbacks capacity:capacity];
}
NSHashTable *NSCreateHashTable(NSHashTableCallBacks callbacks, NSUInteger capacity) {
    return NSCreateHashTableWithZone(callbacks,capacity,NULL);
}
NSHashTable *NSCopyHashTableWithZone(NSHashTable *table, NSZone *zone) { return [table mineCopyHashTableWithZone:zone]; }
void NSFreeHashTable(NSHashTable *table) { [table release]; }
void NSResetHashTable(NSHashTable *table) { [table removeAllObjects]; }
NSUInteger NSCountHashTable(NSHashTable *table) { return table.count; }
void *NSHashGet(NSHashTable *table, const void *pointer) { return pointer ? (void *)[table member:(id)pointer] : NULL; }
static void *insertHash(NSHashTable *table, const void *pointer, BOOL onlyIfAbsent, BOOL knownAbsent) {
    if (!pointer) mineRaise(NSInvalidArgumentException, @"A null pointer cannot be inserted in a hash table");
    if ([table isKindOfClass:MineLegacyHashTable.class])
        return [(MineLegacyHashTable *)table mineInsertPointer:pointer onlyIfAbsent:onlyIfAbsent knownAbsent:knownAbsent];
    id old = [table member:(id)pointer];
    if (old && knownAbsent) mineRaise(NSInvalidArgumentException, @"Known-absent hash insertion found an existing item");
    if (old && onlyIfAbsent) return (void *)old;
    if (old != (id)pointer) {
        if (old) [table removeObject:old];
        [table addObject:(id)pointer];
    }
    return NULL;
}
void NSHashInsert(NSHashTable *table, const void *pointer) { (void)insertHash(table,pointer,NO,NO); }
void NSHashInsertKnownAbsent(NSHashTable *table, const void *pointer) { (void)insertHash(table,pointer,NO,YES); }
void *NSHashInsertIfAbsent(NSHashTable *table, const void *pointer) { return insertHash(table,pointer,YES,NO); }
void NSHashRemove(NSHashTable *table, const void *pointer) { if (pointer) [table removeObject:(id)pointer]; }
NSHashEnumerator NSEnumerateHashTable(NSHashTable *table) {
    return table ? [table mineEnumerateHash] : (NSHashEnumerator){0};
}
void *NSNextHashEnumeratorItem(NSHashEnumerator *enumerator) {
    return enumerator ? [(NSHashTable *)enumerator->_bs mineNextHashItem:enumerator] : NULL;
}
void NSEndHashTableEnumeration(NSHashEnumerator *enumerator) {
    if (enumerator) *enumerator = (NSHashEnumerator){0};
}
BOOL NSCompareHashTables(NSHashTable *first, NSHashTable *second) {
    if (first == second) return YES;
    if (!first || !second || first.count != second.count) return NO;
    NSHashEnumerator enumerator = NSEnumerateHashTable(first);
    for (void *pointer; (pointer = NSNextHashEnumeratorItem(&enumerator));)
        if (!NSHashGet(second,pointer)) return NO;
    return YES;
}
NSString *NSStringFromHashTable(NSHashTable *table) { return table.description; }
NSArray *NSAllHashTableObjects(NSHashTable *table) { return table.allObjects; }
