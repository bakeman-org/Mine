/* SPDX-License-Identifier: MIT */
#import "UUIDProbe.h"
#include <stdlib.h>
#include <stdio.h>
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);
static NSInteger deallocations;
@interface MineUUIDTracked : NSUUID @end
@implementation MineUUIDTracked
- (void)dealloc{++deallocations;[super dealloc];}
@end
void UUIDFail(void){fflush(NULL);abort();}
NSUUID *UUIDTracked(void){
 const unsigned char bytes[]={0x00,0x11,0x22,0x33,0x44,0x55,0x46,0x77,0x88,0x99,0xaa,0xbb,0xcc,0xdd,0xee,0xff};
 return [[[MineUUIDTracked alloc]initWithUUIDBytes:bytes]autorelease];
}
void *UUIDPoolPush(void){return objc_autoreleasePoolPush();}
void UUIDPoolPop(void *pool){objc_autoreleasePoolPop(pool);}
NSInteger UUIDDeallocations(void){return deallocations;}
