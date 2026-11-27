/* SPDX-License-Identifier: MIT -- independent real dispatch eventfd readiness oracle. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <string.h>
extern int _dispatch_get_main_queue_handle_4CF(void);
static int readable(int fd){struct pollfd p={fd,POLLIN,0};int n=poll(&p,1,0);return n<0?-1:n>0&&(p.revents&POLLIN);}
static unsigned checks,failures;
#define CHECK(x) do{checks++;if(!(x)){failures++;fprintf(stderr,"FAIL:%u:%s\n",__LINE__,#x);}}while(0)
struct Context{dispatch_semaphore_t entered,enqueued;int*second;};
static void*enqueue(void*opaque){struct Context*c=opaque;dispatch_semaphore_wait(c->entered,DISPATCH_TIME_FOREVER);dispatch_async(dispatch_get_main_queue(),^{(*c->second)++;});dispatch_semaphore_signal(c->enqueued);return NULL;}
int main(int argc,char**argv){@autoreleasepool{
 CHECK(argc==2);if(argc!=2)return 2;NSRunLoop*loop=NSRunLoop.mainRunLoop;int fd=_dispatch_get_main_queue_handle_4CF();CHECK(fd>=0);CHECK(readable(fd)==0);
 __block int first=0;int second=0;BOOL concurrent=!strcmp(argv[1],"concurrent");struct Context c={dispatch_semaphore_create(0),dispatch_semaphore_create(0),&second};pthread_t worker;
 if(concurrent)CHECK(pthread_create(&worker,NULL,enqueue,&c)==0);
 dispatch_async(dispatch_get_main_queue(),^{first++;if(concurrent){dispatch_semaphore_signal(c.entered);dispatch_semaphore_wait(c.enqueued,DISPATCH_TIME_FOREVER);}});
 CHECK(readable(fd)==1);CHECK([loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:1]]);CHECK(first==1);
 int afterFirst=readable(fd);CHECK(afterFirst==(concurrent?1:0));
 if(concurrent){CHECK(second==0);CHECK(pthread_join(worker,NULL)==0);CHECK([loop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:1]]);CHECK(second==1);CHECK(readable(fd)==0);}
 printf("{\"case\":\"%s\",\"checks\":%u,\"failures\":%u,\"first\":%d,\"second\":%d,\"fd_after_first\":%d,\"fd_final\":%d}\n",argv[1],checks,failures,first,second,afterFirst,readable(fd));dispatch_release(c.entered);dispatch_release(c.enqueued);
 }return failures?1:0;}
