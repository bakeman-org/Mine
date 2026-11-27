/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <string.h>
int mine_check_bridged_string(void *raw, const unsigned char *bytes, long count, long units) {
    id object=(id)raw;
    if(![object isKindOfClass:NSString.class])return 0;
    NSString *string=object;
    if(string.length!=(NSUInteger)units)return 0;
    NSData *data=[string dataUsingEncoding:NSUTF8StringEncoding];
    if(!data || data.length!=(NSUInteger)count || (count && memcmp(data.bytes,bytes,(size_t)count)))return 0;
    NSString *expected=[[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding];
    BOOL hashes=string.hash==expected.hash;
    [expected release];
    if(!hashes)return 0;
    if(CFGetTypeID((CFTypeRef)string)!=CFStringGetTypeID())return 0;
    return 1;
}


void *mine_make_objc_string(int kind) {
    switch(kind) {
    case 0:return [@"CocoaASCII" retain];
    case 1:return [[NSString alloc] initWithString:@"ObjC Unicode 🌏 e\u0301"];
    case 2:{const unichar units[]={'A',0,'B'};return [[NSString alloc] initWithCharacters:units length:3];}
    case 3:return [[NSMutableString alloc] initWithString:@"mutable snapshot"];
    default:return nil;
    }
}

void mine_mutate_objc_string(void *raw) { [(NSMutableString *)raw appendString:@" modified"]; }
#include <stdio.h>
#define CHECK(condition) do { if(!(condition)){fprintf(stderr,"String conversion check failed at %d\n",__LINE__);return 92;} }while(0)
static int checkBytes(void) {
    NSString *value=@"A🌏B";
    uint8_t out[32];memset(out,0xa5,sizeof(out));
    NSUInteger used=99;NSRange remaining=NSMakeRange(99,99);
    CHECK([value getBytes:NULL maxLength:0 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0,4) remainingRange:&remaining]);
    CHECK(used==6 && remaining.location==4 && remaining.length==0);
    CHECK([value getBytes:out maxLength:4 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0,4) remainingRange:&remaining]);
    CHECK(used==1 && out[0]=='A' && out[1]==0xa5 && remaining.location==1 && remaining.length==3);
    CHECK([value getBytes:out maxLength:4 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:remaining remainingRange:&remaining]);
    const uint8_t emoji[]={0xf0,0x9f,0x8c,0x8f};
    CHECK(used==4 && !memcmp(out,emoji,4) && remaining.location==3 && remaining.length==1);
    CHECK(![value getBytes:out maxLength:0 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0,4) remainingRange:&remaining]);
    CHECK(used==0 && remaining.location==0 && remaining.length==4);
    CHECK([value getBytes:out maxLength:32 usedLength:&used encoding:NSASCIIStringEncoding options:0 range:NSMakeRange(0,4) remainingRange:&remaining]);
    CHECK(used==1 && remaining.location==1 && remaining.length==3);
    CHECK([value getBytes:out maxLength:32 usedLength:&used encoding:NSASCIIStringEncoding options:NSStringEncodingConversionAllowLossy range:NSMakeRange(0,4) remainingRange:&remaining]);
    CHECK(used==3 && !memcmp(out,"A?B",3) && remaining.length==0);
    CHECK([@"é" getBytes:out maxLength:32 usedLength:&used encoding:NSISOLatin1StringEncoding options:0 range:NSMakeRange(0,1) remainingRange:&remaining]);
    CHECK(used==1 && out[0]==0xe9 && remaining.length==0);
    const uint8_t big[]={0,0x41,0xd8,0x3c,0xdf,0x0f,0,0x42};
    CHECK([value getBytes:out maxLength:32 usedLength:&used encoding:NSUTF16BigEndianStringEncoding options:0 range:NSMakeRange(0,4) remainingRange:&remaining]);
    CHECK(used==8 && !memcmp(out,big,8) && remaining.length==0);
    CHECK([@"A" getBytes:out maxLength:32 usedLength:&used encoding:NSUTF8StringEncoding options:NSStringEncodingConversionExternalRepresentation range:NSMakeRange(0,1) remainingRange:&remaining]);
    const uint8_t bom[]={0xef,0xbb,0xbf,'A'};CHECK(used==4 && !memcmp(out,bom,4));
    const unichar broken[]={0xd800};NSString *invalid=[NSString stringWithCharacters:broken length:1];
    CHECK(![invalid getBytes:out maxLength:32 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0,1) remainingRange:&remaining]);
    CHECK(used==0 && remaining.length==1);
    CHECK([invalid getBytes:out maxLength:32 usedLength:&used encoding:NSUTF8StringEncoding options:NSStringEncodingConversionAllowLossy range:NSMakeRange(0,1) remainingRange:&remaining]);
    CHECK(used==1 && out[0]=='?' && remaining.length==0);
    CHECK([@"" getBytes:out maxLength:0 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0,0) remainingRange:&remaining]);
    CHECK(used==0 && remaining.location==0 && remaining.length==0);
    CHECK(![value getBytes:out maxLength:32 usedLength:&used encoding:0xdeadbeef options:0 range:NSMakeRange(0,4) remainingRange:&remaining]);
    CHECK(used==0 && remaining.length==4);
    BOOL raised=NO;
    @try{[value getBytes:out maxLength:32 usedLength:&used encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(3,2) remainingRange:&remaining];}
    @catch(NSException *exception){raised=[exception.name isEqualToString:NSRangeException];}
    CHECK(raised);
    puts("NSString byte conversion boundaries passed");
    return 0;
}
extern void mine_do_bridge(void);
int main(void) {
    @autoreleasepool {
        @try { mine_do_bridge(); int result=checkBytes();if(result)return result; }
        @catch(NSException *exception) {
            fprintf(stderr,"Bridge exception: %s: %s\n",exception.name.UTF8String,exception.reason.UTF8String);
            return 90;
        }
    }
    return 0;
}
