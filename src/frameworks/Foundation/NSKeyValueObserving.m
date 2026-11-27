/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import "MineKeyValue.h"
#import <Foundation/NSNull.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSThread.h>
#import <objc/message.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

NSString *const NSKeyValueChangeKindKey = @"kind", *const NSKeyValueChangeNewKey = @"new",
                *const NSKeyValueChangeOldKey = @"old",
                *const NSKeyValueChangeIndexesKey = @"indexes",
                *const NSKeyValueChangeNotificationIsPriorKey = @"notificationIsPrior";
@class MineKVOSubscription;
@interface MineKVOEdge : NSObject {
  @public
    __weak id subject;
    __weak MineKVOSubscription *subscription;
    NSString *key;
}
@end
@implementation MineKVOEdge
- (void)dealloc {
    [key release];
    [super dealloc];
}
@end
@interface MineKVOSubscription : NSObject {
  @public
    __weak id root, observer;
    // Weak loads return nil once dealloc begins. Match explicit removal from
    // the observer's dealloc by identity; never message through this address.
    void *observerIdentity;
    NSString *path;
    NSUInteger options;
    void *context;
    NSArray *edges;
    BOOL active;
}
@end
@implementation MineKVOSubscription
- (void)dealloc {
    [path release];
    [edges release];
    [super dealloc];
}
@end
/* Associations own registrations at both endpoints. Edges refer weakly to
 * path components, so observing a path never prolongs an intermediate object's life. */
@interface MineKVOBag : NSObject {
  @public
    NSMutableArray *roots, *watching, *incoming;
    Class original, wrapper;
}
@end
@interface MineKVOClass : NSObject {
  @public
    Class original, wrapper;
    NSMutableDictionary *keys;
    NSMutableArray *implicit;
}
@end
@implementation MineKVOClass
- (void)dealloc {
    [keys release];
    [implicit release];
    [super dealloc];
}
@end
static char bagKey, classKey, stackKey, dependentKeysKey;
static void traceRegistration(const char *action, id root, id observer, NSString *path,
                              void *context, BOOL exact) {
    if (getenv("MINE_TRACE_KVO"))
        fprintf(stderr, "mine:kvo %s root=%p observer=%p path=%s context=%p exact=%d\n",
                action, root, observer, path.UTF8String, context, exact);
}
static MineKVOBag *bag(id object, BOOL create) {
    if (!object)
        return nil;
    MineKVOBag *b = objc_getAssociatedObject(object, &bagKey);
    if (!b && create) {
        b = [MineKVOBag new];
        objc_setAssociatedObject(object, &bagKey, b, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [b release];
    }
    return b;
}
static void dropEdge(MineKVOEdge *edge) {
    id subject = edge->subject;
    MineKVOBag *b = bag(subject, NO);
    if (!b)
        return;
    [b->incoming removeObjectIdenticalTo:edge];
    MineKVOClass *info = b->wrapper ? objc_getAssociatedObject(b->wrapper,&classKey) : nil;
    if (!b->incoming.count && !(info && info->implicit.count) && b->wrapper && object_getClass(subject) == b->wrapper) {
        object_setClass(subject, b->original);
        b->original = b->wrapper = Nil;
    }
}
static void dropEdges(MineKVOSubscription *sub) {
    for (MineKVOEdge *edge in sub->edges)
        dropEdge(edge);
    [sub->edges release];
    sub->edges = nil;
}
static void detach(MineKVOSubscription *sub) {
    if (!sub->active)
        return;
    [sub retain];
    traceRegistration("detach", sub->root, sub->observer, sub->path, sub->context, YES);
    sub->active = NO;
    MineKVOBag *a = bag(sub->root, NO), *b = bag(sub->observer, NO);
    if (a)
        [a->roots removeObjectIdenticalTo:sub];
    if (b)
        [b->watching removeObjectIdenticalTo:sub];
    dropEdges(sub);
    [sub release];
}
@implementation MineKVOBag
- (instancetype)init {
    if ((self = [super init])) {
        roots = [NSMutableArray new];
        watching = [NSMutableArray new];
        incoming = [NSMutableArray new];
    }
    return self;
}
- (void)dealloc {
    @autoreleasepool {
        @synchronized([MineKVOBag class]) {
            for (MineKVOSubscription *sub in [[roots copy] autorelease])
                detach(sub);
            for (MineKVOSubscription *sub in [[watching copy] autorelease])
                detach(sub);
        }
    }
    [roots release];
    [watching release];
    [incoming release];
    [super dealloc];
}
@end

static MineKVOClass *metadata(Class cls) {
    for (; cls; cls = class_getSuperclass(cls)) {
        MineKVOClass *info = objc_getAssociatedObject(cls, &classKey);
        if (info)
            return info;
    }
    return nil;
}
static Class apparentClass(id object, SEL _cmd) {
    MineKVOClass *info = metadata(object_getClass(object));
    return info ? info->original : object_getClass(object);
}
static MineKVOClass *notifyingClass(Class base) {
    MineKVOClass *info = metadata(base);
    if (info)
        return info;
    NSString *name = [@"NSKVONotifying_" stringByAppendingString:NSStringFromClass(base)];
    Class wrapper = objc_lookUpClass(name.UTF8String);
    if (wrapper) {
        info = objc_getAssociatedObject(wrapper, &classKey);
        if (info && info->original == base)
            return info;
    }
    if (wrapper)
        mineRaise(NSInternalInconsistencyException, @"Notifying class name is already in use");
    wrapper = objc_allocateClassPair(base, name.UTF8String, 0);
    if (!wrapper)
        mineRaise(NSInternalInconsistencyException, @"Cannot create notifying subclass");
    info = [[MineKVOClass new] autorelease];
    info->original = base;
    info->wrapper = wrapper;
    info->keys = [NSMutableDictionary new];
    info->implicit = [NSMutableArray new];
    class_addMethod(wrapper, @selector(class), (IMP)apparentClass, "#@:");
    objc_registerClassPair(wrapper);
    objc_setAssociatedObject(wrapper, &classKey, info, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return info;
}
NSString *mineObservedSetterKey(id object, SEL selector, Class *original) {
    Class actual=object_getClass(object);
    if (!metadata(actual)) { *original=actual;return nil; }
    @synchronized([MineKVOBag class]) {
        MineKVOClass *info = metadata(object_getClass(object));
        if (!info) {
            *original = object_getClass(object);
            return nil;
        }
        *original = info->original;
        return info->keys[NSStringFromSelector(selector)];
    }
}
static MineKVOClass *interceptSetter(Class base, NSString *key) {
    if (![base automaticallyNotifiesObserversForKey:key])
        return nil;
    SEL setter = mineKeySelector(@"set", key, @":");
    Method m = class_getInstanceMethod(base, setter);
    if (!m) {
        setter = mineKeySelector(@"_set", key, @":");
        m = class_getInstanceMethod(base, setter);
    }
    if (!m || method_getNumberOfArguments(m) != 3)
        return nil;
    MineKVOClass *info = notifyingClass(base);
    NSString *name = NSStringFromSelector(setter);
    if (!info->keys[name]) {
        IMP imp = mineSetterWrapper(m);
        if (!imp)
            return nil;
        if (!class_addMethod(info->wrapper, setter, imp, method_getTypeEncoding(m)))
            mineRaise(NSInternalInconsistencyException, @"Cannot intercept property setter");
        info->keys[name] = key;
    }
    return info;
}
static void intercept(id subject, NSString *key, MineKVOBag *b) {
    Class base = b->original ?: object_getClass(subject);
    MineKVOClass *info = interceptSetter(base,key);
    if (!info) return;
    if (object_getClass(subject) != info->wrapper) {
        b->original = base;
        b->wrapper = info->wrapper;
        object_setClass(subject, info->wrapper);
    }
}

// This entry point creates a notifying class and immutable registration
// description before any of the class's observed instances are constructed.
@interface MineImplicitKVO : NSObject {
@public
    __weak id observer;
    NSSet *paths;
    NSUInteger options;
    void *context;
}
@end
@implementation MineImplicitKVO
- (void)dealloc { [paths release]; [super dealloc]; }
@end

id _NSKeyValueCreateImplicitObservationInfo(id observer, NSSet *paths, NSUInteger options,
                                           void *context, Class original, Class *observedClass) {
    if (observedClass) *observedClass = original;
    if (!observer || !original || ![paths isKindOfClass:NSSet.class] || !paths.count) return nil;
    for (id path in paths) if (![path isKindOfClass:NSString.class] || ![path length]) return nil;
    MineImplicitKVO *registration = [MineImplicitKVO new];
    registration->observer = observer;
    registration->paths = [paths copy];
    registration->options = options;
    registration->context = context;
    @synchronized([MineKVOBag class]) {
        MineKVOClass *info = notifyingClass(original);
        for (NSString *path in paths) {
            NSArray *parts = mineKeyPath(path);
            if (parts.count == 1) {
                interceptSetter(original,path);
                for (NSString *dependency in [original keyPathsForValuesAffectingValueForKey:path])
                    if (mineKeyPath(dependency).count == 1) interceptSetter(original,dependency);
            }
        }
        [info->implicit addObject:registration];
        if (observedClass) *observedClass = info->wrapper;
    }
    return registration;
}
static void tracePath(id subject, NSString *path, NSMutableArray *edges, MineKVOSubscription *sub) {
    NSArray *parts = mineKeyPath(path);
    for (NSUInteger i = 0; i < parts.count && subject; i++) {
        NSString *part = parts[i];
        BOOL seen = NO;
        for (MineKVOEdge *edge in edges)
            if (edge->subject == subject && [edge->key isEqual:part]) {
                seen = YES;
                break;
            }
        if (!seen) {
            MineKVOEdge *edge = [[MineKVOEdge new] autorelease];
            edge->subject = subject;
            edge->key = [part copy];
            edge->subscription = sub;
            [edges addObject:edge];
            for (NSString *dependency in
                 [[subject class] keyPathsForValuesAffectingValueForKey:part])
                tracePath(subject, dependency, edges, sub);
        }
        if (i + 1 < parts.count)
            subject = [subject valueForKey:part];
    }
}
static void refresh(MineKVOSubscription *sub) {
    @synchronized([MineKVOBag class]) {
        if (!sub->active)
            return;
    }
    id root = sub->root;
    if (!root)
        return;
    NSMutableArray *edges = [NSMutableArray array];
    tracePath(root, sub->path, edges, sub);
    @synchronized([MineKVOBag class]) {
        if (!sub->active)
            return;
        NSMutableArray *previous = [NSMutableArray arrayWithArray:sub->edges];
        NSMutableArray *next = [NSMutableArray arrayWithCapacity:edges.count];
        for (MineKVOEdge *edge in edges) {
            id object = edge->subject;
            if (!object)
                continue;
            MineKVOEdge *existing = nil;
            for (MineKVOEdge *old in previous)
                if (old->subject == object && [old->key isEqual:edge->key]) {
                    existing = old;
                    break;
                }
            if (existing) {
                [next addObject:existing];
                [previous removeObjectIdenticalTo:existing];
            } else {
                MineKVOBag *b = bag(object, YES);
                intercept(object, edge->key, b);
                [b->incoming addObject:edge];
                [next addObject:edge];
            }
        }
        for (MineKVOEdge *obsolete in previous)
            dropEdge(obsolete);
        [sub->edges release];
        sub->edges = [next copy];
    }
}
static void notify(MineKVOSubscription *sub, NSDictionary *change) {
    id observer, root;
    @synchronized([MineKVOBag class]) {
        if (!sub->active)
            return;
        observer = sub->observer;
        root = sub->root;
    }
    if (observer && root)
        [observer observeValueForKeyPath:sub->path
                                ofObject:root
                                  change:change
                                 context:sub->context];
}
@interface MineKVODelivery : NSObject {
  @public
    MineKVOSubscription *sub;
    id old;
    BOOL direct;
    BOOL implicit;
}
@end
@implementation MineKVODelivery
- (void)dealloc {
    [sub release];
    [old release];
    [super dealloc];
}
@end
@interface MineKVOChange : NSObject {
  @public
    id subject;
    NSString *key;
    NSUInteger kind, depth, mutation;
    NSIndexSet *indexes;
    NSMutableArray *deliveries;
}
@end
@implementation MineKVOChange
- (void)dealloc {
    [subject release];
    [key release];
    [indexes release];
    [deliveries release];
    [super dealloc];
}
@end
static NSMutableArray *pending(BOOL create) {
    NSThread *thread = NSThread.currentThread;
    NSMutableArray *items = objc_getAssociatedObject(thread, &stackKey);
    if (!items && create) {
        items = [NSMutableArray array];
        objc_setAssociatedObject(thread, &stackKey, items, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    return items;
}
static MineKVOChange *matchChange(NSArray *items, id subject, NSString *key) {
    for (NSUInteger i = items.count; i; i--) {
        MineKVOChange *entry = items[i - 1];
        if (entry->subject == subject && [entry->key isEqual:key])
            return entry;
    }
    return nil;
}
static id valueNow(MineKVODelivery *delivery, MineKVOChange *change) {
    id value = [delivery->sub->root valueForKeyPath:delivery->sub->path];
    if (delivery->direct && change->indexes && [value isKindOfClass:[NSArray class]])
        value = [value objectsAtIndexes:change->indexes];
    if (delivery->direct && change->mutation && [value isKindOfClass:[NSSet class]])
        return [[value copy] autorelease];
    return value ?: NSNull.null;
}
static void deliver(MineKVODelivery *d, MineKVOChange *change, BOOL prior) {
    NSUInteger kind = d->direct ? change->kind : NSKeyValueChangeSetting;
    NSUInteger options = d->sub->options;
    NSMutableDictionary *info = [NSMutableDictionary dictionaryWithObject:@(kind)
                                                                   forKey:NSKeyValueChangeKindKey];
    if (change->indexes && d->direct)
        info[NSKeyValueChangeIndexesKey] = change->indexes;
    if (prior)
        info[NSKeyValueChangeNotificationIsPriorKey] = @YES;
    id old = d->old, fresh = nil;
    if (!prior && (((options & NSKeyValueObservingOptionNew) && kind != NSKeyValueChangeRemoval) ||
                   (change->mutation && d->direct)))
        fresh = valueNow(d, change);
    if (!prior && d->direct && change->mutation && [old isKindOfClass:[NSSet class]] &&
        [fresh isKindOfClass:[NSSet class]]) {
        NSMutableSet *removed = [[old mutableCopy] autorelease],
                     *added = [[fresh mutableCopy] autorelease];
        [removed minusSet:fresh];
        [added minusSet:old];
        old = [[removed copy] autorelease];
        fresh = [[added copy] autorelease];
    }
    if ((options & NSKeyValueObservingOptionOld) && kind != NSKeyValueChangeInsertion && old)
        info[NSKeyValueChangeOldKey] = old;
    if (!prior && (options & NSKeyValueObservingOptionNew) && kind != NSKeyValueChangeRemoval)
        info[NSKeyValueChangeNewKey] = fresh ?: NSNull.null;
    notify(d->sub, [[info copy] autorelease]);
}
static void beginChange(id object, NSString *key, NSUInteger kind, NSIndexSet *indexes,
                        NSUInteger mutation) {
    NSMutableArray *changes = pending(NO);
    MineKVOChange *existing = matchChange(changes, object, key);
    if (existing) {
        existing->depth++;
        return;
    }
    NSArray *snapshot, *implicit;
    @synchronized([MineKVOBag class]) {
        MineKVOBag *b = bag(object, NO);
        MineKVOClass *info = metadata(object_getClass(object));
        snapshot = b ? [[b->incoming copy] autorelease] : nil;
        implicit = info && info->implicit.count ? [[info->implicit copy] autorelease] : nil;
    }
    if (!snapshot.count && !implicit.count) return;
    MineKVOChange *change = [[MineKVOChange new] autorelease];
    change->subject = [object retain];
    change->key = [key copy];
    change->kind = kind;
    change->depth = 1;
    change->indexes = [indexes copy];
    change->mutation = mutation;
    change->deliveries = [NSMutableArray new];
    for (MineKVOEdge *edge in snapshot) {
        MineKVOSubscription *sub = edge->subscription;
        if (!sub || ![edge->key isEqual:key])
            continue;
        MineKVODelivery *d = [[MineKVODelivery new] autorelease];
        d->sub = [sub retain];
        d->direct = sub->root == object && [sub->path isEqual:key];
        if ((sub->options & NSKeyValueObservingOptionOld &&
             (!d->direct || kind != NSKeyValueChangeInsertion)) ||
            (mutation && d->direct))
            d->old = [valueNow(d, change) retain];
        [change->deliveries addObject:d];
    }
    for (MineImplicitKVO *registration in implicit) {
        id observer = registration->observer;
        if (!observer) continue;
        for (NSString *path in registration->paths) {
            BOOL direct = [path isEqual:key];
            if (!direct && ![[[object class] keyPathsForValuesAffectingValueForKey:path] containsObject:key])
                continue;
            MineKVOSubscription *sub = [[MineKVOSubscription new] autorelease];
            sub->root = object;
            sub->observer = observer;
            sub->path = [path copy];
            sub->options = registration->options;
            sub->context = registration->context;
            sub->active = YES;
            MineKVODelivery *delivery = [[MineKVODelivery new] autorelease];
            delivery->sub = [sub retain];
            delivery->direct = direct;
            delivery->implicit = YES;
            if ((sub->options & NSKeyValueObservingOptionOld && (!direct || kind != NSKeyValueChangeInsertion)) ||
                (mutation && direct))
                delivery->old = [valueNow(delivery,change) retain];
            [change->deliveries addObject:delivery];
        }
    }
    if (!change->deliveries.count)
        return;
    [pending(YES) addObject:change];
    @try {
        for (MineKVODelivery *d in change->deliveries)
            if (d->sub->options & NSKeyValueObservingOptionPrior)
                deliver(d, change, YES);
    } @catch (id e) {
        mineAbortChange(object, key);
        @throw;
    }
}
void mineAbortChange(id object, NSString *key) {
    NSMutableArray *items = pending(NO);
    MineKVOChange *change = matchChange(items, object, key);
    if (change)
        [items removeObjectIdenticalTo:change];
}
static void endChange(id object, NSString *key) {
    NSMutableArray *items = pending(NO);
    MineKVOChange *change = matchChange(items, object, key);
    if (!change || --change->depth)
        return;
    [change retain];
    [items removeObjectIdenticalTo:change];
    @try {
        for (MineKVODelivery *delivery in change->deliveries) {
            if (!delivery->implicit) refresh(delivery->sub);
            deliver(delivery, change, NO);
        }
    } @finally {
        [change release];
    }
}
static void removeRegistration(id root, id observer, NSString *path, void *context, BOOL exact) {
    traceRegistration("remove", root, observer, path, context, exact);
    @synchronized([MineKVOBag class]) {
        MineKVOBag *b = bag(root, NO);
        if (b)
            for (NSUInteger i = b->roots.count; i; i--) {
                MineKVOSubscription *s = b->roots[i - 1];
                traceRegistration("candidate", s->root, s->observer, s->path, s->context, YES);
                if (s->observerIdentity == (void *)observer && [path isEqual:s->path] &&
                    (!exact || s->context == context)) {
                    detach(s);
                    return;
                }
            }
    }
    traceRegistration("missing", root, observer, path, context, exact);
    mineRaise(NSRangeException, @"No matching observer registration");
}
@implementation NSObject (NSKeyValueObserving)
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    SEL s = mineKeySelector(@"automaticallyNotifiesObserversOf", key, @"");
    return [self respondsToSelector:s] ? ((BOOL (*)(id, SEL))objc_msgSend)(self, s) : YES;
}
+ (NSSet *)keyPathsForValuesAffectingValueForKey:(NSString *)key {
    SEL s = mineKeySelector(@"keyPathsForValuesAffecting", key, @"");
    NSSet *specific=[self respondsToSelector:s] ? ((id (*)(id, SEL))objc_msgSend)(self, s) : nil;
    NSMutableSet *all=nil;
    @synchronized(MineKVOBag.class) {
        for (Class cls=self; cls; cls=class_getSuperclass(cls)) {
            NSDictionary *registrations=objc_getAssociatedObject(cls,&dependentKeysKey);
            NSSet *registered=registrations[key];
            if (registered.count) {
                if (!all) all=specific ? [[specific mutableCopy] autorelease] : [NSMutableSet set];
                [all unionSet:registered];
            }
        }
    }
    return all ? [[all copy] autorelease] : (specific ?: [NSSet set]);
}
+ (void)setKeys:(NSArray *)keys triggerChangeNotificationsForDependentKey:(NSString *)dependentKey {
    if (!dependentKey.length || ![keys isKindOfClass:NSArray.class])
        mineRaise(NSInvalidArgumentException,@"Dependent-key registration needs a key and an array of source keys");
    for (NSString *key in keys)
        if (![key isKindOfClass:NSString.class] || !key.length)
            mineRaise(NSInvalidArgumentException,@"Each source key must be a nonempty string");
    @synchronized(MineKVOBag.class) {
        NSMutableDictionary *registered=objc_getAssociatedObject(self,&dependentKeysKey);
        if (!registered) {
            registered=[NSMutableDictionary dictionary];
            objc_setAssociatedObject(self,&dependentKeysKey,registered,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSMutableSet *sources=registered[dependentKey];
        if (!sources) { sources=[NSMutableSet set]; registered[dependentKey]=sources; }
        for (NSString *key in keys) [sources addObject:key];
    }
}
- (void)addObserver:(NSObject *)observer
         forKeyPath:(NSString *)path
            options:(NSUInteger)options
            context:(void *)context {
    if (!observer || !path.length)
        mineRaise(NSInvalidArgumentException, @"Observation requires an observer and key path");
    MineKVOSubscription *s = [[MineKVOSubscription new] autorelease];
    s->root = self;
    s->observer = observer;
    s->observerIdentity = (void *)observer;
    s->path = [path copy];
    s->options = options;
    s->context = context;
    traceRegistration("add", self, observer, path, context, YES);
    @synchronized([MineKVOBag class]) {
        s->active = YES;
        [bag(self, YES)->roots addObject:s];
        [bag(observer, YES)->watching addObject:s];
    }
    @try {
        refresh(s);
        if (options & NSKeyValueObservingOptionInitial) {
            NSMutableDictionary *info =
                [NSMutableDictionary dictionaryWithObject:@(NSKeyValueChangeSetting)
                                                   forKey:NSKeyValueChangeKindKey];
            if (options & NSKeyValueObservingOptionNew)
                info[NSKeyValueChangeNewKey] = [self valueForKeyPath:path] ?: NSNull.null;
            notify(s, [[info copy] autorelease]);
        }
    } @catch (id e) {
        @synchronized([MineKVOBag class]) {
            detach(s);
        }
        @throw;
    }
}
- (void)removeObserver:(NSObject *)o forKeyPath:(NSString *)p {
    removeRegistration(self, o, p, NULL, NO);
}
- (void)removeObserver:(NSObject *)o forKeyPath:(NSString *)p context:(void *)c {
    removeRegistration(self, o, p, c, YES);
}
- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    mineRaise(NSInternalInconsistencyException, @"Observer did not handle the key path");
}
- (void)willChangeValueForKey:(NSString *)key {
    beginChange(self, key, NSKeyValueChangeSetting, nil, 0);
}
- (void)didChangeValueForKey:(NSString *)key {
    endChange(self, key);
}
- (void)willChange:(NSUInteger)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key {
    beginChange(self, key, kind, indexes, 0);
}
- (void)didChange:(NSUInteger)kind valuesAtIndexes:(NSIndexSet *)indexes forKey:(NSString *)key {
    endChange(self, key);
}
- (void)willChangeValueForKey:(NSString *)key
              withSetMutation:(NSUInteger)m
                 usingObjects:(NSSet *)objects {
    NSUInteger kind = m == NSKeyValueUnionSetMutation ? NSKeyValueChangeInsertion
                      : m == NSKeyValueSetSetMutation ? NSKeyValueChangeReplacement
                                                      : NSKeyValueChangeRemoval;
    beginChange(self, key, kind, nil, m);
}
- (void)didChangeValueForKey:(NSString *)key
             withSetMutation:(NSUInteger)m
                usingObjects:(NSSet *)objects {
    endChange(self, key);
}
@end
