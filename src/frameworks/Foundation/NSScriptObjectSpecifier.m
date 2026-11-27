/* SPDX-License-Identifier: MIT -- generic KVC reference evaluation, not an AppleScript interpreter. */
#import <Foundation/Foundation.h>
#import "FoundationPrivate.h"
#import <objc/message.h>
#include <dispatch/dispatch.h>
@implementation NSScriptExecutionContext
@synthesize topLevelObject=_topLevelObject,objectBeingTested=_objectBeingTested,rangeContainerObject=_rangeContainerObject;
+ (NSScriptExecutionContext *)sharedScriptExecutionContext {
    static NSScriptExecutionContext *context;static dispatch_once_t once;
    dispatch_once(&once,^{context=[NSScriptExecutionContext new];});return context;
}
- (id)topLevelObject {
    @synchronized(self) { if(_topLevelObject)return [[_topLevelObject retain]autorelease]; }
    Class application=NSClassFromString(@"NSApplication");SEL shared=@selector(sharedApplication);
    return [application respondsToSelector:shared]?((id(*)(id,SEL))objc_msgSend)(application,shared):nil;
}
- (void)setTopLevelObject:(id)value { @synchronized(self) {[value retain];[_topLevelObject release];_topLevelObject=value;} }
- (id)objectBeingTested { @synchronized(self) {return [[_objectBeingTested retain]autorelease];} }
- (void)setObjectBeingTested:(id)value { @synchronized(self) {[value retain];[_objectBeingTested release];_objectBeingTested=value;} }
- (id)rangeContainerObject { @synchronized(self) {return [[_rangeContainerObject retain]autorelease];} }
- (void)setRangeContainerObject:(id)value { @synchronized(self) {[value retain];[_rangeContainerObject release];_rangeContainerObject=value;} }
- (void)dealloc {[_topLevelObject release];[_objectBeingTested release];[_rangeContainerObject release];[super dealloc];}
@end
@interface NSScriptObjectSpecifier () {
    __weak NSScriptObjectSpecifier *_childSpecifier,*_evaluationErrorSpecifier;
}
- (id)mineEvaluateContainer:(id)container;
- (void)mineSetError:(NSInteger)number;
@end
static NSArray *collection(id value) {return [value isKindOfClass:NSArray.class]?value:value?@[value]:@[];}
static SEL accessorSelector(NSString *key,NSString *suffix) {
    if(!key.length)return NULL;
    NSString *capital=[[key substringToIndex:1].uppercaseString stringByAppendingString:[key substringFromIndex:1]];
    return NSSelectorFromString([NSString stringWithFormat:@"valueIn%@With%@:",capital,suffix]);
}
@implementation NSScriptObjectSpecifier
@synthesize containerClassDescription=_containerClassDescription,containerSpecifier=_containerSpecifier,key=_key;
@synthesize containerIsObjectBeingTested=_containerIsObjectBeingTested,containerIsRangeContainerObject=_containerIsRangeContainerObject,evaluationErrorNumber=_evaluationErrorNumber;
- (instancetype)initWithContainerClassDescription:(NSScriptClassDescription *)description containerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key {
    if(![key isKindOfClass:NSString.class]||!key.length){[self release];mineRaise(NSInvalidArgumentException,@"An object specifier needs a nonempty KVC key");}
    if((self=[super init])){_containerClassDescription=[description retain];_containerSpecifier=[container retain];_key=[key copy];}return self;
}
- (instancetype)initWithContainerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key {return [self initWithContainerClassDescription:nil containerSpecifier:container key:key];}
- (void)setContainerSpecifier:(NSScriptObjectSpecifier *)container {
    if(container&&![container isKindOfClass:NSScriptObjectSpecifier.class])mineRaise(NSInvalidArgumentException,@"Invalid container specifier");
    for(NSScriptObjectSpecifier *parent=container;parent;parent=parent.containerSpecifier)if(parent==self)mineRaise(NSInvalidArgumentException,@"An object specifier cannot contain itself");
    [container retain];[_containerSpecifier release];_containerSpecifier=container;
}
- (NSScriptObjectSpecifier *)childSpecifier {return _childSpecifier;}
- (void)setChildSpecifier:(NSScriptObjectSpecifier *)specifier {_childSpecifier=specifier;}
- (void)setKey:(NSString *)key {if(![key isKindOfClass:NSString.class]||!key.length)mineRaise(NSInvalidArgumentException,@"An object specifier needs a nonempty KVC key");NSString *copy=[key copy];[_key release];_key=copy;}
- (NSScriptObjectSpecifier *)evaluationErrorSpecifier {return _evaluationErrorSpecifier;}
- (void)mineSetError:(NSInteger)number {_evaluationErrorNumber=number;_evaluationErrorSpecifier=number?self:nil;}
- (id)objectsByEvaluatingSpecifier {
    [self mineSetError:NSNoSpecifierError];id container=nil;
    if(_containerSpecifier) {
        container=[_containerSpecifier objectsByEvaluatingSpecifier];
        if(_containerSpecifier.evaluationErrorNumber){_evaluationErrorNumber=NSContainerSpecifierError;_evaluationErrorSpecifier=_containerSpecifier.evaluationErrorSpecifier?:_containerSpecifier;return nil;}
    } else {
        NSScriptExecutionContext *context=NSScriptExecutionContext.sharedScriptExecutionContext;
        container=_containerIsObjectBeingTested?context.objectBeingTested:_containerIsRangeContainerObject?context.rangeContainerObject:context.topLevelObject;
    }
    return [self objectsByEvaluatingWithContainers:container];
}
- (id)objectsByEvaluatingWithContainers:(id)containers {
    [self mineSetError:NSNoSpecifierError];
    if(!containers){[self mineSetError:NSNoTopLevelContainersSpecifierError];return nil;}
    if([containers isKindOfClass:NSArray.class]) {
        NSMutableArray *values=[NSMutableArray array];
        for(id container in containers){id value=[self objectsByEvaluatingWithContainers:container];if(_evaluationErrorNumber)return nil;[values addObject:value?:NSNull.null];}
        return [[values copy]autorelease];
    }
    @try {return [self mineEvaluateContainer:containers];}
    @catch(NSException *exception) {
        if([exception.name isEqual:NSUndefinedKeyException]){[self mineSetError:NSUnknownKeySpecifierError];return nil;}
        @throw exception;
    }
}
- (id)mineEvaluateContainer:(id)container {
    NSInteger count=-1;NSInteger *indices=NULL;
    SEL custom=@selector(indicesOfObjectsByEvaluatingObjectSpecifier:count:);
    if([container respondsToSelector:custom])indices=((NSInteger*(*)(id,SEL,id,NSInteger*))objc_msgSend)(container,custom,self,&count);
    else indices=[self indicesOfObjectsByEvaluatingWithContainer:container count:&count];
    if(_evaluationErrorNumber)return nil;
    id values=[container valueForKey:_key];
    if(count==-1)return values;
    if(count<0 || (count && !indices)){[self mineSetError:NSInternalSpecifierError];return nil;}
    NSArray *objects=collection(values);NSMutableArray *selected=[NSMutableArray array];
    for(NSInteger i=0;i<count;++i){if(indices[i]<0||(NSUInteger)indices[i]>=objects.count){[self mineSetError:NSInvalidIndexSpecifierError];return nil;}[selected addObject:objects[indices[i]]?:NSNull.null];}
    return count==1?selected.firstObject:count?[[selected copy]autorelease]:nil;
}
- (NSInteger *)indicesOfObjectsByEvaluatingWithContainer:(id)container count:(NSInteger *)count {(void)container;if(!count)mineRaise(NSInvalidArgumentException,@"A specifier index count is required");*count=-1;return NULL;}
- (void)dealloc {[_containerClassDescription release];[_containerSpecifier release];[_key release];[super dealloc];}
@end
@implementation NSPropertySpecifier
- (NSInteger *)indicesOfObjectsByEvaluatingWithContainer:(id)container count:(NSInteger *)count {return [super indicesOfObjectsByEvaluatingWithContainer:container count:count];}
@end
@implementation NSIndexSpecifier
- (instancetype)initWithContainerClassDescription:(NSScriptClassDescription *)description containerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key index:(NSInteger)index {if((self=[super initWithContainerClassDescription:description containerSpecifier:container key:key]))_index=index;return self;}
- (NSInteger *)indicesOfObjectsByEvaluatingWithContainer:(id)container count:(NSInteger *)count {
    if(!count)mineRaise(NSInvalidArgumentException,@"A specifier index count is required");
    NSArray *values=collection([container valueForKey:self.key]);
    if(_index<0||(NSUInteger)_index>=values.count){[self mineSetError:NSInvalidIndexSpecifierError];*count=0;return NULL;}
    *count=1;return &_index;
}
@end
@implementation NSNameSpecifier {
    NSInteger _resolvedIndex;
}
- (instancetype)initWithContainerClassDescription:(NSScriptClassDescription *)description containerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key name:(NSString *)name {if((self=[super initWithContainerClassDescription:description containerSpecifier:container key:key]))self.name=name;return self;}
- (id)mineEvaluateContainer:(id)container {SEL selector=accessorSelector(self.key,@"Name");if(selector&&[container respondsToSelector:selector]){id value=((id(*)(id,SEL,id))objc_msgSend)(container,selector,_name);if(value)return value;}return [super mineEvaluateContainer:container];}
- (NSInteger *)indicesOfObjectsByEvaluatingWithContainer:(id)container count:(NSInteger *)count {
    if(!count)mineRaise(NSInvalidArgumentException,@"A specifier index count is required");
    NSArray *values=collection([container valueForKey:self.key]);*count=0;
    for(NSUInteger i=0;i<values.count;++i)if([[values[i] valueForKey:@"name"]isEqual:_name]){_resolvedIndex=i;*count=1;return &_resolvedIndex;}
    [self mineSetError:NSInvalidIndexSpecifierError];return NULL;
}
- (void)dealloc {[_name release];[super dealloc];}
@end
@implementation NSUniqueIDSpecifier {
    NSInteger _resolvedIndex;
}
- (instancetype)initWithContainerClassDescription:(NSScriptClassDescription *)description containerSpecifier:(NSScriptObjectSpecifier *)container key:(NSString *)key uniqueID:(id)identifier {if((self=[super initWithContainerClassDescription:description containerSpecifier:container key:key]))_uniqueID=[identifier retain];return self;}
- (id)mineEvaluateContainer:(id)container {SEL selector=accessorSelector(self.key,@"UniqueID");if(selector&&[container respondsToSelector:selector]){id value=((id(*)(id,SEL,id))objc_msgSend)(container,selector,_uniqueID);if(value)return value;}return [super mineEvaluateContainer:container];}
- (NSInteger *)indicesOfObjectsByEvaluatingWithContainer:(id)container count:(NSInteger *)count {
    if(!count)mineRaise(NSInvalidArgumentException,@"A specifier index count is required");NSArray *values=collection([container valueForKey:self.key]);*count=0;
    for(NSUInteger i=0;i<values.count;++i)if([[values[i] valueForKey:@"uniqueID"]isEqual:_uniqueID]){_resolvedIndex=i;*count=1;return &_resolvedIndex;}[self mineSetError:NSInvalidIndexSpecifierError];return NULL;
}
- (void)dealloc {[_uniqueID release];[super dealloc];}
@end

@implementation NSObject (NSComparisonMethods)
- (BOOL)isEqualTo:(id)object { return [self isEqual:object]; }
- (BOOL)isNotEqualTo:(id)object { return ![self isEqual:object]; }
- (BOOL)isGreaterThan:(id)object { return [(id)self compare:object] == NSOrderedDescending; }
- (BOOL)isGreaterThanOrEqualTo:(id)object { return [(id)self compare:object] != NSOrderedAscending; }
- (BOOL)isLessThan:(id)object { return [(id)self compare:object] == NSOrderedAscending; }
- (BOOL)isLessThanOrEqualTo:(id)object { return [(id)self compare:object] != NSOrderedDescending; }
- (BOOL)doesContain:(id)object {
    return [self isKindOfClass:NSArray.class] && [(NSArray *)self containsObject:object];
}
- (BOOL)isLike:(NSString *)pattern { return NO; }
- (BOOL)isCaseInsensitiveLike:(NSString *)pattern { return NO; }
@end
@implementation NSString (MineScriptComparisonMethods)
- (BOOL)isLike:(NSString *)pattern {
    return [[NSPredicate predicateWithFormat:@"SELF LIKE %@", pattern] evaluateWithObject:self];
}
- (BOOL)isCaseInsensitiveLike:(NSString *)pattern {
    return [[NSPredicate predicateWithFormat:@"SELF LIKE[c] %@", pattern] evaluateWithObject:self];
}
@end
