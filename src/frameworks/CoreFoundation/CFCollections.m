/* SPDX-License-Identifier: MIT */
#import <CoreFoundation/CoreFoundation.h>
#import "CFPrivate.h"
#import <Foundation/NSArray.h>
#import <Foundation/NSException.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSString.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

static const void *typeRetain(CFAllocatorRef allocator,const void *value) { (void)allocator;return CFRetain(value); }
static void typeRelease(CFAllocatorRef allocator,const void *value) { (void)allocator;CFRelease(value); }
static CFStringRef typeDescription(const void *value) { return (CFStringRef)[[(id)value description] copy]; }
static Boolean typeEqual(const void *a,const void *b) { return [(id)a isEqual:(id)b]; }
const CFArrayCallBacks kCFTypeArrayCallBacks={0,typeRetain,typeRelease,typeDescription,typeEqual};
static void arrayError(NSString *reason) { [[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil] raise]; }

/* The public NSArray primitives remain available, while CF callbacks own the
 * values. A NULL callback table really stores raw pointers without retaining. */
@interface MineCFArray : NSMutableArray {
@public
    CFArrayCallBacks callbacks;
    const void **values;
    NSUInteger size, capacity;
    BOOL mutable;
}
@end
@implementation MineCFArray
- (NSUInteger)count { return size; }
- (id)objectAtIndex:(NSUInteger)i {
    if(i>=size)arrayError(@"CFArray index outside bounds");
    return (id)values[i];
}
- (void)insertObject:(id)value atIndex:(NSUInteger)i {
    if(!mutable || i>size)arrayError(@"Cannot mutate CFArray at this index");
    if(size==capacity) {
        NSUInteger next=capacity?capacity*2:4;
        if(next<capacity || next>SIZE_MAX/sizeof(*values))arrayError(@"CFArray capacity overflow");
        void *p=realloc(values,next*sizeof(*values));
        if(!p)arrayError(@"Cannot allocate CFArray storage");
        values=p;capacity=next;
    }
    const void *held=callbacks.retain?callbacks.retain(NULL,value):value;
    memmove(values+i+1,values+i,(size-i)*sizeof(*values));values[i]=held;size++;
}
- (void)removeObjectAtIndex:(NSUInteger)i {
    if(!mutable || i>=size)arrayError(@"Cannot remove CFArray value at this index");
    const void *old=values[i];memmove(values+i,values+i+1,(size-i-1)*sizeof(*values));size--;
    if(callbacks.release)callbacks.release(NULL,old);
}
- (void)replaceObjectAtIndex:(NSUInteger)i withObject:(id)value {
    if(!mutable || i>=size)arrayError(@"Cannot replace CFArray value at this index");
    const void *held=callbacks.retain?callbacks.retain(NULL,value):value,*old=values[i];values[i]=held;
    if(callbacks.release)callbacks.release(NULL,old);
}
- (id)copyWithZone:(NSZone *)zone { (void)zone;return (id)CFArrayCreateCopy(NULL,(CFArrayRef)self); }
- (void)dealloc {
    if(callbacks.release)for(NSUInteger i=0;i<size;i++)callbacks.release(NULL,values[i]);
    free(values);[super dealloc];
}
@end
static MineCFArray *newArray(CFAllocatorRef allocator,CFIndex capacity,const CFArrayCallBacks *callbacks) {
    if(!mineCFSystemAllocator(allocator) || capacity<0 || (callbacks && callbacks->version))return nil;
    MineCFArray *array=[MineCFArray new];array->mutable=YES;
    if(callbacks)array->callbacks=*callbacks;
    if(capacity) {
        if((size_t)capacity>SIZE_MAX/sizeof(void *)){[array release];return nil;}
        array->values=calloc(capacity,sizeof(void *));
        if(!array->values){[array release];return nil;}array->capacity=capacity;
    }
    return array;
}
CFMutableArrayRef CFArrayCreateMutable(CFAllocatorRef allocator,CFIndex capacity,const CFArrayCallBacks *callbacks) {
    return (CFMutableArrayRef)newArray(allocator,capacity,callbacks);
}
CFArrayRef CFArrayCreate(CFAllocatorRef allocator,const void **values,CFIndex count,const CFArrayCallBacks *callbacks) {
    if(count<0 || (count && !values))return NULL;
    MineCFArray *array=newArray(allocator,count,callbacks);if(!array)return NULL;
    @try { for(CFIndex i=0;i<count;i++)[array addObject:(id)values[i]]; }
    @catch(id error) { [array release];@throw; }
    array->mutable=NO;return (CFArrayRef)array;
}
CFArrayRef CFArrayCreateCopy(CFAllocatorRef allocator,CFArrayRef original) {
    if(!original)return NULL;
    NSArray *source=(NSArray *)original;
    const CFArrayCallBacks *callbacks=[source isKindOfClass:MineCFArray.class]?&((MineCFArray *)source)->callbacks:&kCFTypeArrayCallBacks;
    MineCFArray *array=newArray(allocator,source.count,callbacks);if(!array)return NULL;
    @try { for(NSUInteger i=0;i<source.count;i++)[array addObject:[source objectAtIndex:i]]; }
    @catch(id error) { [array release];@throw; }
    array->mutable=NO;return (CFArrayRef)array;
}
CFMutableArrayRef CFArrayCreateMutableCopy(CFAllocatorRef allocator,CFIndex capacity,CFArrayRef original) {
    if(!original)return NULL;
    NSArray *source=(NSArray *)original;
    CFIndex count=(CFIndex)source.count;
    if(capacity<count)capacity=count;
    const CFArrayCallBacks *callbacks=[source isKindOfClass:MineCFArray.class]?&((MineCFArray *)source)->callbacks:&kCFTypeArrayCallBacks;
    MineCFArray *array=newArray(allocator,capacity,callbacks);if(!array)return NULL;
    @try { for(NSUInteger i=0;i<source.count;i++)[array addObject:[source objectAtIndex:i]]; }
    @catch(id error) { [array release];@throw; }
    return (CFMutableArrayRef)array;
}
CFIndex CFArrayGetCount(CFArrayRef array) { return [(NSArray *)array count]; }
const void *CFArrayGetValueAtIndex(CFArrayRef array,CFIndex i) { return [(NSArray *)array objectAtIndex:(NSUInteger)i]; }
Boolean CFArrayContainsValue(CFArrayRef array,CFRange range,const void *value) {
    return CFArrayGetFirstIndexOfValue(array,range,value) != kCFNotFound;
}
static CFIndex arraySearch(CFArrayRef array,CFRange range,const void *value,BOOL backwards) {
    CFIndex count = CFArrayGetCount(array);
    if (range.location < 0 || range.length < 0 || range.length > count || range.location > count-range.length)
        arrayError(@"CFArray search range outside bounds");
    MineCFArray *storage = [(id)array isKindOfClass:MineCFArray.class] ? (MineCFArray *)array : nil;
    Boolean (*equal)(const void *,const void *) = storage ? storage->callbacks.equal : typeEqual;
    for (CFIndex i=0; i<range.length; ++i) {
        CFIndex index = range.location + (backwards ? range.length-1-i : i);
        const void *candidate = storage ? storage->values[index] : CFArrayGetValueAtIndex(array,index);
        if (candidate == value || (equal && equal(candidate,value))) return index;
    }
    return kCFNotFound;
}
CFIndex CFArrayGetFirstIndexOfValue(CFArrayRef array,CFRange range,const void *value) { return arraySearch(array,range,value,NO); }
CFIndex CFArrayGetLastIndexOfValue(CFArrayRef array,CFRange range,const void *value) { return arraySearch(array,range,value,YES); }
void CFArraySetValueAtIndex(CFMutableArrayRef array, CFIndex index, const void *value) {
    CFIndex count = CFArrayGetCount(array);
    if (index < 0 || index > count) arrayError(@"CFArray index outside bounds");
    NSMutableArray *storage = (NSMutableArray *)array;
    if (index == count) [storage addObject:(id)value];
    else [storage replaceObjectAtIndex:(NSUInteger)index withObject:(id)value];
}
void CFArrayInsertValueAtIndex(CFMutableArrayRef array, CFIndex index, const void *value) {
    CFIndex count = CFArrayGetCount(array);
    if (index < 0 || index > count) arrayError(@"CFArray index outside bounds");
    [(NSMutableArray *)array insertObject:(id)value atIndex:(NSUInteger)index];
}
void CFArrayReplaceValues(CFMutableArrayRef array, CFRange range, const void **input, CFIndex newCount) {
    CFIndex count = CFArrayGetCount(array);
    if (!array || newCount < 0 || (newCount && !input) || range.location < 0 || range.length < 0 ||
        range.length > count || range.location > count - range.length ||
        (NSUInteger)newCount > SIZE_MAX / sizeof(void *) - (NSUInteger)(count - range.length))
        arrayError(@"CFArray replacement range outside bounds");
    NSMutableArray *objects = (NSMutableArray *)array;
    if (![objects isKindOfClass:MineCFArray.class]) {
        // Insert before removing, so replacing a range with its own objects retains them first.
        for (CFIndex i = 0; i < newCount; ++i)
            [objects insertObject:(id)input[i] atIndex:(NSUInteger)(range.location + i)];
        for (CFIndex i = range.length; i > 0; --i)
            [objects removeObjectAtIndex:(NSUInteger)(range.location + newCount + i - 1)];
        return;
    }
    MineCFArray *storage = (MineCFArray *)array;
    if (!storage->mutable) arrayError(@"Cannot replace values of an immutable CFArray");
    NSUInteger size = count - range.length + newCount;
    const void **incoming = newCount ? malloc((size_t)newCount * sizeof(*incoming)) : NULL;
    if (newCount && !incoming) arrayError(@"Cannot allocate CFArray replacement");
    if (newCount) memcpy(incoming, input, (size_t)newCount * sizeof(*incoming));
    if (size > storage->capacity) {
        void *values = realloc(storage->values, size * sizeof(*incoming));
        if (!values) { free(incoming); arrayError(@"Cannot grow CFArray"); }
        storage->values = values;
        storage->capacity = size;
    }
    if (storage->callbacks.retain)
        for (CFIndex i = 0; i < newCount; ++i) incoming[i] = storage->callbacks.retain(NULL, incoming[i]);
    if (storage->callbacks.release)
        for (CFIndex i = 0; i < range.length; ++i) storage->callbacks.release(NULL, storage->values[range.location + i]);
    NSUInteger tail = count - range.location - range.length;
    if (tail && newCount != range.length)
        memmove(storage->values + range.location + newCount, storage->values + range.location + range.length,
                tail * sizeof(*incoming));
    if (newCount) memcpy(storage->values + range.location, incoming, (size_t)newCount * sizeof(*incoming));
    storage->size = size;
    free(incoming);
}
void CFArrayRemoveValueAtIndex(CFMutableArrayRef array, CFIndex index) {
    CFIndex count = CFArrayGetCount(array);
    if (index < 0 || index >= count) arrayError(@"CFArray index outside bounds");
    [(NSMutableArray *)array removeObjectAtIndex:(NSUInteger)index];
}
void CFArrayRemoveAllValues(CFMutableArrayRef array) {
    NSMutableArray *storage = (NSMutableArray *)array;
    while (storage.count)
        [storage removeObjectAtIndex:storage.count - 1];
}
CFIndex CFArrayGetCountOfValue(CFArrayRef array, CFRange range, const void *value) {
    CFIndex n = 0, count = CFArrayGetCount(array);
    if (range.location < 0 || range.length < 0 || range.length > count || range.location > count - range.length)
        arrayError(@"CFArray search range outside bounds");
    Boolean (*equal)(const void *, const void *) =
        [(id)array isKindOfClass:MineCFArray.class] ? ((MineCFArray *)array)->callbacks.equal : typeEqual;
    for (CFIndex i = range.location; i < range.location + range.length; i++) {
        const void *candidate = CFArrayGetValueAtIndex(array, i);
        if (candidate == value || (equal && equal(candidate, value)))
            n++;
    }
    return n;
}
void CFArrayAppendValue(CFMutableArrayRef array,const void *value) { [(NSMutableArray *)array addObject:(id)value]; }

void CFArrayAppendArray(CFMutableArrayRef array, CFArrayRef source, CFRange range) {
    CFIndex count = CFArrayGetCount(source);
    if (!array || !source || range.location < 0 || range.length < 0 ||
        range.length > count || range.location > count - range.length)
        arrayError(@"CFArray append range outside bounds");
    CFIndex end = range.location + range.length;
    // Index each original element independently so self-append survives growth.
    for (CFIndex i = range.location; i < end; ++i)
        CFArrayAppendValue(array, CFArrayGetValueAtIndex(source, i));
}

static void sortArrayValues(const void **values, const void **scratch, size_t count,
                            CFComparatorFunction comparator, void *context) {
    if (count < 2) return;
    size_t middle = count / 2;
    sortArrayValues(values, scratch, middle, comparator, context);
    sortArrayValues(values + middle, scratch, count - middle, comparator, context);
    if (comparator(values[middle - 1], values[middle], context) <= 0) return;
    memcpy(scratch, values, middle * sizeof(*values));
    size_t left = 0, right = middle, output = 0;
    while (left < middle && right < count) {
        if (comparator(scratch[left], values[right], context) <= 0)
            values[output++] = scratch[left++];
        else
            values[output++] = values[right++];
    }
    if (left < middle)
        memcpy(values + output, scratch + left, (middle - left) * sizeof(*values));
}

void CFArraySortValues(CFMutableArrayRef array, CFRange range,
                       CFComparatorFunction comparator, void *context) {
    NSMutableArray *objects = (NSMutableArray *)array;
    CFIndex count = CFArrayGetCount(array);
    if (!comparator || range.location < 0 || range.length < 0 ||
        range.length > count || range.location > count - range.length)
        arrayError(@"Invalid CFArray sort arguments");
    if (![objects isKindOfClass:NSMutableArray.class])
        arrayError(@"Cannot sort an immutable CFArray");
    MineCFArray *storage = [objects isKindOfClass:MineCFArray.class] ? (MineCFArray *)objects : nil;
    if (storage && !storage->mutable)
        arrayError(@"Cannot sort an immutable CFArray");
    if (range.length < 2) return;
    if (!storage) {
        NSArray *sorted = [[objects subarrayWithRange:NSMakeRange(range.location, range.length)]
            sortedArrayUsingComparator:^NSComparisonResult(id a, id b) { return comparator(a, b, context); }];
        for (CFIndex index = 0; index < range.length; ++index)
            [objects replaceObjectAtIndex:range.location + index withObject:[sorted objectAtIndex:index]];
        return;
    }
    size_t length = (size_t)range.length;
    const void *local[96];
    size_t slots = length + length / 2;
    const void **values = slots <= sizeof(local) / sizeof(*local) ? local :
        (slots <= SIZE_MAX / sizeof(*values) ? malloc(slots * sizeof(*values)) : NULL);
    if (!values) arrayError(@"Cannot allocate CFArray sort storage");
    @try {
        // Permute raw slots without invoking the array's ownership callbacks.
        memcpy(values, storage->values + range.location, length * sizeof(*values));
        sortArrayValues(values, values + length, length, comparator, context);
        memcpy(storage->values + range.location, values, length * sizeof(*values));
    } @finally {
        if (values != local) free(values);
    }
}
