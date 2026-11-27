/* SPDX-License-Identifier: MIT -- independent object lifetime and CF identity oracles. */
#import "URLProbe.h"
#import <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);
static unsigned deallocations;
@interface URLProbeTracked:NSURL @end
@implementation URLProbeTracked
- (void)dealloc { ++deallocations; [super dealloc]; }
@end
NSURL *URLProbeNew(const char *text) { return [[URLProbeTracked alloc]initWithString:[NSString stringWithUTF8String:text]]; }
NSURL *URLProbeFromCF(const char *text) { return (NSURL *)CFURLCreateWithBytes(NULL,(const UInt8 *)text,strlen(text),kCFStringEncodingUTF8,NULL); }
unsigned URLProbeDeallocations(void) { return deallocations; }
void URLProbeReset(void) { deallocations=0; }
void *URLProbePoolPush(void) { return objc_autoreleasePoolPush(); }
void URLProbePoolPop(void *pool) { objc_autoreleasePoolPop(pool); }
const char *URLProbeRoot(void) { return getenv("MINE_URL_PROBE_ROOT"); }
int URLProbeIsCFURL(NSURL *url) { return CFGetTypeID((CFTypeRef)url)==CFURLGetTypeID(); }
void URLProbeFail(void) { exit(1); }
