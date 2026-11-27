/* SPDX-License-Identifier: MIT -- own bundled Application-service discovery and launch, using existing NSTask/ExecSpawn. */
#import "NSXPCInternal.h"
#import <mine/extension_metadata.h>
#import <Foundation/NSBundle.h>
#import <Foundation/NSFileManager.h>
#import <Foundation/NSProcessInfo.h>
#import <Foundation/NSTask.h>
#import <Foundation/NSThread.h>
#include <unistd.h>
@interface NSTask (MineApplicationServiceLaunch)
- (BOOL)mineLaunchApplicationServiceAndReturnError:(NSError **)error;
@end
static NSString*child(NSString*a,NSString*b){return[a stringByAppendingPathComponent:b];}
static void addContainer(NSMutableArray*containers,NSMutableSet*seen,NSBundle*b){if(!b)return;NSString*path=b.bundlePath;if([seen containsObject:path])return;[seen addObject:path];[containers addObject:b];}
NSBundle *mineXPCResolveService(NSString*identifier,NSError**error){
 NSMutableArray*containers=[NSMutableArray array];NSMutableSet*seen=[NSMutableSet set];addContainer(containers,seen,NSBundle.mainBundle);for(NSBundle*b in NSBundle.allFrameworks)addContainer(containers,seen,b);for(NSBundle*b in NSBundle.allBundles)addContainer(containers,seen,b);
 NSFileManager*fs=NSFileManager.defaultManager;NSBundle*match=nil;
 for(NSUInteger index=0;index<containers.count;index++){
  NSBundle*container=containers[index];NSString*path=container.bundlePath;
  // Only standard bundle containers are traversed. Identifier lookup never turns into a path or an executable-name policy.
  for(NSString*frameworkRoot in @[container.privateFrameworksPath,child(path,@"Frameworks")])for(NSString*name in[fs contentsOfDirectoryAtPath:frameworkRoot error:NULL])if([name.pathExtension.lowercaseString isEqual:@"framework"])addContainer(containers,seen,[NSBundle bundleWithPath:child(frameworkRoot,name)]);
  for(NSString*serviceRoot in @[child(path,@"Contents/XPCServices"),child(path,@"XPCServices")])for(NSString*name in[fs contentsOfDirectoryAtPath:serviceRoot error:NULL]){
   if(![name.pathExtension.lowercaseString isEqual:@"xpc"])continue;NSBundle*b=[NSBundle bundleWithPath:child(serviceRoot,name)];if(![b.bundleIdentifier isEqual:identifier])continue;
   if(match&&![match.bundlePath isEqual:b.bundlePath]){if(error)*error=mineXPCError(4099,@"The bundled XPC service identifier is ambiguous");return nil;}match=b;
  }
 }
 if(!match){if(error)*error=mineXPCError(4099,@"No matching bundled XPC service exists");return nil;}
 return mineXPCValidateServiceBundle(match,error)?match:nil;
}
BOOL mineXPCValidateServiceBundle(NSBundle*match,NSError**error){
 NSDictionary*info=mineExtensionInfo(match,error);if(!info)return NO;NSDictionary*service=info[@"XPCService"];NSString*type=[service isKindOfClass:NSDictionary.class]?service[@"ServiceType"]:nil,*loop=[service isKindOfClass:NSDictionary.class]?service[@"RunLoopType"]:nil;
 if(![info[@"CFBundlePackageType"]isEqual:@"XPC!"]||![type isEqual:@"Application"]){if(error)*error=mineXPCError(4099,@"This bundle is not an Application XPC service");return NO;}
 if(loop&&![loop isEqual:@"dispatch_main"]&&![loop isEqual:@"NSRunLoop"]){if(error)*error=mineXPCError(4099,@"The XPC service requires an unsupported application or extension host");return NO;}
 if(service[@"_AdditionalSubServices"]){if(error)*error=mineXPCError(4099,@"Additional XPC subservices need a real service host");return NO;}
 if(!match.executablePath){if(error)*error=mineXPCError(4099,@"The XPC service executable does not exist");return NO;}return YES;
}
NSXPCListenerEndpoint *mineXPCFreshServiceEndpoint(void){NSXPCListener*l=[[NSXPCListener anonymousListener]retain];NSXPCListenerEndpoint*endpoint=[[l.endpoint retain]autorelease];[l invalidate];[l release];return endpoint;}
NSTask *mineXPCLaunchService(NSBundle*b,NSXPCListenerEndpoint*endpoint,NSError**error){
 struct mine_xpc_endpoint address;if(![endpoint mineGetAddress:&address]){if(error)*error=mineXPCError(4099,@"Invalid XPC activation address");return nil;}
 NSMutableDictionary*env=[NSMutableDictionary dictionaryWithDictionary:NSProcessInfo.processInfo.environment];env[@"MINE_NSXPC_SERVICE_ENDPOINT"]=[[NSData dataWithBytes:&address length:sizeof(address)]base64EncodedStringWithOptions:0];env[@"MINE_NSXPC_SERVICE_IDENTIFIER"]=b.bundleIdentifier;
 NSTask*task=[[[NSTask alloc]init]autorelease];task.executableURL=b.executableURL;task.environment=env;
 // Dedicated service attrs give the child a fresh signal state through the existing
 // ExecSpawn normalizer; the sending libdispatch worker's mask is not modified.
 if(![task mineLaunchApplicationServiceAndReturnError:error])return nil;return task;
}
void mineXPCRetireService(NSTask*task){
 if(!task)return;[task retain];[NSThread detachNewThreadWithBlock:^{@autoreleasepool{usleep(300000);if(task.running)[task terminate];[task waitUntilExit];[task release];}}];
}
