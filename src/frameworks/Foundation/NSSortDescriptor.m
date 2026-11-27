/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#include <Block.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSSortDescriptor.h>
#import <Foundation/NSKeyedArchiver.h>
#import <objc/message.h>
@implementation NSSortDescriptor
+ (BOOL)supportsSecureCoding {return YES;}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if(!coder.allowsKeyedCoding){[self release];mineRaise(NSInvalidUnarchiveOperationException,@"Sort descriptors require keyed coding");}
    NSString *key=[coder decodeObjectOfClass:NSString.class forKey:@"NSKey"];
    NSString *selector=[coder decodeObjectOfClass:NSString.class forKey:@"NSSelector"];
    BOOL ascending=[coder containsValueForKey:@"NSAscending"]?[coder decodeBoolForKey:@"NSAscending"]:YES;
    return [self initWithKey:key ascending:ascending selector:selector.length?NSSelectorFromString(selector):@selector(compare:)];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    if(!coder.allowsKeyedCoding||_comparator)mineRaise(NSInvalidArchiveOperationException,@"Only selector sort descriptors support keyed coding");
    [coder encodeObject:_key forKey:@"NSKey"];[coder encodeBool:_ascending forKey:@"NSAscending"];
    [coder encodeObject:NSStringFromSelector(_selector) forKey:@"NSSelector"];
    [coder encodeBool:YES forKey:@"NSReverseNullOrder"];
}
- (BOOL)isEqual:(id)object {
    if(object==self)return YES;
    if(![object isKindOfClass:NSSortDescriptor.class])return NO;
    NSSortDescriptor *other=object;
    return (_key==other.key||[_key isEqual:other.key])&&_ascending==other.ascending&&_selector==other.selector&&_comparator==other.comparator;
}
- (NSUInteger)hash {return _key.hash ^ (NSUInteger)(void *)_selector ^ (NSUInteger)(void *)_comparator ^ (_ascending?0x9e3779b9u:0);}

+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)a {
    return [[[self alloc] initWithKey:key ascending:a] autorelease];
}
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)a selector:(SEL)sel {
    return [[[self alloc] initWithKey:key ascending:a selector:sel] autorelease];
}
+ (instancetype)sortDescriptorWithKey:(NSString *)key
                            ascending:(BOOL)a
                           comparator:(NSComparator)cmp {
    return [[[self alloc] initWithKey:key ascending:a comparator:cmp] autorelease];
}
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)a {
    return [self initWithKey:key ascending:a selector:@selector(compare:)];
}
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)a selector:(SEL)sel {
    if ((self = [super init])) {
        _key = [key copy];
        _ascending = a;
        _selector = sel ?: @selector(compare:);
    }
    return self;
}
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)a comparator:(NSComparator)cmp {
    if (!cmp) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"Missing sort comparator");
    }
    if ((self = [super init])) {
        _key = [key copy];
        _ascending = a;
        _comparator = Block_copy(cmp);
    }
    return self;
}
- (NSComparisonResult)compareObject:(id)first toObject:(id)second {
    id a = _key ? [first valueForKeyPath:_key] : first,
       b = _key ? [second valueForKeyPath:_key] : second;
    if (a == b)
        return NSOrderedSame;
    NSComparisonResult result =
        !a            ? NSOrderedAscending
        : !b          ? NSOrderedDescending
        : _comparator ? _comparator(a, b)
                      : ((NSComparisonResult (*)(id, SEL, id))objc_msgSend)(a, _selector, b);
    if (!result)
        return NSOrderedSame;
    return (_ascending == (result < 0)) ? NSOrderedAscending : NSOrderedDescending;
}
- (NSSortDescriptor *)reversedSortDescriptor {
    return _comparator
               ? [[self class] sortDescriptorWithKey:_key
                                           ascending:!_ascending
                                          comparator:_comparator]
               : [[self class] sortDescriptorWithKey:_key ascending:!_ascending selector:_selector];
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)dealloc {
    [_key release];
    if (_comparator)
        Block_release(_comparator);
    [super dealloc];
}
@end
@implementation NSArray (NSSortDescriptorSorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray *)descriptors {
    return [self sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
      for (NSSortDescriptor *sort in descriptors) {
          NSComparisonResult order = [sort compareObject:a toObject:b];
          if (order != NSOrderedSame)
              return order;
      }
      return NSOrderedSame;
    }];
}
@end
@implementation NSMutableArray (NSSortDescriptorSorting)
- (void)sortUsingDescriptors:(NSArray *)ds {
    [self setArray:[self sortedArrayUsingDescriptors:ds]];
}
@end
@implementation NSSet (NSSortDescriptorSorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray *)ds {
    return [self.allObjects sortedArrayUsingDescriptors:ds];
}
@end
