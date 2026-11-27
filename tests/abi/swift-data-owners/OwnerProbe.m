/* SPDX-License-Identifier: MIT -- actual keyed archives and decoded-object lifetime. */
#import "OwnerProbe.h"
#include <stdlib.h>
#include <stdio.h>
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);
static NSInteger deallocations;
@interface MineOwnerTracked : NSObject <NSCoding> { NSString *_payload; BOOL _decoded; }
@end
@implementation MineOwnerTracked
- (instancetype)init { if((self=[super init]))_payload=[@"tracked 中🙂" retain]; return self; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_payload forKey:@"payload"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[super init])){_decoded=YES;_payload=[[coder decodeObjectForKey:@"payload"] retain];}return self;
}
- (NSString *)payload { return _payload; }
- (void)dealloc { if(_decoded)++deallocations;[_payload release];[super dealloc]; }
@end
void OwnerFail(void){fflush(NULL);abort();}
NSData *OwnerArchive(NSInteger kind){
    id object=nil;
    if(kind==0){const unichar s[]={'A',0,'e',0x301,0x4e2d,0xd83d,0xde42};object=[NSString stringWithCharacters:s length:7];}
    if(kind==1)object=[[[MineOwnerTracked alloc]init]autorelease];
    return [NSKeyedArchiver archivedDataWithRootObject:object];
}
NSData *OwnerMalformed(NSInteger kind){
    if(kind==0)return [NSData data];
    if(kind==1)return [@"not a keyed archive" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *valid=OwnerArchive(0);return [NSData dataWithBytes:valid.bytes length:valid.length/2];
}
NSString *OwnerPayload(id object){return [object payload];}
void *OwnerPoolPush(void){return objc_autoreleasePoolPush();}
void OwnerPoolPop(void *pool){objc_autoreleasePoolPop(pool);}
void OwnerReset(void){deallocations=0;}
NSInteger OwnerDeallocations(void){return deallocations;}
