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


#import <objc/runtime.h>
int BridgeErrorLayoutValid(void){return class_getInstanceSize(NSError.class)==40 && ivar_getOffset(class_getInstanceVariable(NSError.class,"_code"))==16 && ivar_getOffset(class_getInstanceVariable(NSError.class,"_domain"))==24 && ivar_getOffset(class_getInstanceVariable(NSError.class,"_userInfo"))==32;}
int BridgeCFErrorFamily(CFErrorRef value){return CFGetTypeID(value)==CFErrorGetTypeID() && [(id)value isKindOfClass:NSError.class];}
static NSInteger errorObjectsFreed;
@interface MineErrorInfoPayload : NSObject @end
@implementation MineErrorInfoPayload
- (void)dealloc{++errorObjectsFreed;[super dealloc];}
@end
CFErrorRef BridgeTrackedCFError(void){
    id payload=[MineErrorInfoPayload new];
    CFErrorRef result=CFErrorCreate(NULL,CFSTR("TrackedDomain"),-19,(CFDictionaryRef)@{@"payload":payload,NSLocalizedDescriptionKey:@"tracked error"});
    [payload release];return result;
}
NSInteger BridgeErrorObjectsFreed(void){return errorObjectsFreed;}
NSDictionary *BridgePayloadInfo(CFDictionaryRef info){return (NSDictionary *)info;}
NSObject *BridgeInfoPayload(NSDictionary *info){return info[@"payload"];}
@interface MineOverrideError : NSError @end
@implementation MineOverrideError
- (NSString *)domain{return @"OverrideDomain";}
- (NSInteger)code{return -71;}
- (NSDictionary *)userInfo{return @{NSLocalizedDescriptionKey:@"overridden description",NSLocalizedFailureReasonErrorKey:@"overridden reason",NSLocalizedRecoverySuggestionErrorKey:@"try again"};}
@end
NSError *BridgeOverrideNSError(void){return [[[MineOverrideError alloc]initWithDomain:@"stored base" code:1 userInfo:nil]autorelease];}
CFErrorRef BridgeMutableCFError(void){
    NSMutableString *domain=[NSMutableString stringWithString:@"original domain"];
    NSMutableDictionary *info=[NSMutableDictionary dictionaryWithDictionary:@{NSLocalizedDescriptionKey:@"original description"}];
    CFErrorRef result=CFErrorCreate(NULL,(CFStringRef)domain,23,(CFDictionaryRef)info);
    [domain setString:@"changed domain"];info[NSLocalizedDescriptionKey]=@"changed description";
    return result;
}
