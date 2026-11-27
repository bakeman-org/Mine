/* SPDX-License-Identifier: MIT -- independent real object/buffer lifetime oracles. */
#import "DataProbe.h"
#import <CoreFoundation/CoreFoundation.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);
static unsigned deaths, frees, unmaps;
@interface DataProbeTracked:NSData @end
@implementation DataProbeTracked
- (void)dealloc { ++deaths; [super dealloc]; }
@end
static void *pattern(NSInteger count) {
    unsigned char *bytes=malloc((size_t)(count?count:1));
    for(NSInteger i=0;i<count;i++) bytes[i]=(unsigned char)(i*17+3);
    return bytes;
}
NSData *DataProbeNew(NSInteger count) { return [[DataProbeTracked alloc]initWithBytesNoCopy:pattern(count) length:(NSUInteger)count freeWhenDone:YES]; }
NSMutableData *DataProbeMutable(NSInteger count) { return [[NSMutableData alloc]initWithBytesNoCopy:pattern(count) length:(NSUInteger)count freeWhenDone:YES]; }
NSData *DataProbeCF(NSInteger count) { void *bytes=pattern(count);NSData *result=(NSData *)CFDataCreate(NULL,bytes,count);free(bytes);return result; }
void *DataProbeAlloc(NSInteger count) { return pattern(count); }
void DataProbeFree(void *bytes, NSInteger count) { (void)count; ++frees; free(bytes); }
void *DataProbeMap(NSInteger count) { void *bytes=mmap(NULL,(size_t)count,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANON,-1,0);return bytes==MAP_FAILED?NULL:bytes; }
void DataProbeUnmap(void *bytes, NSInteger count) { if(!munmap(bytes,(size_t)count))++unmaps; }
unsigned DataProbeDeallocations(void) { return deaths; }
unsigned DataProbeFrees(void) { return frees; }
unsigned DataProbeUnmaps(void) { return unmaps; }
int DataProbeCFRead(NSData *data, NSInteger count) { CFDataRef value=(CFDataRef)data;return CFDataGetLength(value)==count && (!count || CFDataGetBytePtr(value)[0]==3); }
void DataProbeReset(void) { deaths=frees=unmaps=0; }
void *DataProbePoolPush(void) { return objc_autoreleasePoolPush(); }
void DataProbePoolPop(void *pool) { objc_autoreleasePoolPop(pool); }
const char *DataProbeRoot(void) { return getenv("MINE_DATA_PROBE_ROOT"); }
void DataProbeFail(void) { exit(1); }
