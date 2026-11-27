/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSProxy.h>
#import <Foundation/NSInvocation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <stdbool.h>
extern id _objc_rootAllocWithZone(Class, void *), _objc_rootRetain(id), _objc_rootAutorelease(id);
extern void _objc_rootRelease(id), _objc_rootDealloc(id);
extern bool _objc_rootTryRetain(id), _objc_rootIsDeallocating(id);
extern NSUInteger _objc_rootRetainCount(id), _objc_rootHash(id);
extern NSZone *_objc_rootZone(id);
@implementation NSProxy
+ (void)initialize {
}
+ (instancetype)alloc {
    return _objc_rootAllocWithZone(self, NULL);
}
+ (instancetype)allocWithZone:(NSZone *)zone {
    return _objc_rootAllocWithZone(self, zone);
}
+ (Class)class {
    return self;
}
+ (Class)superclass {
    return class_getSuperclass(self);
}
+ (BOOL)respondsToSelector:(SEL)s {
    return class_respondsToSelector(object_getClass(self), s);
}
+ (BOOL)resolveClassMethod:(SEL)s {
    return NO;
}
+ (BOOL)resolveInstanceMethod:(SEL)s {
    return NO;
}
- (Class)class {
    return object_getClass(self);
}
- (Class)superclass {
    return class_getSuperclass(object_getClass(self));
}
- (instancetype)self {
    return self;
}
- (BOOL)isEqual:(id)o {
    return o == self;
}
- (NSUInteger)hash {
    return _objc_rootHash(self);
}
- (BOOL)isProxy {
    return YES;
}
- (BOOL)isKindOfClass:(Class)cls {
    for (Class c = object_getClass(self); c; c = class_getSuperclass(c))
        if (c == cls)
            return YES;
    return NO;
}
- (BOOL)isMemberOfClass:(Class)cls {
    return object_getClass(self) == cls;
}
- (BOOL)conformsToProtocol:(Protocol *)protocol {
    for (Class c = object_getClass(self); c; c = class_getSuperclass(c))
        if (class_conformsToProtocol(c, protocol))
            return YES;
    return NO;
}
- (BOOL)respondsToSelector:(SEL)s {
    return s && class_respondsToSelector(object_getClass(self), s);
}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)s {
    Method m = s ? class_getInstanceMethod(object_getClass(self), s) : NULL;
    return m ? [NSMethodSignature signatureWithObjCTypes:method_getTypeEncoding(m)] : nil;
}
- (id)forwardingTargetForSelector:(SEL)s {
    return nil;
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    [self doesNotRecognizeSelector:invocation.selector];
}
- (void)doesNotRecognizeSelector:(SEL)s {
    mineRaise(NSInvalidArgumentException,
              [@"Proxy does not recognize "
                  stringByAppendingString:NSStringFromSelector(s) ?: @"(null)"]);
}
- (id)performSelector:(SEL)s {
    return ((id (*)(id, SEL))objc_msgSend)(self, s);
}
- (id)performSelector:(SEL)s withObject:(id)o {
    return ((id (*)(id, SEL, id))objc_msgSend)(self, s, o);
}
- (id)performSelector:(SEL)s withObject:(id)a withObject:(id)b {
    return ((id (*)(id, SEL, id, id))objc_msgSend)(self, s, a, b);
}
- (NSString *)description {
    return NSStringFromClass(object_getClass(self));
}
- (NSZone *)zone {
    return _objc_rootZone(self);
}
- (instancetype)retain {
    return _objc_rootRetain(self);
}
- (oneway void)release {
    _objc_rootRelease(self);
}
- (instancetype)autorelease {
    return _objc_rootAutorelease(self);
}
- (NSUInteger)retainCount {
    return _objc_rootRetainCount(self);
}
- (BOOL)allowsWeakReference {
    return !_objc_rootIsDeallocating(self);
}
- (BOOL)retainWeakReference {
    return _objc_rootTryRetain(self);
}
- (void)dealloc {
    _objc_rootDealloc(self);
}
@end
