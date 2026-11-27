/* SPDX-License-Identifier: MIT -- real generic keyed writer + typed reader. */
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#import <Foundation/NSKeyedArchiver.h>
#include <stdio.h>
#include <unistd.h>
#include <math.h>
static unsigned checks;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"nssound-archive:%d %s\n",__LINE__,#x);return 1;}}while(0)
int main(int argc,char**argv){@autoreleasepool{
 CHECK(argc==4);NSString*directory=[NSString stringWithUTF8String:argv[3]];NSData*large=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]],*small=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]];CHECK(large&&small);NSString*path=[directory stringByAppendingPathComponent:@"真实声音.wav"];CHECK([large writeToFile:path atomically:NO]);
 NSSound*value=[[NSSound alloc] initWithContentsOfFile:path byReference:NO];CHECK(value);value.loops=YES;value.volume=.4;value.currentTime=.2;value.playbackDeviceIdentifier=@"owned-unavailable-device";CHECK([value setName:@"MineArchiveSound"]);
 NSError*error=nil;NSData*binary=[NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:&error];CHECK(binary&&!error&&binary.length>8&&!memcmp(binary.bytes,"bplist00",8));CHECK([binary writeToFile:[directory stringByAppendingPathComponent:@"by-data.bplist"] atomically:NO]);
 // Native archives preserve the sound data/device, not the global registry name.
 NSSound*conflict=nil;@try{conflict=[NSKeyedUnarchiver unarchivedObjectOfClass:[NSSound class] fromData:binary error:&error];}@catch(NSException*e){(void)e;}CHECK(conflict&&!conflict.name&&[NSSound soundNamed:@"MineArchiveSound"]==value);error=nil;
 CHECK([value setName:nil]);NSSound*decoded=[NSKeyedUnarchiver unarchivedObjectOfClass:[NSSound class] fromData:binary error:&error];CHECK(decoded&&!error);CHECK(decoded.name==nil&&[NSSound soundNamed:@"MineArchiveSound"]==nil);CHECK(decoded.loops&&fabs(decoded.volume-.4)<1e-6&&decoded.currentTime==0&&fabs(decoded.duration-1.2)<1e-8);CHECK([decoded.playbackDeviceIdentifier isEqual:@"owned-unavailable-device"]);CHECK([decoded setName:nil]);
 error=nil;CHECK(![NSKeyedUnarchiver unarchivedObjectOfClass:[NSString class] fromData:binary error:&error]&&error);
 NSSound*reference=[[NSSound alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path] byReference:YES];CHECK(reference);error=nil;NSData*ref=[NSKeyedArchiver archivedDataWithRootObject:reference requiringSecureCoding:YES error:&error];CHECK(ref&&!error&&[ref writeToFile:[directory stringByAppendingPathComponent:@"by-reference.bplist"] atomically:NO]);
 CHECK([small writeToFile:path atomically:NO]);NSSound*newRef=[NSKeyedUnarchiver unarchivedObjectOfClass:[NSSound class] fromData:ref error:&error];CHECK(newRef&&!error&&fabs(newRef.duration-.12)<1e-8);CHECK(fabs(reference.duration-1.2)<1e-8);
 error=nil;NSSound*unchanged=[NSKeyedUnarchiver unarchivedObjectOfClass:[NSSound class] fromData:binary error:&error];CHECK(unchanged&&!error&&fabs(unchanged.duration-1.2)<1e-8);CHECK([unchanged setName:nil]);
 CHECK(!unlink(path.fileSystemRepresentation));error=nil;NSSound*missing=nil;@try{missing=[NSKeyedUnarchiver unarchivedObjectOfClass:[NSSound class] fromData:ref error:&error];}@catch(NSException*e){(void)e;}CHECK(!missing);
 [value release];[reference release];printf("nssound-archive:%u checks real binary keyed writer byData/reference secure class device/name volume loops snapshot reload missing-resource native-unnamed-clones\n",checks);return 0;
}}
