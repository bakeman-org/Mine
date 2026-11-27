/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <string.h>
@interface InvocationTarget : NSObject
@property BOOL relaunch,display;
@property int calls;
@end
@implementation InvocationTarget
- (void)installWithToolAndRelaunch:(BOOL)relaunch displayingUserInterface:(BOOL)display {
    _relaunch=relaunch;_display=display;++_calls;
}
- (NSInteger)sum:(char)a b:(short)b c:(int)c d:(long long)d e:(NSInteger)e f:(NSInteger)f { return a+b+c+d+e+f; }
- (double)mix:(double)a b:(double)b c:(double)c d:(double)d e:(double)e f:(double)f g:(double)g h:(double)h i:(double)i j:(double)j flag:(BOOL)flag {
    return a+b+c+d+e+f+g+h+i+j+(flag ? 1 : 0);
}
- (NSString *)text:(NSString *)object string:(char *)string { return [object stringByAppendingString:[NSString stringWithUTF8String:string]]; }
- (int)block:(int (^)(int))callback { return callback(7); }
- (void)explode { [[NSException exceptionWithName:@"InvocationTest" reason:@"expected" userInfo:nil] raise]; }
- (NSRange)aggregate { return NSMakeRange(1,2); }
@end
static NSInvocation *call(InvocationTarget *target,SEL selector) {
    NSInvocation *value=[NSInvocation invocationWithMethodSignature:[target methodSignatureForSelector:selector]];
    value.target=target;value.selector=selector;return value;
}
int main(void) {
    @autoreleasepool {
        InvocationTarget *target=[InvocationTarget new];
        NSInvocation *value=call(target,@selector(installWithToolAndRelaunch:displayingUserInterface:));
        BOOL yes=YES,no=NO;[value setArgument:&yes atIndex:2];[value setArgument:&no atIndex:3];[value invoke];
        CHECK(target.calls==1 && target.relaunch && !target.display && !value.argumentsRetained);
        BOOL read=NO;[value getArgument:&read atIndex:2];CHECK(read);
        InvocationTarget *other=[InvocationTarget new];[value invokeWithTarget:other];CHECK(other.calls==1 && target.calls==1 && value.target==other);
        value=call(target,@selector(sum:b:c:d:e:f:));
        char a=-1;short b=-2;int c=-3;long long d=-4;NSInteger e=-5,f=-6,result=0;
        [value setArgument:&a atIndex:2];[value setArgument:&b atIndex:3];[value setArgument:&c atIndex:4];
        [value setArgument:&d atIndex:5];[value setArgument:&e atIndex:6];[value setArgument:&f atIndex:7];
        [value invoke];[value getReturnValue:&result];CHECK(result==-21);
        value.target=nil;[value invoke];[value getReturnValue:&result];CHECK(result==0);
        result=49;[value setReturnValue:&result];result=0;[value getReturnValue:&result];CHECK(result==49);
        value=call(target,@selector(mix:b:c:d:e:f:g:h:i:j:flag:));
        for(NSUInteger i=0;i<10;++i){double x=i+1;[value setArgument:&x atIndex:i+2];}
        [value setArgument:&yes atIndex:12];[value invoke];double mixed=0;[value getReturnValue:&mixed];CHECK(mixed==56);
        value=call(target,@selector(text:string:));
        __weak NSString *weakString=nil;
        @autoreleasepool {
            NSString *object=[[NSString alloc] initWithFormat:@"value-%d",11];weakString=object;
            char text[]="-copied";char *pointer=text;
            [value setArgument:&object atIndex:2];[value setArgument:&pointer atIndex:3];[value retainArguments];[value retainArguments];
            [object release];memset(text,'x',sizeof(text)-1);
        }
        CHECK(weakString && value.argumentsRetained);[value invoke];NSString *text=nil;[value getReturnValue:&text];CHECK([text isEqual:@"value-11-copied"]);
        __weak InvocationTarget *weakTarget=other;
        value=call(other,@selector(explode));[value retainArguments];[other release];CHECK(weakTarget);
        BOOL raised=NO;@try{[value invoke];}@catch(NSException *error){raised=[error.name isEqual:@"InvocationTest"];}CHECK(raised);
        value.target=nil; // Retained arguments also release a replaced target.
        value=call(target,@selector(block:));
        @autoreleasepool {
            int captured=35;int (^callback)(int)=^(int n){return captured+n;};
            [value setArgument:&callback atIndex:2];[value retainArguments];
        }
        [value invoke];int answer=0;[value getReturnValue:&answer];CHECK(answer==42);
        value=call(target,@selector(aggregate));[value invoke];NSRange range={};[value getReturnValue:&range];CHECK(range.location==1&&range.length==2);
        raised=NO;@try{[value getArgument:&answer atIndex:-1];}@catch(NSException *error){raised=YES;}CHECK(raised);
        [target release];
    }
    puts("invocation:Sparkle BOOL calls scalar registers stack floats retained arguments blocks and exceptions");return 0;
}
