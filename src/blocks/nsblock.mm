// SPDX-License-Identifier: MIT
// Mine's ObjC object behavior for the pinned upstream Blocks ABI.
#include <Block_private.h>
#include <limits.h>
#include <objc/NSObject.h>
#include <objc/objc-internal.h>
#include <objc/runtime.h>
#include <stdlib.h>

OBJC_EXPORT
@interface NSBlock : NSObject {
    int32_t _blockFlags;
    int32_t _blockReserved;
    void *_blockInvoke;
    void *_blockDescriptor;
}
- (id)copyWithZone:(struct _NSZone *)zone;
- (BOOL)_tryRetain;
- (BOOL)_isDeallocating;
@end

// Keep the exported upstream concrete-class addresses: C Blocks created before
// libobjc is loaded must become ObjC objects without rebinding or copying them.
static void *stack_meta[32], *malloc_meta[32], *global_meta[32];
static id no_retain(id object, SEL command) {
    (void)command;
    return object;
}
static void no_release(id object, SEL command) {
    (void)object;
    (void)command;
}
static BOOL always_retain(id object, SEL command) {
    (void)object;
    (void)command;
    return YES;
}
static BOOL never_deallocating(id object, SEL command) {
    (void)object;
    (void)command;
    return NO;
}
static void retain_capture(const void *object) {
    objc_retain((id)object);
}
static void release_capture(const void *object) {
    objc_release((id)object);
}
static void destruct_block(const void *object) {
    objc_destructInstance((id)object);
}
static void register_block_class(Class parent, const char *name, void *storage, void *meta,
                                 bool immortal) {
    Class cls = objc_initializeClassPair(parent, name, (Class)storage, (Class)meta);
    if (!cls)
        abort();
    if (immortal) {
        // Stack retain/autorelease must not copy or outlive the stack frame.
        // Global Blocks never acquire ownership of captured heap objects.
        if (!class_addMethod(cls, @selector(retain), (IMP)no_retain, "@@:") ||
            !class_addMethod(cls, @selector(release), (IMP)no_release, "v@:") ||
            !class_addMethod(cls, @selector(autorelease), (IMP)no_retain, "@@:") ||
            !class_addMethod(cls, @selector(_tryRetain), (IMP)always_retain, "c@:") ||
            !class_addMethod(cls, @selector(_isDeallocating), (IMP)never_deallocating, "c@:"))
            abort();
    }
    objc_registerClassPair(cls);
}
@implementation NSBlock
+ (void)load {
    static_assert(sizeof(stack_meta) == OBJC_MAX_CLASS_SIZE, "objc class storage");
    if (class_getInstanceSize(self) != sizeof(struct Block_layout))
        abort();
    register_block_class(self, "__NSStackBlock__", _NSConcreteStackBlock, stack_meta, true);
    register_block_class(self, "__NSMallocBlock__", _NSConcreteMallocBlock, malloc_meta, false);
    register_block_class(self, "__NSGlobalBlock__", _NSConcreteGlobalBlock, global_meta, true);
    // This +load runs before application +load/constructors. Copy/dispose helpers
    // and weak destruction then use the same objc4 instance as ordinary objects.
    const Block_callbacks_RR callbacks = {sizeof(callbacks), retain_capture, release_capture,
                                          destruct_block};
    _Block_use_RR2(&callbacks);
}
- (id)copy {
    return (id)_Block_copy(self);
}
- (id)copyWithZone:(struct _NSZone *)zone {
    (void)zone;
    return (id)_Block_copy(self);
}
// Only malloc Blocks use this method; their copy path increments the count
// in the existing Block header. Stack/global classes override it above.
- (id)retain {
    return (id)_Block_copy(self);
}
- (oneway void)release {
    _Block_release(self);
}
- (id)autorelease {
    return _objc_rootAutorelease(self);
}
- (BOOL)_tryRetain {
    return _Block_tryRetain(self);
}
- (BOOL)_isDeallocating {
    return _Block_isDeallocating(self);
}
- (NSUInteger)retainCount {
    int flags = __atomic_load_n(&((struct Block_layout *)self)->flags, __ATOMIC_RELAXED);
    if ((flags & BLOCK_IS_GLOBAL) || (flags & BLOCK_REFCOUNT_MASK) == BLOCK_REFCOUNT_MASK)
        return ULONG_MAX;
    return flags & BLOCK_NEEDS_FREE ? (flags & BLOCK_REFCOUNT_MASK) / 2 : 1;
}
@end
