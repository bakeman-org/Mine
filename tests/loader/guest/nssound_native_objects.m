/* SPDX-License-Identifier: MIT -- read native archives of owned test objects. */
#import <AppKit/AppKit.h>
#include <stdio.h>
@interface OwnedSoundDelegate:NSObject <NSSoundDelegate,NSSecureCoding>
@property(copy)NSString*token;
@end
@implementation OwnedSoundDelegate
+(BOOL)supportsSecureCoding{return YES;}
-(void)encodeWithCoder:(NSCoder*)c{[c encodeObject:self.token forKey:@"token"];}
-(id)initWithCoder:(NSCoder*)c{if((self=[super init]))self.token=[c decodeObjectOfClass:NSString.class forKey:@"token"];return self;}
-(void)dealloc{[_token release];[super dealloc];}
@end
static id decodeOwnedSoundArchive(NSString*folder,NSString*name){
 NSData*d=[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"bplist"]]];
 return [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithArray:@[NSArray.class,NSSound.class,OwnedSoundDelegate.class,NSString.class,NSData.class]]fromData:d error:NULL];
}
int main(int argc,char**argv){@autoreleasepool{
 if(argc!=3)return 2;NSString*folder=[NSString stringWithUTF8String:argv[1]];
 NSSound*solo=decodeOwnedSoundArchive(folder,@"solo");NSArray*graph=decodeOwnedSoundArchive(folder,@"graph");
 NSSound*sound=graph.count==2?graph[1]:nil;NSSound*copy=[sound copy];
 BOOL soloOK=solo&&solo.delegate==nil&&[solo.playbackDeviceIdentifier isEqual:@"mine-owned-nonexistent-device"]&&solo.loops;
 BOOL graphOK=sound&&sound.delegate==graph[0]&&[[(OwnedSoundDelegate*)sound.delegate token]isEqual:@"owned-delegate-token"];
 BOOL copyOK=sound.delegate&&copy&&copy.delegate==sound.delegate&&!copy.loops&&copy.currentTime==0&&copy.name==nil;
 NSDictionary*report=@{@"soloOK":@(soloOK),@"graphOK":@(graphOK),@"copyOK":@(copyOK),
   @"soloDelegateClass":solo.delegate?NSStringFromClass([solo.delegate class]):NSNull.null,
   @"device":solo.playbackDeviceIdentifier?:NSNull.null};
 NSData*json=[NSJSONSerialization dataWithJSONObject:report options:0 error:NULL];
 [json writeToFile:[NSString stringWithUTF8String:argv[2]]atomically:NO];[copy release];
 puts("sound-native-objects: solo device/conditional nil, live delegate graph and copy checked");return soloOK&&graphOK&&copyOK?0:1;
}}
