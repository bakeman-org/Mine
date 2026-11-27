/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <pthread.h>
#include <unistd.h>
#include <string.h>
static NSUInteger retained,released,hashes,equals,deaths;
static NSUInteger collide(NSMapTable *map,const void *key){(void)map;(void)key;++hashes;return 7;}
static BOOL equal(NSMapTable *map,const void *a,const void *b){(void)map;++equals;return *(const int *)a==*(const int *)b;}
static void hold(NSMapTable *map,const void *pointer){(void)map;(void)pointer;++retained;}
static void drop(NSMapTable *map,void *pointer){(void)map;(void)pointer;++released;}
@interface Lifetime:NSObject @end
@implementation Lifetime
- (void)dealloc{++deaths;[super dealloc];}
@end
static NSUInteger mapCopies;
@interface MapCopyKey : NSObject <NSCopying>
@property NSInteger number;
@end
@implementation MapCopyKey
- (NSUInteger)hash { return _number; }
- (BOOL)isEqual:(id)other { return [other isKindOfClass:MapCopyKey.class] && [other number]==_number; }
- (id)copyWithZone:(NSZone *)zone { ++mapCopies;MapCopyKey *copy=[MapCopyKey new];copy.number=_number;return copy; }
@end
static void ordinaryMapCInterop(void) {
    NSMapTable *map=[[NSMapTable alloc]initWithKeyOptions:0 valueOptions:0 capacity:0];
    id one=@1,two=@2,three=@3,four=@4,five=@5;
    NSString *first=[[NSString alloc]initWithFormat:@"equal-key-%d",17];
    NSString *equalKey=[[NSString alloc]initWithFormat:@"equal-key-%d",17];
    CHECK(first!=equalKey);
    NSMapInsert(map,first,one);CHECK([map objectForKey:equalKey]==one);
    void *key=NULL,*value=NULL;
    CHECK(NSMapMember(map,equalKey,&key,&value) && key==first && value==one);
    [map setObject:two forKey:equalKey];CHECK(NSMapGet(map,first)==two);
    CHECK(NSMapInsertIfAbsent(map,equalKey,three)==two && NSCountMapTable(map)==1);
    BOOL threw=NO;@try {NSMapInsertKnownAbsent(map,equalKey,three);}@catch(NSException *exception){threw=YES;}
    CHECK(threw && NSMapGet(map,first)==two);
    NSMapInsertKnownAbsent(map,@"other",four);
    CHECK(NSAllMapTableKeys(map).count==2 && NSAllMapTableValues(map).count==2);
    CHECK([NSStringFromMapTable(map) rangeOfString:@"equal-key-17"].location!=NSNotFound);
    NSMapTable *copy=NSCopyMapTableWithZone(map,NULL);CHECK(copy!=map && NSCompareMapTables(map,copy));
    CHECK(NSMapMember(copy,equalKey,&key,&value) && key==first && value==two);
    NSMapTable *legacy=NSCreateMapTable(NSObjectMapKeyCallBacks,NSObjectMapValueCallBacks,0);
    NSMapInsert(legacy,equalKey,two);NSMapInsert(legacy,@"other",four);
    CHECK(NSCompareMapTables(map,legacy) && NSCompareMapTables(legacy,map));
    NSMapEnumerator iterator=NSEnumerateMapTable(map);NSUInteger pairs=0;
    while(NSNextMapEnumeratorPair(&iterator,&key,&value)) {CHECK([map objectForKey:(id)key]==(id)value);++pairs;}
    NSEndMapTableEnumeration(&iterator);CHECK(pairs==2);
    NSMapRemove(map,equalKey);CHECK(![map objectForKey:first] && NSCountMapTable(map)==1 && !NSCompareMapTables(map,copy));
    [map setObject:five forKey:first];CHECK(NSMapGet(map,equalKey)==five);
    NSResetMapTable(map);CHECK(!map.count);NSFreeMapTable(copy);NSFreeMapTable(legacy);NSFreeMapTable(map);[first release];[equalKey release];
    NSMapTable *copying=[[NSMapTable alloc]initWithKeyOptions:NSMapTableCopyIn valueOptions:0 capacity:0];
    MapCopyKey *source=[MapCopyKey new];source.number=31;NSMapInsert(copying,source,@7);
    CHECK(mapCopies==1 && NSMapMember(copying,source,&key,NULL) && key!=source);void *copiedKey=key;
    copy=NSCopyMapTableWithZone(copying,NULL);
    CHECK(mapCopies==1 && NSMapMember(copy,source,&key,NULL) && key==copiedKey);
    source.number=32;NSMapInsert(copy,source,@8);CHECK(mapCopies==2 && copy.count==2);
    NSFreeMapTable(copy);NSFreeMapTable(copying);[source release];
    NSMapTable *weakKeys=[[NSMapTable alloc]initWithKeyOptions:NSMapTableWeakMemory valueOptions:0 capacity:0];
    NSMapTable *weakValues=[[NSMapTable alloc]initWithKeyOptions:0 valueOptions:NSMapTableWeakMemory capacity:0];
    @autoreleasepool {
        Lifetime *weakKey=[Lifetime new],*weakValue=[Lifetime new];
        NSMapInsert(weakKeys,weakKey,@1);NSMapInsert(weakValues,@"value",weakValue);
        CHECK(NSCountMapTable(weakKeys)==1 && NSCountMapTable(weakValues)==1);
        [weakKey release];[weakValue release];
    }
    CHECK(!NSCountMapTable(weakKeys) && !NSCountMapTable(weakValues) && !NSMapMember(weakValues,@"value",NULL,NULL));
    NSFreeMapTable(weakKeys);NSFreeMapTable(weakValues);
    NSPointerFunctionsOptions pointers=NSPointerFunctionsOpaqueMemory|NSPointerFunctionsOpaquePersonality;
    NSMapTable *opaque=[[NSMapTable alloc]initWithKeyOptions:pointers valueOptions:pointers capacity:0];
    int rawKey=1,rawValue=2;NSMapInsert(opaque,&rawKey,&rawValue);
    CHECK(NSMapGet(opaque,&rawKey)==&rawValue && NSMapMember(opaque,&rawKey,&key,&value) && key==&rawKey && value==&rawValue);
    copy=NSCopyMapTableWithZone(opaque,NULL);CHECK(NSCompareMapTables(copy,opaque));
    iterator=NSEnumerateMapTable(copy);CHECK(NSNextMapEnumeratorPair(&iterator,&key,&value) && key==&rawKey && value==&rawValue);NSEndMapTableEnumeration(&iterator);
    CHECK(NSStringFromMapTable(opaque).length>0);NSMapRemove(opaque,&rawKey);CHECK(!opaque.count);NSFreeMapTable(copy);NSFreeMapTable(opaque);
}
@interface UndoCounter:NSObject {
 NSInteger _number;NSPoint _point;
}
@property(assign) NSUndoManager *manager;
@property(readonly) NSInteger number;
@property NSPoint point;
- (void)setBoxedNumber:(NSNumber *)number;
@end
@implementation UndoCounter
- (NSInteger)number{return _number;}
- (void)setBoxedNumber:(NSNumber *)number{[_manager registerUndoWithTarget:self selector:@selector(setBoxedNumber:) object:@(_number)];_number=number.integerValue;}
- (void)setPoint:(NSPoint)point{[[_manager prepareWithInvocationTarget:self]setPoint:_point];_point=point;}
@end
typedef struct {NSUInteger a,b;} ABIIntPair;
typedef struct {NSInteger i;double d;} ABIMixed;
typedef struct {float a,b,c;} ABIFloat3;
typedef struct {int values[3];float scalar;} ABIArray;
typedef union {NSUInteger integer;double scalar;} ABIUnion;
@interface ABIValue:NSObject
- (NSPoint)point:(NSPoint)p;
- (NSRect)rectangle:(NSRect)r offset:(NSInteger)n;
- (ABIIntPair)pair:(ABIIntPair)p;
- (ABIMixed)mixed:(ABIMixed)p;
- (ABIFloat3)floats:(ABIFloat3)p;
- (ABIArray)array:(ABIArray)p;
- (ABIUnion)either:(ABIUnion)p;
- (NSPoint)spillA:(double)a b:(double)b c:(double)c d:(double)d e:(double)e f:(double)f g:(double)g pair:(NSPoint)p tail:(double)tail;
- (ABIIntPair)rollbackA:(NSInteger)a b:(NSInteger)b c:(NSInteger)c pair:(ABIIntPair)p tail:(NSInteger)tail;
- (double)longValue:(long double)value tail:(NSInteger)tail;
@end
@implementation ABIValue
- (NSPoint)point:(NSPoint)p{return NSMakePoint(p.y+1,p.x+2);}
- (NSRect)rectangle:(NSRect)r offset:(NSInteger)n{r.origin.x+=n;r.origin.y-=n;r.size.width*=2;return r;}
- (ABIIntPair)pair:(ABIIntPair)p{return (ABIIntPair){p.b+2,p.a+1};}
- (ABIMixed)mixed:(ABIMixed)p{return (ABIMixed){p.i+1,p.d*2};}
- (ABIFloat3)floats:(ABIFloat3)p{return (ABIFloat3){p.c+1,p.a+2,p.b+3};}
- (ABIArray)array:(ABIArray)p{p.values[0]+=1;p.values[1]+=2;p.values[2]+=3;p.scalar*=2;return p;}
- (ABIUnion)either:(ABIUnion)p{p.integer+=9;return p;}
- (NSPoint)spillA:(double)a b:(double)b c:(double)c d:(double)d e:(double)e f:(double)f g:(double)g pair:(NSPoint)p tail:(double)tail{return NSMakePoint(p.x+a+b+c+d+e+f+g,p.y+tail);}
- (ABIIntPair)rollbackA:(NSInteger)a b:(NSInteger)b c:(NSInteger)c pair:(ABIIntPair)p tail:(NSInteger)tail{return(ABIIntPair){p.a+tail,p.b+a+b+c};}
- (double)longValue:(long double)value tail:(NSInteger)tail{return(double)value+tail;}
@end
@interface ABIProxy:NSProxy {
 ABIValue *_target;
}
- (instancetype)initWithTarget:(ABIValue *)target;
@end
@implementation ABIProxy
- (instancetype)initWithTarget:(ABIValue *)target{_target=[target retain];return self;}
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector{return [_target methodSignatureForSelector:selector];}
- (void)forwardInvocation:(NSInvocation *)invocation{[invocation invokeWithTarget:_target];}
- (void)dealloc{[_target release];[super dealloc];}
@end
static NSCondition *condition;static BOOL ready,notified;
static void *worker(void *unused){(void)unused;@autoreleasepool{[condition lock];ready=YES;[condition signal];while(!notified)[condition wait];[condition unlock];}return NULL;}
static void uncaught(NSException *exception){if([exception.name isEqualToString:@"MineUncaught"]){write(2,"uncaught-handler: observed\n",26);_exit(73);}_exit(74);}
int main(int argc,char **argv){@autoreleasepool{if(argc>1&&!strcmp(argv[1],"--uncaught")){NSSetUncaughtExceptionHandler(uncaught);[[NSException exceptionWithName:@"MineUncaught" reason:@"real uncaught hook" userInfo:nil]raise];return 99;}
 @try{
 NSMapTable *integers=NSCreateMapTable(NSIntegerMapKeyCallBacks,NSObjectMapValueCallBacks,1);Lifetime *object=[Lifetime new];NSMapInsert(integers,NULL,object);[object release];CHECK(NSMapGet(integers,NULL)!=NULL&&[integers count]==1&&deaths==0);CHECK([integers objectForKey:nil]==(id)NSMapGet(integers,NULL));NSMapRemove(integers,NULL);CHECK([integers count]==0&&deaths==1);NSFreeMapTable(integers);
 NSMapTableKeyCallBacks keys={collide,equal,hold,drop,NULL,(void *)-1};NSMapTableValueCallBacks values={hold,drop,NULL};NSMapTable *table=NSCreateMapTable(keys,values,0);int numbers[200];for(int i=0;i<200;++i){numbers[i]=i;NSMapInsert(table,&numbers[i],&numbers[i]);}CHECK([table count]==200&&retained==400&&hashes>0&&equals>0);int same=17;CHECK(NSMapGet(table,&same)==&numbers[17]);void *stored=NULL,*value=NULL;CHECK(NSMapMember(table,&same,&stored,&value)&&stored==&numbers[17]&&value==&numbers[17]);NSMapInsert(table,&same,&same);CHECK(retained==401&&released==1);CHECK(NSMapGet(table,&same)==&same);CHECK(NSMapInsertIfAbsent(table,&same,NULL)==&same);NSMapTable *copy=NSCopyMapTableWithZone(table,NULL);CHECK(NSCompareMapTables(table,copy)&&[copy count]==200);NSMapRemove(copy,&same);CHECK(!NSCompareMapTables(table,copy));NSFreeMapTable(copy);NSResetMapTable(table);CHECK([table count]==0&&retained==released);NSFreeMapTable(table);
 NSMapTable *objects=NSCreateMapTable(NSObjectMapKeyCallBacks,NSObjectMapValueCallBacks,0);NSString *a=[NSString stringWithFormat:@"key-%d",7],*b=[NSString stringWithFormat:@"key-%d",7];NSMapInsert(objects,a,@1);NSMapInsert(objects,b,@2);CHECK([objects count]==1&&[[objects objectForKey:a] intValue]==2&&NSAllMapTableKeys(objects).count==1&&NSAllMapTableValues(objects).count==1);NSFreeMapTable(objects);
 ordinaryMapCInterop();
 NSUInteger indexes[]={2,5,9};NSIndexPath *path=[NSIndexPath indexPathWithIndexes:indexes length:3],*samePath=[NSIndexPath indexPathWithIndexes:indexes length:3];CHECK(path.length==3&&[path indexAtPosition:0]==2&&[path indexAtPosition:2]==9&&[path indexAtPosition:3]==NSNotFound);CHECK([path isEqual:samePath]&&path.hash==samePath.hash);NSIndexPath *longer=[path indexPathByAddingIndex:4];CHECK([path compare:longer]==NSOrderedAscending&&[[longer indexPathByRemovingLastIndex]isEqual:path]);NSUInteger out[2]={};[path getIndexes:out range:NSMakeRange(1,2)];CHECK(out[0]==5&&out[1]==9);NSIndexPath *empty=[[[NSIndexPath alloc]init]autorelease];CHECK(!empty.length&&![empty indexPathByRemovingLastIndex].length);
 NSData *archive=[NSKeyedArchiver archivedDataWithRootObject:path];NSIndexPath *decoded=[NSKeyedUnarchiver unarchiveObjectWithData:archive];CHECK([decoded isEqual:path]);
 condition=[NSCondition new];condition.name=@"real wait";CHECK([condition.name isEqualToString:@"real wait"]);[condition lock];pthread_t thread;CHECK(!pthread_create(&thread,NULL,worker,NULL));while(!ready)CHECK([condition waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]]);CHECK(![condition waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]]);notified=YES;[condition broadcast];[condition unlock];CHECK(!pthread_join(thread,NULL));[condition release];
 NSUndoManager *undo=[NSUndoManager new];undo.groupsByEvent=NO;UndoCounter *counter=[UndoCounter new];counter.manager=undo;
 [undo beginUndoGrouping];[counter setBoxedNumber:@7];[undo setActionName:@"Value"];[undo endUndoGrouping];CHECK(counter.number==7&&undo.canUndo&&[undo.undoActionName isEqualToString:@"Value"]);[undo undo];CHECK(counter.number==0&&undo.canRedo&&[undo.redoMenuItemTitle isEqualToString:@"Redo Value"]);[undo redo];CHECK(counter.number==7);
 [undo beginUndoGrouping];counter.point=NSMakePoint(10,20);[undo endUndoGrouping];[undo undo];CHECK(NSEqualPoints(counter.point,NSZeroPoint));[undo redo];CHECK(NSEqualPoints(counter.point,NSMakePoint(10,20)));
 [undo removeAllActions];[undo beginUndoGrouping];[counter setBoxedNumber:@10];[undo beginUndoGrouping];[counter setBoxedNumber:@20];[undo endUndoGrouping];[undo endUndoGrouping];[undo undo];CHECK(counter.number==7);[undo redo];CHECK(counter.number==20);[undo removeAllActionsWithTarget:counter];CHECK(!undo.canUndo&&!undo.canRedo);
 [undo disableUndoRegistration];[undo disableUndoRegistration];[counter setBoxedNumber:@30];[undo enableUndoRegistration];CHECK(!undo.isUndoRegistrationEnabled);[undo enableUndoRegistration];CHECK(undo.isUndoRegistrationEnabled&&!undo.canUndo);
 [undo beginUndoGrouping];NSNumber *prior=@(counter.number);[undo registerUndoWithTarget:counter handler:^(id target){[target setBoxedNumber:prior];}];[undo disableUndoRegistration];[counter setBoxedNumber:@40];[undo enableUndoRegistration];[undo endUndoGrouping];[undo undo];CHECK(counter.number==30);[undo redo];CHECK(counter.number==40);
 [undo removeAllActions];undo.levelsOfUndo=1;[undo beginUndoGrouping];[counter setBoxedNumber:@50];[undo endUndoGrouping];[undo beginUndoGrouping];[counter setBoxedNumber:@60];[undo endUndoGrouping];[undo undo];CHECK(counter.number==50&&!undo.canUndo);[undo removeAllActions];[counter release];[undo release];
 NSUndoManager *event=[NSUndoManager new];counter=[UndoCounter new];counter.manager=event;[counter setBoxedNumber:@9];CHECK(event.groupingLevel==1&&event.canUndo);[NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.01]];CHECK(event.groupingLevel==0);[event undo];CHECK(counter.number==0&&event.canRedo);[event removeAllActions];[counter release];[event release];
 ABIValue *abiTarget=[[[ABIValue alloc]init]autorelease];ABIValue *proxy=(id)[[[ABIProxy alloc]initWithTarget:abiTarget]autorelease];NSPoint point=NSMakePoint(3.5,7.25);CHECK(NSEqualPoints([proxy point:point],[abiTarget point:point]));NSRect rectangle=NSMakeRect(1,2,3,4);CHECK(NSEqualRects([proxy rectangle:rectangle offset:5],[abiTarget rectangle:rectangle offset:5]));ABIIntPair pair={10,20},actualPair=[proxy pair:pair],expectedPair=[abiTarget pair:pair];CHECK(actualPair.a==expectedPair.a&&actualPair.b==expectedPair.b);ABIMixed mixed={7,2.5},actualMixed=[proxy mixed:mixed],expectedMixed=[abiTarget mixed:mixed];CHECK(actualMixed.i==expectedMixed.i&&actualMixed.d==expectedMixed.d);ABIFloat3 floats={1.25,2.5,3.75},actualFloats=[proxy floats:floats],expectedFloats=[abiTarget floats:floats];CHECK(actualFloats.a==expectedFloats.a&&actualFloats.b==expectedFloats.b&&actualFloats.c==expectedFloats.c);ABIArray array={{1,2,3},4.5},actualArray=[proxy array:array],expectedArray=[abiTarget array:array];CHECK(!memcmp(actualArray.values,expectedArray.values,sizeof(actualArray.values))&&actualArray.scalar==expectedArray.scalar);ABIUnion either={.integer=123};CHECK([proxy either:either].integer==[abiTarget either:either].integer);CHECK(NSEqualPoints([proxy spillA:1 b:2 c:3 d:4 e:5 f:6 g:7 pair:point tail:8],[abiTarget spillA:1 b:2 c:3 d:4 e:5 f:6 g:7 pair:point tail:8]));actualPair=[proxy rollbackA:1 b:2 c:3 pair:pair tail:4];expectedPair=[abiTarget rollbackA:1 b:2 c:3 pair:pair tail:4];CHECK(actualPair.a==expectedPair.a&&actualPair.b==expectedPair.b);CHECK([proxy longValue:1.25L tail:7]==[abiTarget longValue:1.25L tail:7]);
 NSRect aligned=NSIntegralRectWithOptions(NSMakeRect(-1.3,2.2,5.4,6.6),NSAlignAllEdgesOutward);CHECK(NSEqualRects(aligned,NSMakeRect(-2,2,7,7)));NSSetUncaughtExceptionHandler(uncaught);CHECK(NSGetUncaughtExceptionHandler()==uncaught);NSSetUncaughtExceptionHandler(NULL);CHECK(NSGetUncaughtExceptionHandler()==NULL);
 puts("foundation: callback maps collision growth retention object interop condition real wait indexpath coding undo-redo nested proxy aggregate register spill stret alignment exception hook");
 }@catch(NSException *e){fprintf(stderr,"foundation private exception %s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 2;}}
 return 0;}
