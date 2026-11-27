/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import "CFPrivate.h"
#include <malloc/malloc.h>
#include <objc/runtime.h>
#include <stdlib.h>
@interface MineCFSystemAllocator : NSObject
@end
@interface MineCFCustomAllocator : NSObject {
@public CFAllocatorContext context;
}
@end
@implementation MineCFCustomAllocator
- (void)dealloc {
    if (context.release) context.release(context.info);
    [super dealloc];
}
@end
@implementation MineCFSystemAllocator
- (instancetype)retain { return self; }
- (oneway void)release {}
- (instancetype)autorelease { return self; }
- (NSUInteger)retainCount { return NSUIntegerMax; }
- (BOOL)allowsWeakReference { return YES; }
- (BOOL)retainWeakReference { return YES; }
@end
// Use the same immutable-object ABI as Mine's empty collection descriptors.
extern char systemAllocatorClass __asm__("_OBJC_CLASS_$_MineCFSystemAllocator");
static struct { void *isa; } systemAllocator={&systemAllocatorClass};
static struct { void *isa; } nullAllocator={&systemAllocatorClass};
static struct { void *isa; } mallocAllocator={&systemAllocatorClass};
static struct { void *isa; } mallocZoneAllocator={&systemAllocatorClass};
CFAllocatorRef const kCFAllocatorDefault=NULL;
CFAllocatorRef const kCFAllocatorSystemDefault=(CFAllocatorRef)&systemAllocator;
CFAllocatorRef const kCFAllocatorNull=(CFAllocatorRef)&nullAllocator;
CFAllocatorRef const kCFAllocatorMalloc=(CFAllocatorRef)&mallocAllocator;
CFAllocatorRef const kCFAllocatorMallocZone=(CFAllocatorRef)&mallocZoneAllocator;
CFTypeID CFAllocatorGetTypeID(void) { return (CFTypeID)MineCFSystemAllocator.class; }
CFAllocatorRef CFAllocatorGetDefault(void) { return kCFAllocatorSystemDefault; }
static CFAllocatorContext *customContext(CFAllocatorRef allocator) {
    if (object_getClass((id)allocator) != MineCFCustomAllocator.class) return NULL;
    return &((MineCFCustomAllocator *)allocator)->context;
}
CFAllocatorRef CFAllocatorCreate(CFAllocatorRef allocator,CFAllocatorContext *context) {
    if (!mineCFSystemAllocator(allocator) || !context || context->version != 0) return NULL;
    MineCFCustomAllocator *result = [MineCFCustomAllocator new];
    if (!result) return NULL;
    result->context = *context;
    if (context->retain) result->context.info = (void *)context->retain(context->info);
    return (CFAllocatorRef)result;
}
void CFAllocatorGetContext(CFAllocatorRef allocator,CFAllocatorContext *context) {
    if (!context || context->version != 0) return;
    const CFAllocatorContext *custom = customContext(allocator);
    *context = custom ? *custom : (CFAllocatorContext){0};
}
void *CFAllocatorAllocate(CFAllocatorRef allocator,CFIndex size,CFOptionFlags hint) {
    if(size<=0)return NULL;
    CFAllocatorContext *custom = customContext(allocator);
    if(custom)return custom->allocate ? custom->allocate(size,hint,custom->info) : NULL;
    if(!mineCFSystemAllocator(allocator))return NULL;
    return allocator==kCFAllocatorMallocZone ? malloc_zone_malloc(malloc_default_zone(),(size_t)size) : malloc((size_t)size);
}
void *CFAllocatorReallocate(CFAllocatorRef allocator,void *pointer,CFIndex size,CFOptionFlags hint) {
    (void)hint;
    if(size<0)return NULL;
    if(!size){CFAllocatorDeallocate(allocator,pointer);return NULL;}
    if(!pointer)return CFAllocatorAllocate(allocator,size,hint);
    CFAllocatorContext *custom = customContext(allocator);
    if(custom)return custom->reallocate ? custom->reallocate(pointer,size,hint,custom->info) : NULL;
    if(!mineCFSystemAllocator(allocator))return NULL;
    return allocator==kCFAllocatorMallocZone ? malloc_zone_realloc(malloc_default_zone(),pointer,(size_t)size) : realloc(pointer,(size_t)size);
}
void CFAllocatorDeallocate(CFAllocatorRef allocator,void *pointer) {
    if(!pointer)return;
    CFAllocatorContext *custom = customContext(allocator);
    if(custom){if(custom->deallocate)custom->deallocate(pointer,custom->info);return;}
    if(!mineCFSystemAllocator(allocator))return;
    if(allocator==kCFAllocatorMallocZone)malloc_zone_free(malloc_default_zone(),pointer);else free(pointer);
}
CFIndex CFAllocatorGetPreferredSizeForSize(CFAllocatorRef allocator,CFIndex size,CFOptionFlags hint) {
    if(size<=0)return 0;
    CFAllocatorContext *custom = customContext(allocator);
    if(custom){CFIndex preferred=custom->preferredSize ? custom->preferredSize(size,hint,custom->info) : size;return preferred>size ? preferred : size;}
    if(!mineCFSystemAllocator(allocator))return 0;
    size_t n=malloc_good_size(size);return n<=(size_t)LONG_MAX ? n : 0;
}
