/* SPDX-License-Identifier: MIT */
#include <dlfcn.h>
#include <objc/NSObject.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define REQUIRE(x)                                                                                 \
    do {                                                                                           \
        if (!(x)) {                                                                                \
            fprintf(stderr, "objc-runtime:%d: %s\n", __LINE__, #x);                                \
            abort();                                                                               \
        }                                                                                          \
    } while (0)
static int loaded, initialized, destroyed, constructor_seen;
typedef struct {
    long a, b, c;
} Triple;
@protocol MineValue <NSObject>
- (long)value;
@end
@interface MineBase : NSObject <MineValue> {
    long _value;
}
- (long)value;
- (long)other;
- (long)sum:(long)a b:(long)b c:(long)c d:(long)d e:(long)e f:(long)f g:(long)g;
- (double)floating:(double)a
                 b:(double)b
                 c:(double)c
                 d:(double)d
                 e:(double)e
                 f:(double)f
                 g:(double)g
                 h:(double)h
                 i:(double)i;
- (long double)extended:(long double)x;
- (Triple)triple;
@end
static long resolved(id self, SEL command) {
    (void)self;
    (void)command;
    return 73;
}
@implementation MineBase
+ (void)load {
    ++loaded;
}
+ (void)initialize {
    if (self == [MineBase class])
        ++initialized;
}
+ (BOOL)resolveInstanceMethod:(SEL)command {
    if (command == sel_registerName("resolvedValue"))
        return class_addMethod(self, command, (IMP)resolved, "q@:");
    return [super resolveInstanceMethod:command];
}
- (id)init {
    self = [super init];
    if (self)
        _value = 40;
    return self;
}
- (long)value {
    return _value;
}
- (long)other {
    return 7;
}
- (long)sum:(long)a b:(long)b c:(long)c d:(long)d e:(long)e f:(long)f g:(long)g {
    return a + b + c + d + e + f + g;
}
- (double)floating:(double)a
                 b:(double)b
                 c:(double)c
                 d:(double)d
                 e:(double)e
                 f:(double)f
                 g:(double)g
                 h:(double)h
                 i:(double)i {
    return a + b + c + d + e + f + g + h + i;
}
- (long double)extended:(long double)x {
    return x + 0.25L;
}
- (Triple)triple {
    return (Triple){_value, 2, 3};
}
- (void)dealloc {
    ++destroyed;
    [super dealloc];
}
@end
@interface MineBase (EarlyCategory)
- (long)categoryValue;
@end
@implementation MineBase (EarlyCategory)
+ (void)load {
    ++loaded;
}
- (long)categoryValue {
    return 19;
}
@end
@interface MineChild : MineBase
@end
@implementation MineChild
- (long)value {
    return [super value] + 2;
}
@end
__attribute__((constructor)) static void ordinary_constructor(void) {
    REQUIRE(loaded == 2);
    constructor_seen = 1;
}
static long dynamic_value(id self, SEL command) {
    (void)command;
    Ivar ivar = class_getInstanceVariable(object_getClass(self), "number");
    return *(long *)((char *)self + ivar_getOffset(ivar));
}
static long forward_value(id self, SEL command) {
    REQUIRE(self && command == sel_registerName("forwardedValue"));
    return 91;
}
static void forward_struct(Triple *out, id self, SEL command) {
    REQUIRE(self && command == sel_registerName("forwardedTriple"));
    *out = (Triple){4, 5, 6};
}
extern const char _objc_empty_vtable;
static const void *volatile empty_vtable_address = &_objc_empty_vtable;
int main(void) {
    REQUIRE(empty_vtable_address == NULL);
    void *objc = dlopen("/usr/lib/libobjc.A.dylib", RTLD_NOW | RTLD_FIRST);
    REQUIRE(objc);
    dlerror();
    REQUIRE(dlsym(objc, "_objc_empty_vtable") == NULL && !dlerror());
    REQUIRE(dlsym(RTLD_DEFAULT, "_objc_empty_vtable") == NULL && !dlerror());
    REQUIRE(dlsym(objc, "mine_missing_vtable") == NULL && dlerror());
    REQUIRE(!dlclose(objc));
    REQUIRE(constructor_seen && loaded == 2);
    REQUIRE(objc_getClass("MineBase") == [MineBase class] && initialized == 1);
    REQUIRE(class_isMetaClass(object_getClass([MineBase class])));
    REQUIRE(class_getSuperclass([MineChild class]) == [MineBase class]);
    REQUIRE(sel_registerName("value") == @selector(value));
    REQUIRE(class_conformsToProtocol([MineBase class], @protocol(MineValue)));
    REQUIRE(protocol_isEqual(objc_getProtocol("MineValue"), @protocol(MineValue)));
    @autoreleasepool {
        MineBase *base = [[[MineBase alloc] init] autorelease];
        MineChild *child = [[[MineChild alloc] init] autorelease];
        REQUIRE([base value] == 40 && [child value] == 42 && [base categoryValue] == 19);
        REQUIRE([base sum:1 b:2 c:3 d:4 e:5 f:6 g:7] == 28);
        REQUIRE([base floating:1 b:2 c:3 d:4 e:5 f:6 g:7 h:8 i:9] == 45.0);
        REQUIRE([base extended:1.25L] == 1.5L);
        Triple t = [base triple];
        REQUIRE(t.a == 40 && t.b == 2 && t.c == 3);
        REQUIRE(((long (*)(id, SEL))objc_msgSend)(base, sel_registerName("resolvedValue")) == 73);
        Method a = class_getInstanceMethod([MineBase class], @selector(value));
        Method b = class_getInstanceMethod([MineBase class], @selector(other));
        method_exchangeImplementations(a, b);
        REQUIRE([base value] == 7 && [base other] == 40 && [child value] == 9);
        method_exchangeImplementations(a, b);
        REQUIRE([child value] == 42);
        unsigned count = 0;
        Ivar *ivars = class_copyIvarList([MineBase class], &count);
        REQUIRE(count == 1 && !strcmp(ivar_getName(ivars[0]), "_value"));
        free(ivars);
        static int association;
        NSObject *associated = [NSObject new];
        objc_setAssociatedObject(base, &association, associated, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [associated release];
        REQUIRE(objc_getAssociatedObject(base, &association) == associated);
        objc_removeAssociatedObjects(base);
        REQUIRE(!objc_getAssociatedObject(base, &association));
        objc_setForwardHandler((void *)forward_value, (void *)forward_struct);
        REQUIRE(((long (*)(id, SEL))objc_msgSend)(base, sel_registerName("forwardedValue")) == 91);
        ((void (*)(Triple *, id, SEL))objc_msgSend_stret)(&t, base,
                                                          sel_registerName("forwardedTriple"));
        REQUIRE(t.a == 4 && t.b == 5 && t.c == 6);
    }
    REQUIRE(destroyed == 2);
    Class dynamic = objc_allocateClassPair([NSObject class], "MineDynamic", 0);
    REQUIRE(dynamic && class_addIvar(dynamic, "number", sizeof(long), 3, "q"));
    REQUIRE(class_addMethod(dynamic, @selector(value), (IMP)dynamic_value, "q@:"));
    objc_registerClassPair(dynamic);
    id object = class_createInstance(dynamic, 0);
    Ivar ivar = class_getInstanceVariable(dynamic, "number");
    *(long *)((char *)object + ivar_getOffset(ivar)) = 123;
    REQUIRE(((long (*)(id, SEL))objc_msgSend)(object, @selector(value)) == 123);
    object_dispose(object);
    objc_disposeClassPair(dynamic);
    REQUIRE(!objc_lookUpClass("MineDynamic"));
    SEL plugin_selector = sel_registerName("minePluginValue");
    REQUIRE(!class_respondsToSelector([NSObject class], plugin_selector));
    void *plugin = dlopen("@rpath/libobjc_object_plugin.dylib", RTLD_NOW);
    REQUIRE(plugin);
    int (*phase)(void) = (int (*)(void))dlsym(plugin, "objc_plugin_phase");
    REQUIRE(phase && phase() == 7);
    Class plugin_class = objc_getClass("MinePlugin");
    REQUIRE(plugin_class &&
            class_conformsToProtocol(plugin_class, objc_getProtocol("MinePluginProtocol")));
    object = [plugin_class new];
    REQUIRE(((long (*)(id, SEL))objc_msgSend)(object, plugin_selector) == 57);
    REQUIRE(!dlclose(plugin));
    REQUIRE(((long (*)(id, SEL))objc_msgSend)(object, plugin_selector) == 57);
    [object release];
    puts("objc:classes categories protocols dispatch-abi swizzle resolve forward dynamic-class "
         "dlopen");
    return 0;
}
