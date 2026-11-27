/* SPDX-License-Identifier: MIT -- immutable index sequences with lexicographic order. */
#import <Foundation/Foundation.h>
#import <Foundation/NSIndexPath.h>
#import "FoundationPrivate.h"
#include <string.h>
@implementation NSIndexPath {
 NSUInteger *_indexes,_count;
}
+ (BOOL)supportsSecureCoding{return YES;}
+ (instancetype)indexPathWithIndex:(NSUInteger)index{return [[[self alloc]initWithIndex:index]autorelease];}
+ (instancetype)indexPathWithIndexes:(const NSUInteger *)indexes length:(NSUInteger)length{return [[[self alloc]initWithIndexes:indexes length:length]autorelease];}
- (instancetype)init{return [self initWithIndexes:NULL length:0];}
- (instancetype)initWithIndex:(NSUInteger)index{return [self initWithIndexes:&index length:1];}
- (instancetype)initWithIndexes:(const NSUInteger *)indexes length:(NSUInteger)length{if((self=[super init])){if(length&&!indexes){[self release];mineRaise(NSInvalidArgumentException,@"Index path indexes are missing");}if(length>SIZE_MAX/sizeof(NSUInteger)){[self release];mineRaise(NSMallocException,@"Index path exceeds address space");}if(length){_indexes=malloc(length*sizeof(*_indexes));if(!_indexes){[self release];mineRaise(NSMallocException,@"Index path allocation failed");}memcpy(_indexes,indexes,length*sizeof(*_indexes));}_count=length;}return self;}
- (NSUInteger)length{return _count;}
- (NSUInteger)indexAtPosition:(NSUInteger)position{return position<_count?_indexes[position]:NSNotFound;}
- (void)getIndexes:(NSUInteger *)indexes{[self getIndexes:indexes range:NSMakeRange(0,_count)];}
- (void)getIndexes:(NSUInteger *)indexes range:(NSRange)range{mineCheckRange(range,_count);if(range.length&&!indexes)mineRaise(NSInvalidArgumentException,@"Index path output is missing");if(range.length)memcpy(indexes,_indexes+range.location,range.length*sizeof(*indexes));}
- (NSIndexPath *)indexPathByAddingIndex:(NSUInteger)index{if(_count==SIZE_MAX/sizeof(NSUInteger))mineRaise(NSMallocException,@"Index path exceeds address space");NSUInteger *buffer=mineAlloc(_count+1,sizeof(NSUInteger));if(_count)memcpy(buffer,_indexes,_count*sizeof(NSUInteger));buffer[_count]=index;NSIndexPath *path=nil;@try{path=[[[self class]alloc]initWithIndexes:buffer length:_count+1];}@finally{free(buffer);}return [path autorelease];}
- (NSIndexPath *)indexPathByRemovingLastIndex{if(!_count)return [[self retain]autorelease];return [[[[self class]alloc]initWithIndexes:_indexes length:_count-1]autorelease];}
- (NSComparisonResult)compare:(NSIndexPath *)other{if(![other isKindOfClass:NSIndexPath.class])mineRaise(NSInvalidArgumentException,@"Index paths can compare only index paths");NSUInteger n=_count<other.length?_count:other.length;for(NSUInteger i=0;i<n;++i){NSUInteger value=[other indexAtPosition:i];if(_indexes[i]<value)return NSOrderedAscending;if(_indexes[i]>value)return NSOrderedDescending;}return _count<other.length?NSOrderedAscending:_count>other.length?NSOrderedDescending:NSOrderedSame;}
- (BOOL)isEqual:(id)other{return self==other||([other isKindOfClass:NSIndexPath.class]&&[self compare:other]==NSOrderedSame);}
- (NSUInteger)hash{NSUInteger value=_count;for(NSUInteger i=0;i<_count;++i)value=(value*16777619)^_indexes[i];return value;}
- (id)copyWithZone:(NSZone *)zone{(void)zone;return [self retain];}
- (void)encodeWithCoder:(NSCoder *)coder{[coder encodeInteger:_count forKey:@"NS.length"];[coder encodeBytes:(const uint8_t *)_indexes length:_count*sizeof(*_indexes) forKey:@"Mine.indexes"];}
- (instancetype)initWithCoder:(NSCoder *)coder{if(![coder containsValueForKey:@"NS.length"]||![coder containsValueForKey:@"Mine.indexes"]){[self release];mineRaise(NSInvalidUnarchiveOperationException,@"Unsupported index path archive encoding");}NSInteger count=[coder decodeIntegerForKey:@"NS.length"];NSUInteger bytes=0;const uint8_t *indexes=[coder decodeBytesForKey:@"Mine.indexes" returnedLength:&bytes];if(count<0||(NSUInteger)count>SIZE_MAX/sizeof(NSUInteger)||bytes!=(NSUInteger)count*sizeof(NSUInteger)){[self release];mineRaise(NSInvalidUnarchiveOperationException,@"Malformed index path archive");}return [self initWithIndexes:(const NSUInteger *)indexes length:count];}
- (NSString *)description{NSMutableArray *items=[NSMutableArray array];for(NSUInteger i=0;i<_count;++i)[items addObject:[NSNumber numberWithUnsignedInteger:_indexes[i]]];return items.description;}
- (void)dealloc{free(_indexes);[super dealloc];}
@end
