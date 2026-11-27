/* SPDX-License-Identifier: MIT -- authored reentrancy and exception-lifetime tests. */
#import <Foundation/NSNetServices.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static NSUInteger browserDeaths;
@interface ProbeBrowser:NSNetServiceBrowser @end
@implementation ProbeBrowser
- (void)dealloc {browserDeaths++;[super dealloc];}
@end
@interface Observer:NSObject<NSNetServiceBrowserDelegate> {
@public NSString *type,*expectedName;NSUInteger errors,starts,stops,found,throws;BOOL restart,throwStart,throwError,wrongThread;
}
@end
@implementation Observer
- (void)netServiceBrowserWillSearch:(NSNetServiceBrowser*)b {
    (void)b;if(!NSThread.isMainThread)wrongThread=YES;starts++;
    if(throwStart){throwStart=NO;throws++;@throw [NSException exceptionWithName:@"AuthoredDNSException" reason:@"start delegate" userInfo:nil];}
}
- (void)netServiceBrowserDidStopSearch:(NSNetServiceBrowser*)b {(void)b;stops++;if(!NSThread.isMainThread)wrongThread=YES;}
- (void)netServiceBrowser:(NSNetServiceBrowser*)b didNotSearch:(NSDictionary*)error {
    (void)error;errors++;if(!NSThread.isMainThread)wrongThread=YES;
    if(restart){restart=NO;[b stop];[b searchForServicesOfType:type inDomain:@"local."];}
    if(throwError){throwError=NO;throws++;@throw [NSException exceptionWithName:@"AuthoredDNSException" reason:@"notice delegate" userInfo:nil];}
}
- (void)netServiceBrowser:(NSNetServiceBrowser*)b didFindService:(NSNetService*)service moreComing:(BOOL)more {
    (void)b;(void)more;if([service.name isEqual:expectedName])found++;if(!NSThread.isMainThread)wrongThread=YES;
}
@end
static void pump(NSTimeInterval seconds){NSDate*until=[NSDate dateWithTimeIntervalSinceNow:seconds];while(until.timeIntervalSinceNow>0)[NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until];}
static void until(Observer*d,NSTimeInterval seconds,BOOL wantFound){NSDate*end=[NSDate dateWithTimeIntervalSinceNow:seconds];while(end.timeIntervalSinceNow>0 && !(wantFound?d->found:d->throws))[NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.05]];}
int main(int argc,char**argv){@autoreleasepool {
    if(argc<2)return 2;BOOL ok=NO;
    if(!strcmp(argv[1],"restart")){
        if(argc!=4)return 2;Observer*d=[Observer new];d->type=[[NSString stringWithUTF8String:argv[2]]copy];d->expectedName=[[NSString stringWithUTF8String:argv[3]]copy];d->restart=YES;
        ProbeBrowser*b=[ProbeBrowser new];b.delegate=d;[b searchForServicesOfType:@"invalid type" inDomain:@"local."];until(d,4,YES);NSUInteger stoppedBefore=d->stops;[b stop];pump(.1);ok=d->errors==1&&d->starts>=2&&d->found==1&&!d->wrongThread;
        printf("{\"case\":\"error_stop_restart_actual_avahi_find\",\"errors\":%lu,\"starts\":%lu,\"stops_before_final\":%lu,\"stops_after_final\":%lu,\"found\":%lu,\"wrong_thread\":%d,\"pass\":%d}\n",(unsigned long)d->errors,(unsigned long)d->starts,(unsigned long)stoppedBefore,(unsigned long)d->stops,(unsigned long)d->found,d->wrongThread,ok);b.delegate=nil;[b release];[d->type release];[d->expectedName release];[d release];
    }else if(!strcmp(argv[1],"operation-throw")||!strcmp(argv[1],"notice-throw")){
        BOOL operation=!strcmp(argv[1],"operation-throw"),caught=NO;__weak ProbeBrowser*weak=nil;Observer*d=[Observer new];NSUInteger before=browserDeaths;
        @autoreleasepool {
            ProbeBrowser*b=[ProbeBrowser new];weak=b;b.delegate=d;
            [b scheduleInRunLoop:NSRunLoop.currentRunLoop forMode:@"AuthoredNeverPumpedMode"];
            @try {
                if(operation){d->throwStart=YES;[b searchForServicesOfType:@"_minecallback._tcp." inDomain:@"local."];}
                else {d->throwError=YES;[b searchForServicesOfType:nil inDomain:@"local."];}
                until(d,2,NO);
            }@catch(NSException*e){caught=[e.name isEqual:@"AuthoredDNSException"];}
            b.delegate=nil;[b stop];[b release];
        }
        pump(.05);ok=caught&&d->throws==1&&!weak&&browserDeaths==before+1&&!d->wrongThread;
        printf("{\"case\":\"%s\",\"caught\":%d,\"throws\":%lu,\"owner_weak_nil\":%d,\"browser_deaths_delta\":%lu,\"pass\":%d}\n",argv[1],caught,(unsigned long)d->throws,weak==nil,(unsigned long)(browserDeaths-before),ok);[d release];
    }else return 2;
    fflush(stdout);return ok?0:1;
}}
