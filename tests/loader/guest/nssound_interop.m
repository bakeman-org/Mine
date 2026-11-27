/* SPDX-License-Identifier: MIT -- public API interop using owned sound data. */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <math.h>
#define CHECK(x) do{if(!(x)){fprintf(stderr,"sound-wire:%d:%s\n",__LINE__,#x);return 1;}}while(0)
int main(int argc,char **argv){@autoreleasepool{
 CHECK(argc==3);NSString *input=[NSString stringWithUTF8String:argv[1]],*output=[NSString stringWithUTF8String:argv[2]];
 NSError *error=nil;NSData *archive=[NSData dataWithContentsOfFile:[input stringByAppendingPathComponent:@"by-data.bplist"]];
 NSSound *s=[NSKeyedUnarchiver unarchivedObjectOfClass:NSSound.class fromData:archive error:&error];
 CHECK(s&&!error&&fabs(s.duration-1.2)<1e-8&&s.loops&&fabs(s.volume-.375)<1e-7&&s.currentTime==0);
 NSSound *copy=[s copy];CHECK(copy&&!copy.loops&&copy.currentTime==0&&fabs(copy.volume-.375)<1e-7);[copy release];
 CHECK(![s pause]&&![s resume]&&[s stop]&&[s stop]);
 // Input was independently written by plistlib with the native NSURL schema.
 NSData *refBytes=[NSData dataWithContentsOfFile:[input stringByAppendingPathComponent:@"by-reference.bplist"]];
 NSSound *ref=[NSKeyedUnarchiver unarchivedObjectOfClass:NSSound.class fromData:refBytes error:&error];
 CHECK(ref&&!error&&fabs(ref.duration-1.2)<1e-8&&!ref.loops);
 NSString *referenceFile=[input stringByAppendingPathComponent:@"owned-reference.wav"];
 NSData *replacement=[NSData dataWithContentsOfFile:[input stringByAppendingPathComponent:@"short.wav"]];CHECK(replacement&&[replacement writeToFile:referenceFile atomically:NO]);
 NSSound *reloaded=[NSKeyedUnarchiver unarchivedObjectOfClass:NSSound.class fromData:refBytes error:&error];
 CHECK(reloaded&&!error&&fabs(reloaded.duration-.12)<1e-8&&fabs(ref.duration-1.2)<1e-8);
 for(unsigned i=0;i<2;i++){
  NSString *type=i?@"NSSoundPboardType":@"com.apple.cocoa.pasteboard.sound";
  NSData *raw=[NSData dataWithContentsOfFile:[input stringByAppendingPathComponent:[NSString stringWithFormat:@"pasteboard-%u.bin",i]]];CHECK(raw);
  NSPasteboard *b=[NSPasteboard pasteboardWithUniqueName];CHECK([b declareTypes:@[type] owner:nil]>=0&&[b setData:raw forType:type]);
  CHECK([NSSound canInitWithPasteboard:b]);NSSound *p=[[NSSound alloc]initWithPasteboard:b];CHECK(p&&fabs(p.duration-1.2)<1e-8);[p release];[b releaseGlobally];
 }
 NSData *binary=[NSKeyedArchiver archivedDataWithRootObject:s requiringSecureCoding:YES error:&error];CHECK(binary&&!error);
 CHECK([binary writeToFile:[output stringByAppendingPathComponent:@"by-data.bplist"] atomically:NO]);
 NSPasteboard *b=[NSPasteboard pasteboardWithUniqueName];[s writeToPasteboard:b];
 CHECK(([b.types isEqual:@[@"com.apple.cocoa.pasteboard.sound",@"NSSoundPboardType"]]));
 for(unsigned i=0;i<2;i++)CHECK(([[b dataForType:b.types[i]]writeToFile:[output stringByAppendingPathComponent:[NSString stringWithFormat:@"pasteboard-%u.bin",i]]atomically:NO]));
 [b releaseGlobally];
 puts("sound-wire: native archive and both sound pasteboard representations read; copy/reset/idle stop; emitted reverse fixtures");return 0;
}}
