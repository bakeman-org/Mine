/* SPDX-License-Identifier: MIT -- real guest child retains process execution target. */
#import <Foundation/Foundation.h>
#include <mine/guest_identity.h>
#include <stdio.h>
int main(int argc,char**argv){@autoreleasepool{
 if(argc!=4)return 2;
 NSTask*t=[NSTask new];t.launchPath=[NSString stringWithUTF8String:argv[1]];t.arguments=@[[NSString stringWithUTF8String:argv[2]],[NSString stringWithUTF8String:argv[3]]];NSError*error=nil;
 BOOL ok=[t launchAndReturnError:&error];if(!ok){fprintf(stderr,"owned child launch failed\n");[t release];return 3;}
 [t waitUntilExit];int status=t.terminationStatus;BOOL exited=t.terminationReason==NSTaskTerminationReasonExit;
 printf("{\"child_target_inherited\":%s,\"parent_minor\":%u,\"child_exit\":%d}\n",exited&&status==0?"true":"false",mine_guest_identity_profile()->mac_minor,status);
 [t release];return exited&&status==0?0:1;}
}
