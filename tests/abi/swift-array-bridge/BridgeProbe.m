/* SPDX-License-Identifier: MIT */
#import "BridgeProbe.h"
#include <stdlib.h>
#include <stdio.h>
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);
static NSInteger deallocations;
@interface MineBridgeTracked : NSObject @end
@implementation MineBridgeTracked
- (void)dealloc{++deallocations;[super dealloc];}
@end
void BridgeFail(void){fflush(NULL);abort();}
NSMutableArray *BridgeStrings(void){return [NSMutableArray arrayWithArray:@[@"first",@"中🙂",@""]] ;}
NSMutableArray *BridgeTrackedArray(void){return [NSMutableArray arrayWithArray:@[[[[MineBridgeTracked alloc]init]autorelease],[[[MineBridgeTracked alloc]init]autorelease]]];}
void BridgeMutate(NSMutableArray *a){[a removeAllObjects];[a addObject:@"changed"];}
NSInteger BridgeKind(NSArray *a,NSInteger i){id o=[a objectAtIndex:i];return [o isKindOfClass:NSString.class]?1:[o isKindOfClass:NSData.class]?2:[o isKindOfClass:NSURL.class]?3:[o isKindOfClass:NSUUID.class]?4:[o isKindOfClass:NSNumber.class]?5:0;}
void *BridgePoolPush(void){return objc_autoreleasePoolPush();}
void BridgePoolPop(void *p){objc_autoreleasePoolPop(p);}
NSInteger BridgeDeallocations(void){return deallocations;}
NSError *BridgeNSError(void){return [NSError errorWithDomain:@"MineErrorDomain" code:41 userInfo:@{NSLocalizedDescriptionKey:@"real 中🙂 failure"}];}
