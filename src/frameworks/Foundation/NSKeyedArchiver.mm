/* SPDX-License-Identifier: MIT -- own object-table encoding using Mine's plist writer. */
#import <Foundation/Foundation.h>
#import <Foundation/NSKeyedArchiver.h>
#import "MinePlist.h"
#import <objc/runtime.h>
#include <unordered_map>
#include <vector>
NSExceptionName const NSInvalidArchiveOperationException=@"NSInvalidArchiveOperationException";
namespace {
[[noreturn]] void archiveFailure(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArchiveOperationException reason:reason userInfo:nil];
}
Class builtin(id object) {
    for(Class c in @[NSMutableString.class,NSMutableData.class,NSMutableArray.class,
                    NSMutableDictionary.class,NSMutableSet.class,NSString.class,NSData.class,
                    NSNumber.class,NSArray.class,NSDictionary.class,NSSet.class,NSDate.class,
                    NSURL.class,NSUUID.class,NSError.class,NSNull.class])
        if([object isKindOfClass:c])return c;
    return Nil;
}
NSMutableDictionary *globalClassNames;
}
@interface MineArchiveConditionalUID : MinePlistUID {uint64_t _resolved;}
@property(readwrite) uint64_t value;
@end
@implementation MineArchiveConditionalUID
@synthesize value=_resolved;
@end
@interface NSKeyedArchiver () {
    NSMutableArray *_objects,*_retained;
    NSMutableDictionary *_top,*_frame,*_classes,*_classNames;
    NSMutableData *_destination;
    NSData *_encoded;
    std::unordered_map<void *,NSUInteger> _indices;
    std::vector<std::pair<id,MineArchiveConditionalUID *>> _conditional;
    BOOL _secure,_finished,_started;
    NSPropertyListFormat _outputFormat;
}
- (MinePlistUID *)mineReference:(id)object;
@end
@implementation NSKeyedArchiver
- (instancetype)init {
    if((self=[super init])) {
        _objects=[[NSMutableArray alloc] initWithObjects:@"$null",nil];
        _retained=[NSMutableArray new];_top=[NSMutableDictionary new];_frame=_top;
        _classes=[NSMutableDictionary new];_classNames=[NSMutableDictionary new];
        _outputFormat=NSPropertyListBinaryFormat_v1_0;
    }
    return self;
}
- (instancetype)initForWritingWithMutableData:(NSMutableData *)data {
    if(![data isKindOfClass:NSMutableData.class]){[self release];archiveFailure(@"Expected mutable destination data");}
    if((self=[self init]))_destination=[data retain];return self;
}
- (instancetype)initRequiringSecureCoding:(BOOL)secure {if((self=[self init]))_secure=secure;return self;}
- (void)dealloc {
    [_objects release];[_retained release];[_top release];[_classes release];
    [_classNames release];[_destination release];[_encoded release];[super dealloc];
}
- (BOOL)allowsKeyedCoding {return YES;}
- (BOOL)requiresSecureCoding {return _secure;}
- (void)setRequiresSecureCoding:(BOOL)value {
    if(_started&&value!=_secure)archiveFailure(@"Secure coding must be selected before encoding");
    _secure=value;
}
- (NSPropertyListFormat)outputFormat {return _outputFormat;}
- (void)setOutputFormat:(NSPropertyListFormat)value {
    if(_finished || (value!=NSPropertyListBinaryFormat_v1_0&&value!=NSPropertyListXMLFormat_v1_0))
        archiveFailure(@"Invalid keyed archive output format");_outputFormat=value;
}
+ (void)setClassName:(NSString *)name forClass:(Class)cls {
    if(!cls || (name&&![name isKindOfClass:NSString.class]))archiveFailure(@"Invalid class-name mapping");
    @synchronized(NSKeyedArchiver.class) {
        if(!globalClassNames)globalClassNames=[NSMutableDictionary new];
        NSString *key=NSStringFromClass(cls);
        if(name)globalClassNames[key]=[[name copy] autorelease];else [globalClassNames removeObjectForKey:key];
    }
}
+ (NSString *)classNameForClass:(Class)cls {
    @synchronized(NSKeyedArchiver.class){return [[[globalClassNames objectForKey:NSStringFromClass(cls)] retain] autorelease];}
}
- (void)setClassName:(NSString *)name forClass:(Class)cls {
    if(_finished || !cls || (name&&![name isKindOfClass:NSString.class]))archiveFailure(@"Invalid class-name mapping");
    NSString *key=NSStringFromClass(cls);if(name)_classNames[key]=[[name copy] autorelease];else [_classNames removeObjectForKey:key];
}
- (NSString *)classNameForClass:(Class)cls {return _classNames[NSStringFromClass(cls)] ?: [NSKeyedArchiver classNameForClass:cls];}
- (void)mineField:(id)value key:(NSString *)key {
    if(_finished || ![key isKindOfClass:NSString.class])archiveFailure(@"Invalid or finished keyed encoding");
    _started=YES;_frame[key]=value;
}
- (MinePlistUID *)mineClassReference:(Class)cls {
    NSString *name=[self classNameForClass:cls] ?: NSStringFromClass(cls);
    if(!name.length)archiveFailure(@"Missing archive class name");
    MinePlistUID *found=_classes[name];if(found)return found;
    NSMutableArray *hierarchy=[NSMutableArray array];
    for(Class c=cls;c;c=class_getSuperclass(c))
        [hierarchy addObject:[self classNameForClass:c] ?: NSStringFromClass(c)];
    NSUInteger index=_objects.count;
    [_objects addObject:@{@"$classname":name,@"$classes":hierarchy}];
    MinePlistUID *uid=[MinePlistUID uid:index];_classes[name]=uid;return uid;
}
- (NSArray *)mineReferences:(id<NSFastEnumeration>)sequence {
    NSMutableArray *values=[NSMutableArray array];for(id object in sequence)[values addObject:[self mineReference:object]];return values;
}
- (MinePlistUID *)mineReference:(id)object {
    if(!object)return [MinePlistUID uid:0];
    auto found=_indices.find((void *)object);if(found!=_indices.end())return [MinePlistUID uid:found->second];
    Class type=builtin(object),actual=[object class];
    if(!type) {
        if(_secure && (![actual respondsToSelector:@selector(supportsSecureCoding)] || ![(Class<NSSecureCoding>)actual supportsSecureCoding]))
            archiveFailure(@"Object does not support secure coding");
        if(![object respondsToSelector:@selector(encodeWithCoder:)])archiveFailure(@"Object does not support NSCoding");
        if([object respondsToSelector:@selector(classForCoder)]) {
            Class alternate=(Class)[object performSelector:@selector(classForCoder)];if(alternate)actual=alternate;
        }
        type=actual;
    }
    NSUInteger index=_objects.count;_indices[(void *)object]=index;[_retained addObject:object];
    // Escape a literal nil-marker string as a typed NSString record; a raw
    // object-table "$null" denotes an absent object in native keyed archives.
    if((type==NSString.class && ![object isEqual:@"$null"]) || type==NSData.class || type==NSNumber.class) {
        id snapshot=[object copy];[_objects addObject:snapshot];[snapshot release];return [MinePlistUID uid:index];
    }
    NSMutableDictionary *record=[NSMutableDictionary dictionary];[_objects addObject:record];
    record[@"$class"]=[self mineClassReference:type];
    NSMutableDictionary *prior=_frame;_frame=record;
    @try {
        if(type==NSString.class || type==NSMutableString.class)record[@"NS.string"]=[[(NSString *)object copy] autorelease];
        else if(type==NSMutableData.class)record[@"NS.data"]=[[(NSData *)object copy] autorelease];
        else if(type==NSArray.class || type==NSMutableArray.class || type==NSSet.class || type==NSMutableSet.class)
            record[@"NS.objects"]=[self mineReferences:object];
        else if(type==NSDictionary.class || type==NSMutableDictionary.class) {
            NSMutableArray *keys=[NSMutableArray array],*values=[NSMutableArray array];
            for(id key in object){[keys addObject:[self mineReference:key]];[values addObject:[self mineReference:[object objectForKey:key]]];}
            record[@"NS.keys"]=keys;record[@"NS.objects"]=values;
        } else if(type==NSDate.class)record[@"NS.time"]=@([object timeIntervalSinceReferenceDate]);
        else if(type==NSURL.class) {
            record[@"NS.base"]=[self mineReference:[object baseURL]];
            record[@"NS.relative"]=[self mineReference:[object relativeString]];
        } else if(type==NSUUID.class) {
            unsigned char bytes[16];[object getUUIDBytes:bytes];record[@"NS.uuidbytes"]=[NSData dataWithBytes:bytes length:16];
        } else if(type==NSError.class) {
            record[@"NSDomain"]=[self mineReference:[object domain]];record[@"NSCode"]=@([object code]);
            record[@"NSUserInfo"]=[self mineReference:[object userInfo]];
        } else if(type!=NSNull.class)[(id<NSCoding>)object encodeWithCoder:self];
    } @finally {_frame=prior;}
    return [MinePlistUID uid:index];
}
- (void)encodeObject:(id)object forKey:(NSString *)key {
    if(_finished || ![key isKindOfClass:NSString.class])archiveFailure(@"Invalid or finished keyed encoding");
    _started=YES;[self mineField:[self mineReference:object] key:key];
}
- (void)encodeConditionalObject:(id)object forKey:(NSString *)key {
    MineArchiveConditionalUID *reference=[[[MineArchiveConditionalUID alloc] init] autorelease];[self mineField:reference key:key];
    if(object){[_retained addObject:object];[_retained addObject:reference];_conditional.emplace_back(object,reference);}
}
#define ENCODE(Name,T) -(void)encode##Name:(T)value forKey:(NSString *)key {[self mineField:@(value) key:key];}
ENCODE(Bool,BOOL) ENCODE(Int,int) ENCODE(Int32,int32_t) ENCODE(Int64,int64_t)
ENCODE(Integer,NSInteger) ENCODE(Float,float) ENCODE(Double,double)
- (void)encodeBytes:(const uint8_t *)bytes length:(NSUInteger)length forKey:(NSString *)key {
    if(!bytes&&length)archiveFailure(@"Missing bytes");[self mineField:[NSData dataWithBytes:bytes length:length] key:key];
}
- (void)encodePoint:(NSPoint)value forKey:(NSString *)key {[self mineField:NSStringFromPoint(value) key:key];}
- (void)encodeSize:(NSSize)value forKey:(NSString *)key {[self mineField:NSStringFromSize(value) key:key];}
- (void)encodeRect:(NSRect)value forKey:(NSString *)key {[self mineField:NSStringFromRect(value) key:key];}
- (void)finishEncoding {
    if(_finished)return;
    for(const auto &entry:_conditional) {
        auto found=_indices.find((void *)entry.first);entry.second.value=found==_indices.end()?0:found->second;
    }
    NSError *error=nil;NSData *data=[NSPropertyListSerialization dataWithPropertyList:
        @{@"$archiver":@"NSKeyedArchiver",@"$version":@100000,@"$objects":_objects,@"$top":_top}
        format:_outputFormat options:0 error:&error];
    if(!data)archiveFailure(error.localizedDescription ?: @"Cannot serialize keyed archive");
    _encoded=[data copy];
    if(_destination){[_destination setLength:data.length];if(data.length)memcpy(_destination.mutableBytes,data.bytes,data.length);}
    _finished=YES;
}
- (NSData *)encodedData {if(!_finished)[self finishEncoding];return [[_encoded retain] autorelease];}
+ (NSData *)archivedDataWithRootObject:(id)object {
    NSKeyedArchiver *writer=[[self alloc] initRequiringSecureCoding:NO];
    @try {[writer encodeObject:object forKey:NSKeyedArchiveRootObjectKey];[writer finishEncoding];return [[writer.encodedData retain] autorelease];}
    @finally {[writer release];}
}
+ (NSData *)archivedDataWithRootObject:(id)object requiringSecureCoding:(BOOL)secure error:(NSError **)error {
    if(error)*error=nil;NSKeyedArchiver *writer=[[self alloc] initRequiringSecureCoding:secure];
    @try {[writer encodeObject:object forKey:NSKeyedArchiveRootObjectKey];[writer finishEncoding];return [[writer.encodedData retain] autorelease];}
    @catch(NSException *exception) {
        if(error)*error=[NSError errorWithDomain:NSCocoaErrorDomain code:4866 userInfo:@{NSLocalizedDescriptionKey:exception.reason ?: @"Invalid archive"}];return nil;
    } @finally {[writer release];}
}
+ (BOOL)archiveRootObject:(id)object toFile:(NSString *)path {
    return [[self archivedDataWithRootObject:object] writeToFile:path atomically:YES];
}
@end
