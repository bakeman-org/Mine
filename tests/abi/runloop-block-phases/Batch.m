/* SPDX-License-Identifier: MIT -- public run-loop block/source regression. */
#import <objc/NSObject.h>
#import <Foundation/NSException.h>
#import <Foundation/NSString.h>
#include <CoreFoundation/CFRunLoop.h>
#include <stdio.h>
typedef struct {int events[8],count,calls,flag;} State;
static void source(void *info){State *s=info;++s->calls;s->events[s->count++]=4;}
static CFRunLoopSourceRef addSource(State *state,CFStringRef mode){
    CFRunLoopSourceContext c={0};c.info=state;c.perform=source;
    CFRunLoopSourceRef item=CFRunLoopSourceCreate(NULL,0,&c);
    CFRunLoopAddSource(CFRunLoopGetCurrent(),item,mode);CFRunLoopSourceSignal(item);return item;
}
int main(void){@autoreleasepool{
    CFRunLoopRef loop=CFRunLoopGetCurrent();int failures=0;
    State a={0};State *p=&a;CFRunLoopSourceRef first=addSource(p,kCFRunLoopDefaultMode);
    CFRunLoopPerformBlock(loop,kCFRunLoopDefaultMode,^{
        p->events[p->count++]=1;
        CFRunLoopPerformBlock(loop,kCFRunLoopDefaultMode,^{p->events[p->count++]=3;});
    });
    CFRunLoopPerformBlock(loop,kCFRunLoopDefaultMode,^{p->events[p->count++]=2;});
    CFRunLoopRunInMode(kCFRunLoopDefaultMode,0,1);
    BOOL snapshot=a.count==4&&a.events[0]==1&&a.events[1]==2&&a.events[2]==4&&a.events[3]==3;
    printf("snapshot_batch=%d count=%d order=%d,%d,%d,%d\n",snapshot,a.count,a.events[0],a.events[1],a.events[2],a.events[3]);failures+=!snapshot;
    CFRunLoopSourceInvalidate(first);CFRelease(first);

    State b={0};State *q=&b;CFRunLoopSourceRef second=addSource(q,kCFRunLoopDefaultMode);BOOL caught=NO;
    CFRunLoopPerformBlock(loop,kCFRunLoopDefaultMode,^{[NSException raise:@"ExpectedBlockFailure" format:@"fixture"];});
    CFRunLoopPerformBlock(loop,kCFRunLoopDefaultMode,^{++q->flag;});
    @try{CFRunLoopRunInMode(kCFRunLoopDefaultMode,0,1);}
    @catch(NSException *exception){caught=[exception.name isEqual:@"ExpectedBlockFailure"];}
    CFRunLoopRunInMode(kCFRunLoopDefaultMode,0,1);
    BOOL remainder=caught&&b.flag==1&&b.calls==1;
    printf("exception_tail=%d caught=%d remaining_calls=%d source_calls=%d\n",remainder,caught,b.flag,b.calls);failures+=!remainder;
    CFRunLoopSourceInvalidate(second);CFRelease(second);

    State c={0},inner={0};State *outer=&c,*nested=&inner;
    CFStringRef mode=CFStringCreateWithCString(NULL,"org.mine.block-batch-nested",kCFStringEncodingUTF8);
    CFRunLoopSourceRef third=addSource(outer,kCFRunLoopDefaultMode),fourth=addSource(nested,mode);
    CFRunLoopPerformBlock(loop,kCFRunLoopDefaultMode,^{
        CFRunLoopPerformBlock(loop,mode,^{nested->flag=1;});
        CFRunLoopRunInMode(mode,0,1);outer->flag=nested->flag;
    });
    CFRunLoopPerformBlock(loop,kCFRunLoopDefaultMode,^{if(outer->flag==1)outer->flag=2;});
    CFRunLoopRunInMode(kCFRunLoopDefaultMode,0,1);
    BOOL reentry=c.flag==2&&c.calls==1&&inner.flag==1&&inner.calls==1;
    printf("nested_loop=%d outer_flag=%d source_calls=%d inner_flag=%d inner_calls=%d\n",reentry,c.flag,c.calls,inner.flag,inner.calls);failures+=!reentry;
    CFRunLoopSourceInvalidate(third);CFRunLoopSourceInvalidate(fourth);CFRelease(third);CFRelease(fourth);CFRelease(mode);
    State only={0};State *sole=&only;
    CFStringRef emptyMode=CFStringCreateWithCString(NULL,"org.mine.blocks-only",kCFStringEncodingUTF8);
    CFRunLoopPerformBlock(loop,emptyMode,^{sole->flag=1;});CFRunLoopWakeUp(loop);
    CFAbsoluteTime begin=CFAbsoluteTimeGetCurrent();
    int exhausted=CFRunLoopRunInMode(emptyMode,.3,0);
    double elapsed=CFAbsoluteTimeGetCurrent()-begin;
    BOOL onlyBlock=only.flag==1&&exhausted==kCFRunLoopRunFinished&&elapsed<.2;
    printf("blocks_only=%d flag=%d result=%d seconds=%.6f\n",onlyBlock,only.flag,exhausted,elapsed);failures+=!onlyBlock;
    CFRelease(emptyMode);
    printf("block_batch_failures=%d\n",failures);return failures?1:0;
}}
