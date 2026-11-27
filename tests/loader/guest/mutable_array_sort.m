/* SPDX-License-Identifier: MIT -- authored mutable selector sort semantics. */
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <limits.h>
static unsigned checks, alive, comparisons, throwAt;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"mutable-array-sort line%d: %s\n",__LINE__,#x);return 1;}}while(0)
@interface SortItem : NSObject {
    NSInteger _key, _tag;
}
@property(readonly) NSInteger key, tag;
- (instancetype)initWithKey:(NSInteger)key tag:(NSInteger)tag;
- (NSComparisonResult)byKey:(SortItem *)other;
- (NSComparisonResult)descendingKey:(SortItem *)other;
- (NSComparisonResult)throwingKey:(SortItem *)other;
@end
@implementation SortItem
- (instancetype)initWithKey:(NSInteger)key tag:(NSInteger)tag {if((self=[super init])){_key=key;_tag=tag;alive++;}return self;}
- (NSInteger)key{return _key;}
- (NSInteger)tag{return _tag;}
- (NSComparisonResult)byKey:(SortItem *)other {comparisons++;return _key<other.key?LONG_MIN:_key>other.key?LONG_MAX:NSOrderedSame;}
- (NSComparisonResult)descendingKey:(SortItem *)other {comparisons++;return _key>other.key?NSOrderedAscending:_key<other.key?NSOrderedDescending:NSOrderedSame;}
- (NSComparisonResult)throwingKey:(SortItem *)other {if(++comparisons==throwAt)@throw [NSException exceptionWithName:@"SortProbeException" reason:@"authored selector throw" userInfo:nil];return _key<other.key?NSOrderedAscending:_key>other.key?NSOrderedDescending:NSOrderedSame;}
- (void)dealloc{alive--;[super dealloc];}
@end
int main(void){
 NSAutoreleasePool *outer=[NSAutoreleasePool new];
 NSMutableArray *empty=[NSMutableArray new];CHECK([empty respondsToSelector:@selector(sortUsingSelector:)]);comparisons=0;[empty sortUsingSelector:@selector(byKey:)];CHECK(empty.count==0&&comparisons==0);[empty release];
 @autoreleasepool{
  NSMutableArray *a=[NSMutableArray array];
  for(NSInteger i=0;i<128;i++){SortItem *o=[[SortItem alloc]initWithKey:(i*7)%5 tag:i];[a addObject:o];[o release];}
  NSArray *identity=[[a copy]autorelease];CHECK(a.count==128&&alive==128);
  [a sortUsingSelector:@selector(byKey:)];CHECK(a.count==128&&alive==128&&comparisons>0);
  NSInteger key=-1,tag=-1;for(SortItem *o in a){CHECK([identity indexOfObjectIdenticalTo:o]!=NSNotFound);CHECK(o.key>=key);if(o.key==key)CHECK(o.tag>tag);key=o.key;tag=o.tag;}
  NSArray *ascending=[[a copy]autorelease];[a sortUsingSelector:@selector(byKey:)];for(NSUInteger i=0;i<a.count;i++)CHECK(a[i]==ascending[i]);
  [a sortUsingSelector:@selector(descendingKey:)];key=LONG_MAX;tag=-1;for(SortItem *o in a){CHECK(o.key<=key);if(o.key==key)CHECK(o.tag>tag);key=o.key;tag=o.tag;}
  [a sortUsingSelector:@selector(byKey:)];for(NSUInteger i=0;i<a.count;i++)CHECK(a[i]==ascending[i]);
  SortItem *same=a[3];[a addObject:same];[a sortUsingSelector:@selector(byKey:)];unsigned seen=0;for(id o in a)if(o==same)seen++;CHECK(seen==2&&a.count==129&&alive==128);
 }
 CHECK(alive==0);
 @autoreleasepool{
  NSMutableArray *a=[NSMutableArray array];for(NSInteger i=0;i<32;i++){SortItem *o=[[SortItem alloc]initWithKey:31-i tag:i];[a addObject:o];[o release];}
  NSArray *before=[[a copy]autorelease];comparisons=0;throwAt=6;BOOL caught=NO;
  @try{[a sortUsingSelector:@selector(throwingKey:)];}@catch(NSException *exception){CHECK([exception.name isEqualToString:@"SortProbeException"]);caught=YES;}
  CHECK(caught&&comparisons==throwAt&&a.count==before.count&&alive==32);for(NSUInteger i=0;i<a.count;i++)CHECK(a[i]==before[i]);
  [a sortUsingSelector:@selector(byKey:)];for(NSUInteger i=0;i<a.count;i++)CHECK([(SortItem *)a[i]key]==(NSInteger)i);
 }
 CHECK(alive==0);
 NSMutableArray *owner=[NSMutableArray new];
 @autoreleasepool{
  for(NSInteger i=0;i<3;i++){SortItem *o=[[SortItem alloc]initWithKey:2-i tag:i];[owner addObject:o];[o release];}
  CHECK(alive==3);[owner sortUsingSelector:@selector(byKey:)];CHECK(alive==3);[owner removeAllObjects];CHECK(alive==3);
 }
 CHECK(alive==0&&owner.count==0);[owner release];
 NSMutableArray *strings=[NSMutableArray arrayWithArray:@[@"z",@"a",@"a",@"b"]];[strings sortUsingSelector:@selector(compare:)];CHECK(([strings isEqualToArray:@[@"a",@"a",@"b",@"z"]]));
 [outer drain];CHECK(alive==0);
 puts("mutable-array-sort:selector stable duplicates identity empty ownership throw-atomicity");return 0;
}
