/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CoreFoundation.h>
#import "CFPrivate.h"
#import <Foundation/NSDictionary.h>
#import <Foundation/NSException.h>
#include <stdlib.h>
#include <string.h>

static const void *typeRetain(CFAllocatorRef allocator,const void *value) { (void)allocator;return CFRetain(value); }
static void typeRelease(CFAllocatorRef allocator,const void *value) { (void)allocator;CFRelease(value); }
static CFStringRef typeDescription(const void *value) { return (CFStringRef)[[(id)value description] copy]; }
static Boolean typeEqual(const void *a,const void *b) { return [(id)a isEqual:(id)b]; }
static CFHashCode typeHash(const void *value) { return [(id)value hash]; }
/* Public string-key callbacks snapshot mutable strings instead of retaining them. */
static const void *stringKeyCopy(CFAllocatorRef allocator,const void *value) {
    (void)allocator;return [(id)value copy];
}
const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks={0,typeRetain,typeRelease,typeDescription,typeEqual,typeHash};
const CFDictionaryKeyCallBacks kCFCopyStringDictionaryKeyCallBacks={0,stringKeyCopy,typeRelease,typeDescription,typeEqual,typeHash};
const CFDictionaryValueCallBacks kCFTypeDictionaryValueCallBacks={0,typeRetain,typeRelease,typeDescription,typeEqual};
static void dictionaryError(NSString *reason) { [[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil] raise]; }
typedef struct { const void *key,*value; } DictionaryEntry;

/* CF owns the pointer pairs through its copied callback tables. Foundation's
 * object-key/value primitives work for CFType contents without copying keys.
 * Raw-pointer dictionaries use the CF APIs, not Foundation object arrays. */
@interface MineCFDictionary : NSMutableDictionary {
@public
    CFDictionaryKeyCallBacks keyCallbacks;
    CFDictionaryValueCallBacks valueCallbacks;
    CFAllocatorRef allocator;
    DictionaryEntry *pairs;
    NSUInteger size,capacity;
    unsigned long generation;
    BOOL mutable;
}
- (NSUInteger)mineIndex:(const void *)key;
- (void)mineSet:(const void *)value key:(const void *)key addOnly:(BOOL)addOnly;
@end
@implementation MineCFDictionary
- (NSUInteger)count { return size; }
- (NSUInteger)mineIndex:(const void *)key {
    for(NSUInteger i=0;i<size;i++)
        if(pairs[i].key==key || (keyCallbacks.equal && keyCallbacks.equal(pairs[i].key,key)))return i;
    return NSNotFound;
}
- (id)objectForKey:(id)key {
    NSUInteger i=[self mineIndex:key];return i==NSNotFound ? nil : (id)pairs[i].value;
}
- (void)mineSet:(const void *)value key:(const void *)key addOnly:(BOOL)addOnly {
    if(!mutable)dictionaryError(@"Cannot mutate immutable CFDictionary");
    NSUInteger i=[self mineIndex:key];
    if(i!=NSNotFound) {
        if(addOnly)return;
        const void *held=valueCallbacks.retain?valueCallbacks.retain(allocator,value):value;
        const void *old=pairs[i].value;pairs[i].value=held;++generation;
        if(valueCallbacks.release)valueCallbacks.release(allocator,old);
        return;
    }
    if(size==capacity) {
        NSUInteger next=capacity?capacity*2:4;
        if(next<capacity || next>SIZE_MAX/sizeof(*pairs))dictionaryError(@"CFDictionary capacity overflow");
        void *storage=realloc(pairs,next*sizeof(*pairs));
        if(!storage)dictionaryError(@"Cannot allocate CFDictionary storage");
        pairs=storage;capacity=next;
    }
    const void *heldKey=keyCallbacks.retain?keyCallbacks.retain(allocator,key):key;
    const void *heldValue=NULL;
    @try { heldValue=valueCallbacks.retain?valueCallbacks.retain(allocator,value):value; }
    @catch(id error) { if(keyCallbacks.release)keyCallbacks.release(allocator,heldKey);@throw; }
    pairs[size++]=(DictionaryEntry){heldKey,heldValue};++generation;
}
- (void)setObject:(id)value forKey:(id)key {
    if(!value || !key)dictionaryError(@"Foundation dictionary requires object key and value");
    [self mineSet:value key:key addOnly:NO];
}
- (void)removeObjectForKey:(id)key {
    if(!mutable)dictionaryError(@"Cannot mutate immutable CFDictionary");
    NSUInteger i=[self mineIndex:key];if(i==NSNotFound)return;
    DictionaryEntry old=pairs[i];--size;++generation;
    memmove(pairs+i,pairs+i+1,(size-i)*sizeof(*pairs));
    if(keyCallbacks.release)keyCallbacks.release(allocator,old.key);
    if(valueCallbacks.release)valueCallbacks.release(allocator,old.value);
}
- (void)removeAllObjects {
    if(!mutable)dictionaryError(@"Cannot mutate immutable CFDictionary");
    DictionaryEntry *old=pairs;NSUInteger count=size;
    pairs=NULL;size=capacity=0;++generation;
    @try {
        for(NSUInteger i=0;i<count;i++) {
            if(keyCallbacks.release)keyCallbacks.release(allocator,old[i].key);
            if(valueCallbacks.release)valueCallbacks.release(allocator,old[i].value);
        }
    } @finally { free(old); }
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id[])buffer count:(NSUInteger)length {
    NSUInteger i=state->state,n=i<size?size-i:0;if(n>length)n=length;
    state->mutationsPtr=&generation;state->itemsPtr=buffer;
    for(NSUInteger j=0;j<n;j++)buffer[j]=(id)pairs[i+j].key;
    state->state=i+n;return n;
}
- (BOOL)isEqualToDictionary:(NSDictionary *)other {
    if((id)other==self)return YES;
    if(!other || other.count!=size)return NO;
    for(NSUInteger i=0;i<size;i++) {
        const void *value=NULL;
        if(!CFDictionaryGetValueIfPresent((CFDictionaryRef)other,pairs[i].key,&value))return NO;
        if(pairs[i].value!=value && (!valueCallbacks.equal || !valueCallbacks.equal(pairs[i].value,value)))return NO;
    }
    return YES;
}
- (id)copyWithZone:(NSZone *)zone { (void)zone;return (id)CFDictionaryCreateCopy(NULL,(CFDictionaryRef)self); }
- (id)mutableCopyWithZone:(NSZone *)zone { (void)zone;return (id)CFDictionaryCreateMutableCopy(NULL,0,(CFDictionaryRef)self); }
- (void)dealloc {
    for(NSUInteger i=0;i<size;i++) {
        if(keyCallbacks.release)keyCallbacks.release(allocator,pairs[i].key);
        if(valueCallbacks.release)valueCallbacks.release(allocator,pairs[i].value);
    }
    free(pairs);[super dealloc];
}
@end
static MineCFDictionary *newDictionary(CFAllocatorRef allocator,CFIndex capacity,const CFDictionaryKeyCallBacks *keys,const CFDictionaryValueCallBacks *values) {
    if(!mineCFSystemAllocator(allocator) || capacity<0 || (keys && keys->version) || (values && values->version))return nil;
    if((size_t)capacity>SIZE_MAX/sizeof(DictionaryEntry))return nil;
    MineCFDictionary *dictionary=[MineCFDictionary new];dictionary->mutable=YES;
    dictionary->allocator=allocator?:CFAllocatorGetDefault();
    if(keys)dictionary->keyCallbacks=*keys;if(values)dictionary->valueCallbacks=*values;
    if(capacity) {
        dictionary->pairs=calloc(capacity,sizeof(DictionaryEntry));
        if(!dictionary->pairs){[dictionary release];return nil;}dictionary->capacity=capacity;
    }
    return dictionary;
}
CFMutableDictionaryRef CFDictionaryCreateMutable(CFAllocatorRef allocator,CFIndex capacity,const CFDictionaryKeyCallBacks *keys,const CFDictionaryValueCallBacks *values) {
    return (CFMutableDictionaryRef)newDictionary(allocator,capacity,keys,values);
}
CFDictionaryRef CFDictionaryCreate(CFAllocatorRef allocator,const void **keys,const void **values,CFIndex count,const CFDictionaryKeyCallBacks *keyCallbacks,const CFDictionaryValueCallBacks *valueCallbacks) {
    if(count<0 || (count && (!keys || !values)))return NULL;
    MineCFDictionary *dictionary=newDictionary(allocator,count,keyCallbacks,valueCallbacks);if(!dictionary)return NULL;
    @try { for(CFIndex i=0;i<count;i++)[dictionary mineSet:values[i] key:keys[i] addOnly:YES]; }
    @catch(id error) { [dictionary release];@throw; }
    dictionary->mutable=NO;return (CFDictionaryRef)dictionary;
}
static MineCFDictionary *copyDictionary(CFAllocatorRef allocator,CFIndex capacity,CFDictionaryRef original,BOOL mutable) {
    if(!original || capacity<0)return nil;
    NSDictionary *source=(NSDictionary *)original;
    MineCFDictionary *special=[source isKindOfClass:MineCFDictionary.class]?(MineCFDictionary *)source:nil;
    MineCFDictionary *dictionary=newDictionary(allocator,capacity,special?&special->keyCallbacks:&kCFTypeDictionaryKeyCallBacks,special?&special->valueCallbacks:&kCFTypeDictionaryValueCallBacks);
    if(!dictionary)return nil;
    @try {
        if(special)for(NSUInteger i=0;i<special->size;i++)[dictionary mineSet:special->pairs[i].value key:special->pairs[i].key addOnly:YES];
        else for(id key in source)[dictionary mineSet:[source objectForKey:key] key:key addOnly:YES];
    } @catch(id error) { [dictionary release];@throw; }
    dictionary->mutable=mutable;return dictionary;
}
CFDictionaryRef CFDictionaryCreateCopy(CFAllocatorRef allocator,CFDictionaryRef original) { return (CFDictionaryRef)copyDictionary(allocator,0,original,NO); }
CFMutableDictionaryRef CFDictionaryCreateMutableCopy(CFAllocatorRef allocator,CFIndex capacity,CFDictionaryRef original) { return (CFMutableDictionaryRef)copyDictionary(allocator,capacity,original,YES); }
void CFDictionarySetValue(CFMutableDictionaryRef dictionary,const void *key,const void *value) {
    if([(id)dictionary isKindOfClass:MineCFDictionary.class])[(MineCFDictionary *)dictionary mineSet:value key:key addOnly:NO];
    else [(NSMutableDictionary *)dictionary setObject:(id)value forKey:(id)key];
}
void CFDictionaryReplaceValue(CFMutableDictionaryRef dictionary,const void *key,const void *value) {
    if (CFDictionaryGetValueIfPresent(dictionary,key,NULL))
        CFDictionarySetValue(dictionary,key,value);
}
void CFDictionaryAddValue(CFMutableDictionaryRef dictionary,const void *key,const void *value) {
    if([(id)dictionary isKindOfClass:MineCFDictionary.class])[(MineCFDictionary *)dictionary mineSet:value key:key addOnly:YES];
    else if(![(NSDictionary *)dictionary objectForKey:(id)key])[(NSMutableDictionary *)dictionary setObject:(id)value forKey:(id)key];
}
CFIndex CFDictionaryGetCount(CFDictionaryRef dictionary) { return [(NSDictionary *)dictionary count]; }
const void *CFDictionaryGetValue(CFDictionaryRef dictionary,const void *key) { return (const void *)[(NSDictionary *)dictionary objectForKey:(id)key]; }
Boolean CFDictionaryGetValueIfPresent(CFDictionaryRef dictionary,const void *key,const void **value) {
    if([(id)dictionary isKindOfClass:MineCFDictionary.class]) {
        MineCFDictionary *d=(MineCFDictionary *)dictionary;NSUInteger i=[d mineIndex:key];
        if(i==NSNotFound)return 0;if(value)*value=d->pairs[i].value;return 1;
    }
    id found=[(NSDictionary *)dictionary objectForKey:(id)key];if(!found)return 0;if(value)*value=found;return 1;
}
void CFDictionaryGetKeysAndValues(CFDictionaryRef dictionary,const void **keys,const void **values) {
    if([(id)dictionary isKindOfClass:MineCFDictionary.class]) {
        MineCFDictionary *d=(MineCFDictionary *)dictionary;
        for(NSUInteger i=0;i<d->size;i++){if(keys)keys[i]=d->pairs[i].key;if(values)values[i]=d->pairs[i].value;}
    } else {
        NSUInteger i=0;for(id key in (NSDictionary *)dictionary){if(keys)keys[i]=key;if(values)values[i]=[(NSDictionary *)dictionary objectForKey:key];i++;}
    }
}
void CFDictionaryApplyFunction(CFDictionaryRef dictionary,CFDictionaryApplierFunction function,void *context) {
    if (!function) return;
    if ([(id)dictionary isKindOfClass:MineCFDictionary.class]) {
        MineCFDictionary *storage = (MineCFDictionary *)dictionary;
        unsigned long generation = storage->generation;
        for (NSUInteger index=0; index<storage->size; ++index) {
            DictionaryEntry entry = storage->pairs[index];
            function(entry.key,entry.value,context);
            if (storage->generation != generation) dictionaryError(@"CFDictionary mutated during iteration");
        }
    } else {
        NSDictionary *objects = (NSDictionary *)dictionary;
        for (id key in objects) function(key,[objects objectForKey:key],context);
    }
}
void CFDictionaryRemoveValue(CFMutableDictionaryRef dictionary,const void *key) { [(NSMutableDictionary *)dictionary removeObjectForKey:(id)key]; }
void CFDictionaryRemoveAllValues(CFMutableDictionaryRef dictionary) { [(NSMutableDictionary *)dictionary removeAllObjects]; }

Boolean CFDictionaryContainsKey(CFDictionaryRef dictionary, const void *key) {
    return CFDictionaryGetValueIfPresent(dictionary,key,NULL);
}
CFIndex CFDictionaryGetCountOfKey(CFDictionaryRef dictionary, const void *key) {
    return CFDictionaryContainsKey(dictionary,key) ? 1 : 0;
}
