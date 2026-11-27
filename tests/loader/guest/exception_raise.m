/* SPDX-License-Identifier: MIT -- exact formatted exception names/reasons, no catch-any-success. */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <stdarg.h>
@interface CustomException:NSException @end
@implementation CustomException @end
static void listRaise(NSExceptionName name,NSString *format,...) {
    va_list args;va_start(args,format);
    @try{[NSException raise:name format:format arguments:args];}
    @finally{va_end(args);}
}
int main(void) {@autoreleasepool {
    NSException *direct=[NSException exceptionWithName:NSGenericException reason:@"direct throw" userInfo:nil];
    CHECK(!direct.callStackReturnAddresses && !direct.callStackSymbols);
    @try { @throw direct; }
    @catch(NSException *exception) {
        NSArray *addresses=exception.callStackReturnAddresses,*symbols=exception.callStackSymbols;
        CHECK(addresses.count>0 && symbols.count==addresses.count);
        CHECK([addresses.firstObject unsignedLongLongValue]!=0 && [symbols.firstObject isKindOfClass:NSString.class]);
        @try { [exception raise]; }
        @catch(NSException *again) {
            CHECK(again==exception && [again.callStackReturnAddresses isEqual:addresses] && [again.callStackSymbols isEqual:symbols]);
        }
    }
    BOOL caught=NO;
    @try{[NSException raise:NSInvalidArgumentException format:@"capture %@ %d 0x%llx %.2f",@"剪映😀",-37,0x123456789abcdef0ULL,1.25];}
    @catch(NSException *exception){caught=YES;CHECK(exception.class==NSException.class);CHECK([exception.name isEqual:NSInvalidArgumentException]);CHECK([exception.reason isEqual:@"capture 剪映😀 -37 0x123456789abcdef0 1.25"]);CHECK(!exception.userInfo);}
    CHECK(caught);caught=NO;
    @try{listRaise(NSRangeException,@"value %2$@ index %1$ld",(long)-9,@"out of range");}
    @catch(NSException *exception){caught=YES;CHECK([exception.name isEqual:NSRangeException]);CHECK([exception.reason isEqual:@"value out of range index -9"]);}
    CHECK(caught);caught=NO;
    @try{[CustomException raise:@"MineCustomException" format:@"plain 100%%"];}
    @catch(NSException *exception){caught=YES;CHECK(exception.class==CustomException.class);CHECK([exception.name isEqual:@"MineCustomException"]);CHECK([exception.reason isEqual:@"plain 100%"]);}
    CHECK(caught);puts("exception-raise: exact name/reason, varargs/va_list, subclass and Unicode passed");
}return 0;}
