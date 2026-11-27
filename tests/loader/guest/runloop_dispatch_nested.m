/* SPDX-License-Identifier: MIT -- nested main-queue snapshot must retain its next wake. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <poll.h>
#include <stdio.h>
extern int _dispatch_get_main_queue_handle_4CF(void);
static int ready(int fd){struct pollfd p={fd,POLLIN,0};int n=poll(&p,1,0);return n<0?-1:n>0&&(p.revents&POLLIN);}
int main(void){@autoreleasepool{
 NSRunLoop*loop=NSRunLoop.mainRunLoop;int fd=_dispatch_get_main_queue_handle_4CF();__block int first=0,second=0,inside=-1,result=-1;
 dispatch_async(dispatch_get_main_queue(),^{first++;dispatch_async(dispatch_get_main_queue(),^{second++;});result=CFRunLoopRunInMode(kCFRunLoopDefaultMode,0,1);inside=second;});
 [loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:1]];int pending=ready(fd);[loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.05]];int final=ready(fd);
 int ok=first==1&&inside==0&&second==1&&pending==1&&final==0;printf("{\"case\":\"nested-main-dispatch\",\"first\":%d,\"inside_second\":%d,\"second\":%d,\"inner_result\":%d,\"pending_after_outer\":%d,\"final\":%d,\"passed\":%s}\n",first,inside,second,result,pending,final,ok?"true":"false");return !ok;
}}
