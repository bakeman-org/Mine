/* SPDX-License-Identifier: MIT -- independent keyed writer/reader, owned files. */
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include <stdio.h>
#include <unistd.h>
#include <math.h>
@interface SoundCoder:NSCoder { @public NSMutableDictionary *values;BOOL keyed; }
- (void)encodeObject:(id)o forKey:(NSString *)k;
- (void)encodeBool:(BOOL)v forKey:(NSString *)k;
- (void)encodeFloat:(float)v forKey:(NSString *)k;
@end
@implementation SoundCoder
- (id)init {if((self=[super init])){values=[NSMutableDictionary new];keyed=YES;}return self;}
- (void)dealloc {[values release];[super dealloc];}
- (BOOL)allowsKeyedCoding {return keyed;}
- (BOOL)containsValueForKey:(NSString *)k {return [values objectForKey:k]!=nil;}
- (void)encodeObject:(id)o forKey:(NSString *)k {if(o)[values setObject:o forKey:k];}
- (void)encodeBool:(BOOL)v forKey:(NSString *)k {[values setObject:@(v) forKey:k];}
- (void)encodeFloat:(float)v forKey:(NSString *)k {[values setObject:@(v) forKey:k];}
- (id)decodeObjectForKey:(NSString *)k {return [values objectForKey:k];}
- (BOOL)decodeBoolForKey:(NSString *)k {return [[values objectForKey:k] boolValue];}
- (float)decodeFloatForKey:(NSString *)k {return [[values objectForKey:k] floatValue];}
@end
static unsigned checks;
#define CHECK(x) do{++checks;if(!(x)){fprintf(stderr,"nssound-coding:%d %s\n",__LINE__,#x);return 1;}}while(0)
int main(int argc,char**argv){@autoreleasepool{
 CHECK(argc==3);NSData *longData=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]],*shortData=[NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]];CHECK(longData&&shortData);
 NSString *file=[NSTemporaryDirectory() stringByAppendingPathComponent:[[NSProcessInfo processInfo] globallyUniqueString]];CHECK([longData writeToFile:file atomically:NO]);
 NSSound *byValue=[[NSSound alloc] initWithContentsOfFile:file byReference:NO],*byReference=[[NSSound alloc] initWithContentsOfURL:[NSURL fileURLWithPath:file] byReference:YES];CHECK(byValue&&byReference);
 byValue.volume=.3;byValue.loops=YES;byValue.currentTime=.2;
 SoundCoder *value=[SoundCoder new],*reference=[SoundCoder new];[byValue encodeWithCoder:value];[byReference encodeWithCoder:reference];
 CHECK([[value->values objectForKey:@"NSData"]isKindOfClass:NSData.class]&&![value->values objectForKey:@"NSUrl"]);CHECK([[reference->values objectForKey:@"NSUrl"]isKindOfClass:NSURL.class]&&![reference->values objectForKey:@"NSData"]);
 CHECK([shortData writeToFile:file atomically:NO]);CHECK(fabs(byReference.duration-1.2)<1e-8);
 NSSound *a=[[NSSound alloc] initWithCoder:value],*b=[[NSSound alloc] initWithCoder:reference];CHECK(a&&b&&fabs(a.duration-1.2)<1e-8&&fabs(b.duration-.12)<1e-8);CHECK(a.currentTime==0&&a.loops&&fabs(a.volume-.3)<1e-6);
 CHECK(!unlink(file.fileSystemRepresentation));CHECK(![[NSSound alloc] initWithCoder:reference]);
 NSSound *again=[[NSSound alloc] initWithCoder:value];CHECK(again&&fabs(again.duration-1.2)<1e-8);
 SoundCoder *bad=[SoundCoder new];[bad->values setObject:@"not data" forKey:@"NSSoundData"];CHECK(![[NSSound alloc] initWithCoder:bad]);
 SoundCoder *legacy=[SoundCoder new];[legacy->values setObject:longData forKey:@"NSSoundData"];[legacy->values setObject:@YES forKey:@"NSSoundLoops"];[legacy->values setObject:@"legacy-owned-device" forKey:@"NSSoundDeviceIdentifier"];[legacy->values setObject:@"LegacyMineArchiveName" forKey:@"NSSoundName"];
 NSSound *old=[[NSSound alloc]initWithCoder:legacy];CHECK(old&&old.loops&&fabs(old.duration-1.2)<1e-8&&[old.playbackDeviceIdentifier isEqual:@"legacy-owned-device"]&&[old.name isEqual:@"LegacyMineArchiveName"]&&[NSSound soundNamed:old.name]==old);[old release];[legacy release];
 [bad->values setObject:@"not data" forKey:@"NSData"];CHECK(![[NSSound alloc]initWithCoder:bad]);
 [bad->values setObject:@"not a URL object" forKey:@"NSUrl"];CHECK(![[NSSound alloc]initWithCoder:bad]);
 bad->keyed=NO;BOOL raised=NO;@try{[byValue encodeWithCoder:bad];}@catch(NSException *e){raised=[e.name isEqual:NSInvalidArgumentException]&&[e.reason isEqual:@"NSSound requires keyed coding"];}CHECK(raised);CHECK(![[NSSound alloc] initWithCoder:bad]);
 NSSound *empty=[NSSound new],*emptyCopy=[empty copy];CHECK(empty&&emptyCopy&&emptyCopy.duration==0&&![emptyCopy play]);[empty release];[emptyCopy release];
 NSMutableData *mutable=[NSMutableData dataWithData:longData];NSSound *stable=[[NSSound alloc] initWithData:mutable];CHECK(stable);mutable.length=0;SoundCoder *snapshot=[SoundCoder new];[stable encodeWithCoder:snapshot];NSSound *stableCopy=[[NSSound alloc] initWithCoder:snapshot];CHECK(stableCopy&&fabs(stableCopy.duration-1.2)<1e-8);
 [snapshot release];[stableCopy release];[stable release];[byValue release];[byReference release];[a release];[b release];[again release];[value release];[reference release];[bad release];
 printf("nssound-coding:%u checks by-value/reference URL snapshots reload missing-file malformed keyed writing copy and mutable-source ownership\n",checks);return 0;
}}
