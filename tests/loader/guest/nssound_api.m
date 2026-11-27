/* SPDX-License-Identifier: MIT -- owned sound files and object-state checks. */
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
static unsigned checks;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"nssound-api:%d %s\n",__LINE__,#x);return 1;}}while(0)
int main(int argc,char **argv){@autoreleasepool{
 CHECK(argc==2);NSData*data=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];CHECK(data);
 NSSound*sound=[[NSSound alloc] initWithData:data];CHECK(sound);CHECK(fabs(sound.duration-1.2)<1e-8);CHECK(!sound.isPlaying&&!sound.loops&&sound.volume==1&&sound.currentTime==0);
 CHECK(![sound pause]&&![sound resume]&&[sound stop]);sound.volume=.25;CHECK(sound.volume==.25);sound.volume=2;CHECK(sound.volume==1);sound.volume=-2;CHECK(sound.volume==0);
 sound.currentTime=.3;CHECK(fabs(sound.currentTime-.3)<.00003);sound.loops=YES;
 NSSound*copy=[sound copy];CHECK(copy&&copy!=sound&&copy.duration==sound.duration&&copy.currentTime==0&&!copy.loops&&copy.volume==0);
 CHECK([sound setName:@"MineOwnSound"]);CHECK([NSSound soundNamed:@"MineOwnSound"]==sound);CHECK(![copy setName:@"MineOwnSound"]);CHECK([sound setName:nil]);CHECK([copy setName:@"MineOwnSound"]);CHECK([NSSound soundNamed:@"MineOwnSound"]==copy);CHECK([copy setName:nil]);
 CHECK(![[NSSound alloc] initWithData:[NSData dataWithBytes:"bogus" length:5]]);CHECK(![[NSSound alloc] initWithContentsOfFile:@"/mine-owned-missing-file.wav" byReference:YES]);
 [copy release];[sound release];printf("nssound-api:%u checks PCM data init state time volume copy and name registry\n",checks);return 0;
}}
