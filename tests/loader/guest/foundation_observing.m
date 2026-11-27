/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <string.h>

@interface Profile : NSObject {
    long long _hiddenCounter;
}
@property(copy) NSString *name;
@property NSUInteger score;
@property NSRect frame;
@property(strong) Profile *child;
@property(strong) NSMutableArray *items;
@property(readonly) NSString *summary;
@end
@implementation Profile
+ (NSSet *)keyPathsForValuesAffectingSummary {
    return [NSSet setWithObject:@"name"];
}
- (NSString *)summary {
    return [@"user/" stringByAppendingString:self.name ?: @""];
}
@end
@interface Observer : NSObject
@property(strong) NSMutableArray *calls;
@property(assign) void *lastContext;
@end
@implementation Observer
- (instancetype)init {
    if ((self = [super init]))
        _calls = [NSMutableArray array];
    return self;
}
- (void)observeValueForKeyPath:(NSString *)path
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
    [self.calls addObject:change];
    self.lastContext = context;
}
@end

// Anonymous q/i/I/q is the actual 24-byte accessor encoding from the native
// application. Other record shapes check that support is based on the ABI,
// rather than that particular spelling or a named media framework type.
typedef struct { int64_t value;int32_t scale;uint32_t flags;int64_t epoch; } ObservedRecord;
typedef struct { double fraction;int64_t tag; } MixedRecord;
typedef struct { double samples[3]; } FloatingRecord;
@protocol UnrelatedForward
- (int64_t)unrelatedForward:(int64_t)value;
@end
@interface AggregateProfile : NSObject {
    ObservedRecord _record;
    NSString *_token;
}
@property ObservedRecord record;
@property MixedRecord mixed;
@property FloatingRecord floating;
@property BOOL rejectNext;
@property NSUInteger writes,fastForwards,slowForwards;
- (void)storeRecord:(ObservedRecord)value;
- (ObservedRecord)checkpoint;
- (ObservedRecord)setCheckpoint:(ObservedRecord)value;
- (NSString *)token;
- (BOOL)setToken:(NSString *)value;
@end
@implementation AggregateProfile
- (ObservedRecord)record { return _record; }
- (void)setRecord:(ObservedRecord)value {
    ++_writes;
    if(_rejectNext) {
        _rejectNext=NO;
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Rejected aggregate" userInfo:nil];
    }
    _record=value;
}
- (void)storeRecord:(ObservedRecord)value { _record=value;++_writes; }
- (ObservedRecord)checkpoint { return _record; }
- (ObservedRecord)setCheckpoint:(ObservedRecord)value {
    _record=value;++_writes;value.flags^=0x400;return value;
}
- (NSString *)token { return _token; }
- (BOOL)setToken:(NSString *)value { _token=[value copy];++_writes;return value.length>3; }
- (id)forwardingTargetForSelector:(SEL)selector { ++_fastForwards;return nil; }
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    if(selector==@selector(unrelatedForward:))return [NSMethodSignature signatureWithObjCTypes:"q24@0:8q16"];
    return [super methodSignatureForSelector:selector];
}
- (void)forwardInvocation:(NSInvocation *)invocation {
    if(invocation.selector==@selector(unrelatedForward:)) {
        int64_t value=0;[invocation getArgument:&value atIndex:2];value+=71;
        [invocation setReturnValue:&value];++_slowForwards;return;
    }
    [super forwardInvocation:invocation];
}
@end
static NSValue *recordBox(ObservedRecord value) { return [NSValue valueWithBytes:&value objCType:@encode(ObservedRecord)]; }
static ObservedRecord recordValue(NSValue *value) {
    ObservedRecord result={0};CHECK(!strcmp(value.objCType,@encode(ObservedRecord)));
    [value getValue:&result size:sizeof(result)];return result;
}
static BOOL sameRecord(ObservedRecord a,ObservedRecord b) {
    return a.value==b.value&&a.scale==b.scale&&a.flags==b.flags&&a.epoch==b.epoch;
}
static void aggregateReplacement(AggregateProfile *object,SEL selector,ObservedRecord value) {
    value.epoch+=9;[object storeRecord:value];
}
static void aggregateAccessors(void) {
    AggregateProfile *model=[AggregateProfile new];Observer *observer=[Observer new];
    ObservedRecord first={-9223372036854775000LL,600,0x104,23},second={1234567890123LL,48000,7,-12},third={87,24,9,108};
    [model setValue:recordBox(first)forKey:@"record"];
    CHECK(sameRecord(model.record,first)&&sameRecord(recordValue([model valueForKey:@"record"]),first));
    NSUInteger options=NSKeyValueObservingOptionNew|NSKeyValueObservingOptionOld|NSKeyValueObservingOptionPrior;
    [model addObserver:observer forKeyPath:@"record" options:options context:NULL];
    model.record=second;
    CHECK(observer.calls.count==2 && [observer.calls[0][NSKeyValueChangeNotificationIsPriorKey]boolValue]);
    CHECK(sameRecord(recordValue(observer.calls[1][NSKeyValueChangeOldKey]),first));
    CHECK(sameRecord(recordValue(observer.calls[1][NSKeyValueChangeNewKey]),second));
    CHECK(model.fastForwards==0 && model.slowForwards==0);
    [observer.calls removeAllObjects];[model setValue:recordBox(third)forKey:@"record"];
    CHECK(observer.calls.count==2&&sameRecord(model.record,third));
    CHECK(sameRecord(recordValue(observer.calls[1][NSKeyValueChangeOldKey]),second));
    [observer.calls removeAllObjects];model.rejectNext=YES;BOOL rejected=NO;
    @try {model.record=first;}@catch(NSException *error){rejected=[error.name isEqual:NSInvalidArgumentException];}
    CHECK(rejected&&sameRecord(model.record,third)&&observer.calls.count==1);
    [observer.calls removeAllObjects];model.record=first;
    CHECK(observer.calls.count==2&&sameRecord(recordValue(observer.calls[1][NSKeyValueChangeOldKey]),third));
    // A later swizzle of the real setter must be used by the already
    // installed observation wrapper, with exactly one notification pair.
    Method setter=class_getInstanceMethod(AggregateProfile.class,@selector(setRecord:));
    IMP saved=method_setImplementation(setter,(IMP)aggregateReplacement);
    @try {
        [observer.calls removeAllObjects];model.record=second;ObservedRecord expected=second;expected.epoch+=9;
        CHECK(observer.calls.count==2&&sameRecord(model.record,expected));
        CHECK(sameRecord(recordValue(observer.calls[1][NSKeyValueChangeNewKey]),expected));
    } @finally {method_setImplementation(setter,saved);}
    [model removeObserver:observer forKeyPath:@"record"];
    [observer.calls removeAllObjects];
    MixedRecord mixed={3.25,-810029};
    [model setValue:[NSValue valueWithBytes:&mixed objCType:@encode(MixedRecord)]forKey:@"mixed"];
    MixedRecord got={0};[[model valueForKey:@"mixed"]getValue:&got size:sizeof(got)];
    CHECK(got.fraction==mixed.fraction&&got.tag==mixed.tag);
    [model addObserver:observer forKeyPath:@"mixed" options:options context:NULL];
    mixed=(MixedRecord){-12.75,9223372036854775000LL};model.mixed=mixed;
    CHECK(observer.calls.count==2);[observer.calls[1][NSKeyValueChangeNewKey]getValue:&got size:sizeof(got)];
    CHECK(got.fraction==mixed.fraction&&got.tag==mixed.tag);
    [model removeObserver:observer forKeyPath:@"mixed"];[observer.calls removeAllObjects];
    FloatingRecord floating={{1.25,-9.5,700.125}},gotFloating={0};
    [model setValue:[NSValue valueWithBytes:&floating objCType:@encode(FloatingRecord)]forKey:@"floating"];
    [[model valueForKey:@"floating"]getValue:&gotFloating size:sizeof(gotFloating)];
    CHECK(!memcmp(&gotFloating,&floating,sizeof(floating)));
    [model addObserver:observer forKeyPath:@"floating" options:options context:NULL];
    floating=(FloatingRecord){{.25,13.5,-20.75}};model.floating=floating;
    CHECK(observer.calls.count==2);[observer.calls[1][NSKeyValueChangeNewKey]getValue:&gotFloating size:sizeof(gotFloating)];
    CHECK(!memcmp(&gotFloating,&floating,sizeof(floating)));
    [model removeObserver:observer forKeyPath:@"floating"];[observer.calls removeAllObjects];
    [model addObserver:observer forKeyPath:@"checkpoint" options:options context:NULL];
    ObservedRecord returned=[model setCheckpoint:third],expected=third;expected.flags^=0x400;
    CHECK(sameRecord(returned,expected)&&sameRecord(model.record,third)&&observer.calls.count==2);
    [model removeObserver:observer forKeyPath:@"checkpoint"];[observer.calls removeAllObjects];
    // Known object parameters still need the generic return path when the
    // setter returns BOOL, as do ordinary APIs such as NSSound.setName:.
    [model addObserver:observer forKeyPath:@"token" options:options context:NULL];
    CHECK([model setToken:@"accepted"] && observer.calls.count==2);
    CHECK([observer.calls[1][NSKeyValueChangeNewKey]isEqual:@"accepted"]);
    [observer.calls removeAllObjects];CHECK(![model setToken:@"no"]&&observer.calls.count==2);
    CHECK([observer.calls[1][NSKeyValueChangeOldKey]isEqual:@"accepted"]&&[observer.calls[1][NSKeyValueChangeNewKey]isEqual:@"no"]);
    CHECK(model.fastForwards==0&&model.slowForwards==0);
    CHECK([(id<UnrelatedForward>)model unrelatedForward:19]==90 && model.fastForwards==1&&model.slowForwards==1);
    [model removeObserver:observer forKeyPath:@"token"];
}
static void dictionaryAccessors(void) {
    NSDictionary *immutable=@{@"count":@"entry",@"branch":@{@"leaf":@7}};
    CHECK(![immutable isKindOfClass:NSMutableDictionary.class]);
    CHECK([[immutable valueForKey:@"count"]isEqual:@"entry"]);
    CHECK([[immutable valueForKey:@"@count"]unsignedIntegerValue]==2);
    CHECK(![immutable valueForKey:@"missing"]);
    CHECK([[immutable valueForKeyPath:@"branch.leaf"]integerValue]==7);
    NSDictionary *copy=[immutable copy];CHECK([copy isEqual:immutable]);
    NSMutableDictionary *mutable=[immutable mutableCopy];CHECK([mutable isKindOfClass:NSMutableDictionary.class]);
    [mutable setValue:@42 forKey:@"entry"];CHECK([[mutable valueForKey:@"entry"]integerValue]==42);
    [mutable setValue:nil forKey:@"entry"];CHECK(![mutable objectForKey:@"entry"]);
    [mutable setValue:@8 forKeyPath:@"mutableBranch.leaf"]; // A nil intermediate is a no-op.
    CHECK(!mutable[@"mutableBranch"]);
    mutable[@"mutableBranch"]=[NSMutableDictionary dictionary];
    [mutable setValue:@8 forKeyPath:@"mutableBranch.leaf"];CHECK([mutable[@"mutableBranch"][@"leaf"]integerValue]==8);
    NSDictionary *frozen=[mutable copy];CHECK(![frozen isKindOfClass:NSMutableDictionary.class]);
    for(NSMutableDictionary *created in @[[NSMutableDictionary new],[[NSMutableDictionary alloc]initWithCapacity:2],[NSMutableDictionary dictionaryWithCapacity:2],[NSMutableDictionary dictionaryWithDictionary:immutable]]) {
        CHECK([created isKindOfClass:NSMutableDictionary.class]);
        [created setValue:@3 forKey:@"value"];CHECK([created[@"value"]integerValue]==3);
        [created setValue:nil forKey:@"value"];CHECK(!created[@"value"]);
    }
}
@interface DeallocatingObserver : Observer
@property(strong) Profile *subject;
@property(assign) BOOL *removed;
@property BOOL withContext;
@end
@implementation DeallocatingObserver
- (void)dealloc {
    if (_withContext)
        [_subject removeObserver:self forKeyPath:@"score" context:_removed];
    else
        [_subject removeObserver:self forKeyPath:@"score"];
    *_removed = YES;
}
@end

/* These relationships deliberately have different storage/accessor models.
 * In particular, indexed-only relationships have no getter or _items ivar. */
@interface IndexedRelationship : NSObject {
  @public
    NSMutableArray *_data;
    NSUInteger oneInsert, oneRemove, oneReplace, manyInsert, manyRemove, manyReplace;
    NSUInteger setterCalls, batchReads, rangeReads;
}
- (void)reset:(NSArray *)values;
@end
@implementation IndexedRelationship
- (instancetype)init {
    if ((self = [super init])) _data = [@[@"a", @"b", @"c"] mutableCopy];
    return self;
}
- (void)reset:(NSArray *)values { _data = [values mutableCopy]; }
- (NSUInteger)countOfItems { return _data.count; }
- (id)objectInItemsAtIndex:(NSUInteger)index { return _data[index]; }
- (void)getItems:(id __unsafe_unretained [])buffer range:(NSRange)range {
    ++rangeReads; [_data getObjects:buffer range:range];
}
- (void)insertObject:(id)object inItemsAtIndex:(NSUInteger)index {
    ++oneInsert; [_data insertObject:object atIndex:index];
}
- (void)removeObjectFromItemsAtIndex:(NSUInteger)index {
    ++oneRemove; [_data removeObjectAtIndex:index];
}
- (void)setItems:(NSArray *)values { ++setterCalls; [self reset:values]; }
@end
@interface FullIndexedRelationship : IndexedRelationship @end
@implementation FullIndexedRelationship
- (NSArray *)itemsAtIndexes:(NSIndexSet *)indexes { ++batchReads; return [_data objectsAtIndexes:indexes]; }
- (void)insertItems:(NSArray *)values atIndexes:(NSIndexSet *)indexes {
    ++manyInsert; [_data insertObjects:values atIndexes:indexes];
}
- (void)removeItemsAtIndexes:(NSIndexSet *)indexes { ++manyRemove; [_data removeObjectsAtIndexes:indexes]; }
- (void)replaceObjectInItemsAtIndex:(NSUInteger)index withObject:(id)value {
    ++oneReplace; [_data replaceObjectAtIndex:index withObject:value];
}
- (void)replaceItemsAtIndexes:(NSIndexSet *)indexes withItems:(NSArray *)values {
    ++manyReplace; [_data replaceObjectsAtIndexes:indexes withObjects:values];
}
@end
@interface BatchRelationship : NSObject {
  @public
    NSMutableArray *_data;
    NSUInteger reads, inserts, removes, replacements;
}
@end
@implementation BatchRelationship
- (instancetype)init { if ((self = [super init])) _data = [@[@"a", @"b"] mutableCopy]; return self; }
- (NSUInteger)countOfItems { return _data.count; }
- (NSArray *)itemsAtIndexes:(NSIndexSet *)indexes { ++reads; return [_data objectsAtIndexes:indexes]; }
- (void)insertItems:(NSArray *)values atIndexes:(NSIndexSet *)indexes { ++inserts; [_data insertObjects:values atIndexes:indexes]; }
- (void)removeItemsAtIndexes:(NSIndexSet *)indexes { ++removes; [_data removeObjectsAtIndexes:indexes]; }
- (void)replaceItemsAtIndexes:(NSIndexSet *)indexes withItems:(NSArray *)values {
    ++replacements; [_data replaceObjectsAtIndexes:indexes withObjects:values];
}
@end
@interface SetterRelationship : NSObject {
    NSArray *_stored;
}
@property(copy) NSArray *items;
@property NSUInteger setterCalls;
@property BOOL rejectNext;
@end
@implementation SetterRelationship
- (NSArray *)items { return _stored; }
- (void)setItems:(NSArray *)values {
    ++_setterCalls;
    if (_rejectNext) {
        _rejectNext = NO;
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Rejected by model" userInfo:nil];
    }
    _stored = [values copy];
}
@end
@interface IvarRelationship : NSObject {
  @public
    NSMutableArray *_items;
}
@end
@implementation IvarRelationship
- (instancetype)init { if ((self = [super init])) _items = [@[@"a", @"b"] mutableCopy]; return self; }
@end
@interface ClosedIvarRelationship : IvarRelationship @end
@implementation ClosedIvarRelationship
+ (BOOL)accessInstanceVariablesDirectly { return NO; }
@end
@interface ManualIndexedRelationship : IndexedRelationship @end
@implementation ManualIndexedRelationship
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    return [key isEqual:@"items"] ? NO : [super automaticallyNotifiesObserversForKey:key];
}
- (void)insertObject:(id)object inItemsAtIndex:(NSUInteger)index {
    NSIndexSet *indexes = [NSIndexSet indexSetWithIndex:index];
    [self willChange:NSKeyValueChangeInsertion valuesAtIndexes:indexes forKey:@"items"];
    [super insertObject:object inItemsAtIndex:index];
    [self didChange:NSKeyValueChangeInsertion valuesAtIndexes:indexes forKey:@"items"];
}
@end
@interface UndefinedRelationship : NSObject {
    NSArray *_values;
}
@property NSUInteger writes;
@end
@implementation UndefinedRelationship
- (instancetype)init { if ((self = [super init])) _values = @[@"one"]; return self; }
- (id)valueForUndefinedKey:(NSString *)key { return _values; }
- (void)setValue:(id)value forUndefinedKey:(NSString *)key { ++_writes; _values = [value copy]; }
@end

static void arrayException(NSString *name, void (^operation)(void)) {
    BOOL caught = NO;
    @try { operation(); }
    @catch (NSException *exception) { caught = [exception.name isEqual:name]; }
    CHECK((caught));
}
static void arrayChange(Observer *observer, NSKeyValueChange kind, NSIndexSet *indexes,
                        NSArray *old, NSArray *fresh) {
    CHECK((observer.calls.count == 2));
    NSDictionary *prior = observer.calls[0], *change = observer.calls[1];
    CHECK(([prior[NSKeyValueChangeNotificationIsPriorKey] boolValue]));
    CHECK(([change[NSKeyValueChangeKindKey] unsignedIntegerValue] == kind));
    CHECK(([change[NSKeyValueChangeIndexesKey] isEqual:indexes]));
    CHECK((old ? [change[NSKeyValueChangeOldKey] isEqual:old] : !change[NSKeyValueChangeOldKey]));
    CHECK((fresh ? [change[NSKeyValueChangeNewKey] isEqual:fresh] : !change[NSKeyValueChangeNewKey]));
    [observer.calls removeAllObjects];
}
static void mutableArrayProxyCases(void) {
    NSUInteger bothIndices[] = {0, 2};
    NSMutableIndexSet *both = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < 2; ++i) [both addIndex:bothIndices[i]];
    FullIndexedRelationship *full = [FullIndexedRelationship new];
    NSArray *read = [full valueForKey:@"items"];
    CHECK(([read isKindOfClass:NSArray.class] && ![read isKindOfClass:NSMutableArray.class]));
    CHECK(([read isEqual:@[@"a", @"b", @"c"]]));
    NSArray *snapshot = [read copy];
    NSMutableArray *proxy = [full mutableArrayValueForKey:@"items"];
    Observer *observer = [Observer new];
    NSUInteger options = NSKeyValueObservingOptionOld | NSKeyValueObservingOptionNew | NSKeyValueObservingOptionPrior;
    [full addObserver:observer forKeyPath:@"items" options:options context:NULL];
    [proxy insertObject:@"x" atIndex:1];
    arrayChange(observer, NSKeyValueChangeInsertion, [NSIndexSet indexSetWithIndex:1], nil, @[@"x"]);
    CHECK((full->oneInsert == 1 && !full->manyInsert && !full->setterCalls));
    [proxy insertObjects:@[@"p", @"q"] atIndexes:both];
    arrayChange(observer, NSKeyValueChangeInsertion, both, nil, @[@"p", @"q"]);
    CHECK((full->manyInsert == 1 && [proxy isEqual:@[@"p", @"a", @"q", @"x", @"b", @"c"]]));
    [proxy replaceObjectAtIndex:1 withObject:@"A"];
    arrayChange(observer, NSKeyValueChangeReplacement, [NSIndexSet indexSetWithIndex:1], @[@"a"], @[@"A"]);
    CHECK((full->oneReplace == 1));
    [proxy replaceObjectsAtIndexes:both withObjects:@[@"P", @"Q"]];
    arrayChange(observer, NSKeyValueChangeReplacement, both, @[@"p", @"q"], @[@"P", @"Q"]);
    CHECK((full->manyReplace == 1));
    [proxy removeObjectsAtIndexes:both];
    arrayChange(observer, NSKeyValueChangeRemoval, both, @[@"P", @"Q"], nil);
    [proxy removeObjectAtIndex:0];
    arrayChange(observer, NSKeyValueChangeRemoval, [NSIndexSet indexSetWithIndex:0], @[@"A"], nil);
    CHECK((full->manyRemove == 1 && full->oneRemove == 1 && !full->setterCalls));
    CHECK(([snapshot isEqual:@[@"a", @"b", @"c"]] && [read isEqual:@[@"x", @"b", @"c"]]));
    id __unsafe_unretained buffer[2];
    [proxy getObjects:buffer range:NSMakeRange(1, 2)];
    CHECK((full->rangeReads == 1 && [buffer[0] isEqual:@"b"] && [buffer[1] isEqual:@"c"]));
    arrayException(NSRangeException, ^{ (void)proxy[proxy.count]; });
    arrayException(NSRangeException, ^{ [proxy insertObject:@"bad" atIndex:100]; });
    arrayException(NSRangeException, ^{ [proxy removeObjectsAtIndexes:[NSIndexSet indexSetWithIndex:100]]; });
    arrayException(NSInvalidArgumentException, ^{ [proxy addObject:nil]; });
    arrayException(NSInvalidArgumentException, ^{ [proxy replaceObjectAtIndex:0 withObject:nil]; });
    arrayException(NSInvalidArgumentException, ^{ [proxy insertObjects:@[@"one"] atIndexes:both]; });
    arrayException(NSInvalidArgumentException, ^{ [proxy removeObjectsAtIndexes:nil]; });
    CHECK((!observer.calls.count && [proxy isEqual:@[@"x", @"b", @"c"]]));
    [full removeObserver:observer forKeyPath:@"items"];
    [full reset:@[@"new"]];
    CHECK((proxy.count == 1 && [read[0] isEqual:@"new"]));
    [proxy addObjectsFromArray:proxy]; // Aliased input is read before insertion.
    CHECK(([proxy isEqual:@[@"new", @"new"]] && full->manyInsert == 2));
    [proxy setArray:@[@"a", @"b", @"c", @"d"]];
    [proxy replaceObjectsInRange:NSMakeRange(1, 2) withObjectsFromArray:proxy range:NSMakeRange(0, 3)];
    CHECK(([proxy isEqual:@[@"a", @"a", @"b", @"c", @"d"]]));
    [proxy removeAllObjects]; CHECK((!proxy.count && !read.count));

    IndexedRelationship *single = [IndexedRelationship new];
    proxy = [single mutableArrayValueForKey:@"items"];
    [single addObserver:observer forKeyPath:@"items" options:options context:NULL];
    [proxy replaceObjectsAtIndexes:both withObjects:@[@"A", @"C"]];
    arrayChange(observer, NSKeyValueChangeReplacement, both, @[@"a", @"c"], @[@"A", @"C"]);
    CHECK((single->oneRemove == 2 && single->oneInsert == 2 && !single->setterCalls));
    [single removeObserver:observer forKeyPath:@"items"];
    BatchRelationship *batch = [BatchRelationship new];
    proxy = [batch mutableArrayValueForKey:@"items"];
    CHECK(([proxy[0] isEqual:@"a"] && batch->reads == 1));
    [proxy insertObject:@"x" atIndex:1];
    [proxy replaceObjectAtIndex:0 withObject:@"A"];
    [proxy removeObjectAtIndex:2];
    CHECK((batch->inserts == 1 && batch->removes == 1 && batch->replacements == 1 && [proxy isEqual:@[@"A", @"x"]]));

    SetterRelationship *slow = [SetterRelationship new];
    slow.items = @[@"a", @"b"];
    NSArray *original = slow.items;
    proxy = [slow mutableArrayValueForKey:@"items"];
    [slow addObserver:observer forKeyPath:@"items" options:options context:NULL];
    [proxy replaceObjectAtIndex:1 withObject:@"B"];
    arrayChange(observer, NSKeyValueChangeReplacement, [NSIndexSet indexSetWithIndex:1], @[@"b"], @[@"B"]);
    CHECK((slow.setterCalls == 2 && [original isEqual:@[@"a", @"b"]] && [slow.items isEqual:@[@"a", @"B"]]));
    slow.rejectNext = YES;
    arrayException(NSInvalidArgumentException, ^{ [proxy addObject:@"rejected"]; });
    CHECK((observer.calls.count == 1 && [observer.calls[0][NSKeyValueChangeNotificationIsPriorKey] boolValue]));
    [observer.calls removeAllObjects];
    [proxy addObject:@"accepted"];
    arrayChange(observer, NSKeyValueChangeInsertion, [NSIndexSet indexSetWithIndex:2], nil, @[@"accepted"]);
    [slow removeObserver:observer forKeyPath:@"items"];
    slow.items = @[@"outside"];
    CHECK((proxy.count == 1 && [proxy[0] isEqual:@"outside"]));
    slow.items = nil; [proxy addObject:@"initialized"];
    CHECK(([slow.items isEqual:@[@"initialized"]]));

    IvarRelationship *direct = [IvarRelationship new];
    NSMutableArray *storage = direct->_items;
    proxy = [direct mutableArrayValueForKey:@"items"];
    [direct addObserver:observer forKeyPath:@"items" options:options context:NULL];
    [proxy addObject:@"c"];
    arrayChange(observer, NSKeyValueChangeInsertion, [NSIndexSet indexSetWithIndex:2], nil, @[@"c"]);
    CHECK((direct->_items == storage && [storage isEqual:@[@"a", @"b", @"c"]]));
    [direct removeObserver:observer forKeyPath:@"items"];
    direct->_items = [@[@"replacement"] mutableCopy];
    CHECK((proxy.count == 1 && [proxy[0] isEqual:@"replacement"]));
    ClosedIvarRelationship *closed = [ClosedIvarRelationship new];
    NSMutableArray *closedProxy = [closed mutableArrayValueForKey:@"items"];
    arrayException(NSUndefinedKeyException, ^{ [closedProxy addObject:@"forbidden"]; });
    CHECK(([closed->_items isEqual:@[@"a", @"b"]]));
    arrayException(NSInvalidArgumentException, ^{ (void)[direct mutableArrayValueForKey:nil]; });
    arrayException(NSInvalidArgumentException, ^{ (void)[direct mutableArrayValueForKey:@""]; });
    arrayException(NSUndefinedKeyException, ^{ [[direct mutableArrayValueForKey:@"absent"] addObject:@"bad"]; });

    ManualIndexedRelationship *manual = [ManualIndexedRelationship new];
    [manual addObserver:observer forKeyPath:@"items" options:options context:NULL];
    [[manual mutableArrayValueForKey:@"items"] insertObject:@"manual" atIndex:0];
    arrayChange(observer, NSKeyValueChangeInsertion, [NSIndexSet indexSetWithIndex:0], nil, @[@"manual"]);
    [manual removeObserver:observer forKeyPath:@"items"];
    UndefinedRelationship *dynamic = [UndefinedRelationship new];
    [[dynamic mutableArrayValueForKey:@"elements"] addObject:@"two"];
    CHECK((dynamic.writes == 1 && [[dynamic valueForKey:@"elements"] isEqual:@[@"one", @"two"]]));

    Profile *root = [Profile new], *first = [Profile new], *second = [Profile new];
    first.items = [@[@"first"] mutableCopy]; second.items = [@[@"second"] mutableCopy]; root.child = first;
    proxy = [root mutableArrayValueForKeyPath:@"child.items"];
    root.child = second; [proxy addObject:@"saved"];
    CHECK(([first.items isEqual:@[@"first", @"saved"]] && [second.items isEqual:@[@"second"]]));
    [[root mutableArrayValueForKeyPath:@"child.items"] addObject:@"current"];
    CHECK(([second.items isEqual:@[@"second", @"current"]]));
    root.child = nil; CHECK(([root mutableArrayValueForKeyPath:@"child.items"] == nil));
    arrayException(NSInvalidArgumentException, ^{ (void)[root mutableArrayValueForKeyPath:@"child..items"]; });
}
int main(void) {
    @autoreleasepool {
        aggregateAccessors();
        dictionaryAccessors();
        Profile *p = [Profile new], *a = [Profile new], *b = [Profile new];
        p.child = a;
        a.name = @"one";
        b.name = @"two";
        [p setValue:@(9223372036854775806LL) forKey:@"hiddenCounter"];
        CHECK([[p valueForKey:@"hiddenCounter"] longLongValue] == 9223372036854775806LL);
        [p setValue:@(1ULL << 55) forKey:@"score"];
        CHECK(p.score == (1ULL << 55) &&
              [[p valueForKey:@"score"] unsignedLongLongValue] == p.score);
        NSRect rect = NSMakeRect(2, 3, 4, 5);
        [p setValue:[NSValue valueWithRect:rect] forKey:@"frame"];
        CHECK(NSEqualRects([[p valueForKey:@"frame"] rectValue], rect));
        BOOL caught = NO;
        @try {
            [p setValue:nil forKey:@"score"];
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSInvalidArgumentException];
        }
        CHECK(caught);
        caught = NO;
        @try {
            (void)[p valueForKey:@"absent"];
        } @catch (NSException *e) {
            caught = [e.name isEqual:NSUndefinedKeyException] &&
                     e.userInfo[NSTargetObjectUserInfoKey] == p;
        }
        CHECK(caught);
        Observer *observer = [Observer new];
        int ctx = 0;
        [p addObserver:observer
            forKeyPath:@"child.name"
               options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld |
                       NSKeyValueObservingOptionPrior | NSKeyValueObservingOptionInitial
               context:&ctx];
        CHECK(observer.calls.count == 1 &&
              [observer.calls[0][NSKeyValueChangeNewKey] isEqual:@"one"] &&
              observer.lastContext == &ctx);
        CHECK(p.class == Profile.class && object_getClass(p) != Profile.class);
        p.child = b;
        CHECK(observer.calls.count == 3 &&
              [observer.calls[1][NSKeyValueChangeNotificationIsPriorKey] boolValue]);
        CHECK([observer.calls[2][NSKeyValueChangeOldKey] isEqual:@"one"] &&
              [observer.calls[2][NSKeyValueChangeNewKey] isEqual:@"two"]);
        a.name = @"detached";
        CHECK(observer.calls.count == 3);
        [p setValue:@"three" forKeyPath:@"child.name"];
        CHECK(observer.calls.count == 5 && [b.name isEqual:@"three"]);
        [p removeObserver:observer forKeyPath:@"child.name" context:&ctx];
        CHECK(object_getClass(p) == Profile.class && object_getClass(b) == Profile.class);
        [b addObserver:observer
            forKeyPath:@"summary"
               options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld
               context:&ctx];
        b.name = @"four";
        NSDictionary *last = observer.calls.lastObject;
        CHECK([last[NSKeyValueChangeNewKey] isEqual:@"user/four"] &&
              [last[NSKeyValueChangeOldKey] isEqual:@"user/three"]);
        [b removeObserver:observer forKeyPath:@"summary"];
        p.items = [@[ @"x", @"y" ] mutableCopy];
        [p addObserver:observer
            forKeyPath:@"items"
               options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld
               context:NULL];
        NSIndexSet *index = [NSIndexSet indexSetWithIndex:1];
        [p willChange:NSKeyValueChangeRemoval valuesAtIndexes:index forKey:@"items"];
        [p.items removeObjectAtIndex:1];
        [p didChange:NSKeyValueChangeRemoval valuesAtIndexes:index forKey:@"items"];
        last = observer.calls.lastObject;
        CHECK([last[NSKeyValueChangeOldKey] isEqual:@[ @"y" ]] && !last[NSKeyValueChangeNewKey] &&
              [last[NSKeyValueChangeIndexesKey] isEqual:index]);
        [p removeObserver:observer forKeyPath:@"items"];
        Observer *owner;
        __weak Observer *weak;
        @autoreleasepool {
            owner = [Observer new];
            weak = owner;
            [p addObserver:owner forKeyPath:@"score" options:0 context:NULL];
            owner = nil;
        }
        CHECK(!weak && object_getClass(p) == Profile.class);
        for (NSUInteger contextVariant = 0; contextVariant < 2; ++contextVariant) {
            BOOL removed = NO;
            __weak DeallocatingObserver *gone;
            @autoreleasepool {
                DeallocatingObserver *teardown = [DeallocatingObserver new];
                teardown.subject = p;
                teardown.removed = &removed;
                teardown.withContext = contextVariant;
                gone = teardown;
                [p addObserver:teardown forKeyPath:@"score" options:0 context:&removed];
                teardown = nil;
            }
            CHECK(removed && !gone && object_getClass(p) == Profile.class);
            p.score = 99; // A removed observer must receive no later notifications.
        }
        caught = NO;
        @try { [p removeObserver:observer forKeyPath:@"score"]; }
        @catch (NSException *e) { caught = [e.name isEqual:NSRangeException]; }
        CHECK(caught);
        a.score = 8;
        b.score = 13;
        CHECK(([[(@[ a, b ]) valueForKeyPath:@"@sum.score"] intValue] == 21));
        mutableArrayProxyCases();
    }
    puts("foundation-observing:typed-kvc nested-rebind dependent prior initial indexed teardown");
    return 0;
}
