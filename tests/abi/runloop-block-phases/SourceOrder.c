/* SPDX-License-Identifier: MIT -- public run-loop block/source regression. */
#include <CoreFoundation/CFRunLoop.h>
#include <stdio.h>

typedef struct State {
    CFRunLoopSourceRef source;
    unsigned calls, signals;
    int blockAt, enqueueFromSource;
} State;

static void performSource(void *context) {
    State *state=context;
    ++state->calls;
    if(state->enqueueFromSource && state->calls==1) {
        CFRunLoopPerformBlock(CFRunLoopGetCurrent(),kCFRunLoopDefaultMode,^{
            state->blockAt=(int)state->calls;
        });
    }
    if(state->calls<state->signals)CFRunLoopSourceSignal(state->source);
}

static int runCase(const char *name,unsigned signals,int fromSource,int single) {
    State state={.signals=signals,.blockAt=-1,.enqueueFromSource=fromSource};
    CFRunLoopSourceContext context={0};context.info=&state;context.perform=performSource;
    state.source=CFRunLoopSourceCreate(kCFAllocatorDefault,0,&context);
    if(!state.source)return 10;
    CFRunLoopAddSource(CFRunLoopGetCurrent(),state.source,kCFRunLoopDefaultMode);
    State *pointer=&state;
    if(!fromSource)CFRunLoopPerformBlock(CFRunLoopGetCurrent(),kCFRunLoopDefaultMode,^{
        pointer->blockAt=(int)pointer->calls;
    });
    CFRunLoopSourceSignal(state.source);
    CFRunLoopWakeUp(CFRunLoopGetCurrent());
    int result=CFRunLoopRunInMode(kCFRunLoopDefaultMode,single?0:.005,single);
    int observed=state.blockAt;unsigned calls=state.calls;
    CFRunLoopSourceInvalidate(state.source);
    /* Drain any delayed baseline block before its stack context goes away. */
    CFRunLoopRunInMode(kCFRunLoopDefaultMode,0,0);
    CFRelease(state.source);
    int expected=fromSource?1:0;
    printf("%s block_at=%d expected=%d source_calls=%u result=%d\n",name,observed,expected,calls,result);
    return observed!=expected;
}

int main(void) {
    int failures=0;
    failures+=runCase("queued_before_single_source",8,0,1);
    failures+=runCase("source_queues_block_before_return",8,1,1);
    failures+=runCase("continuously_resignalled_source",32,0,0);
    printf("block_source_failures=%d\n",failures);
    return failures?1:0;
}
