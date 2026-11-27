/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <limits.h>
@interface LiteralCommand : NSScriptCommand
@end
@implementation LiteralCommand
- (id)performDefaultImplementation {
    CHECK(NSScriptCommand.currentCommand==self);
    if([self.arguments[@"raise"] boolValue])
        @throw [NSException exceptionWithName:@"CommandTest" reason:@"restore stack" userInfo:nil];
    NSScriptCommand *child=self.arguments[@"child"];
    if(child){id result=[child executeCommand];CHECK(NSScriptCommand.currentCommand==self);return result;}
    return self.directParameter;
}
@end
int main(void) {
    @autoreleasepool {
        CHECK([NSLocale characterDirectionForLanguage:@"en"]==NSLocaleLanguageDirectionLeftToRight);
        CHECK([NSLocale characterDirectionForLanguage:@"ar"]==NSLocaleLanguageDirectionRightToLeft);
        CHECK([NSLocale characterDirectionForLanguage:@"he"]==NSLocaleLanguageDirectionRightToLeft);
        CHECK([NSLocale characterDirectionForLanguage:@"zh"]==NSLocaleLanguageDirectionLeftToRight);
        CHECK([NSLocale characterDirectionForLanguage:nil]==NSLocaleLanguageDirectionUnknown);
        CHECK([NSLocale characterDirectionForLanguage:@"zz"]==NSLocaleLanguageDirectionUnknown);
        NSMutableString *input=[NSMutableString stringWithString:@" \u3000 0xFFFFFFFFf!tail"];
        NSScanner *scanner=[NSScanner scannerWithString:input];[input appendString:@"changed"];
        unsigned value=0;CHECK([scanner scanHexInt:&value] && value==UINT_MAX);
        CHECK([[scanner.string substringFromIndex:scanner.scanLocation] isEqual:@"!tail"]);
        NSUInteger saved=scanner.scanLocation;value=19;
        CHECK(![scanner scanHexInt:&value] && value==19 && scanner.scanLocation==saved);
        NSString *actual=nil;CHECK([scanner scanString:@"!TAIL" intoString:&actual] && [actual isEqual:@"!tail"] && scanner.atEnd);
        NSScanner *hex=[NSScanner scannerWithString:@"0x123456789abcdef0 rest"];
        unsigned long long wide=0;CHECK([hex scanHexLongLong:&wide] && wide==0x123456789abcdef0ULL);
        NSScanner *copy=[hex copy];copy.charactersToBeSkipped=nil;
        CHECK(![copy scanString:@"rest" intoString:NULL]);
        CHECK([hex scanString:@"rest" intoString:NULL]);[copy release];
        hex=[NSScanner scannerWithString:@"FFFFFFFFFFFFFFFFFFFF "];
        CHECK([hex scanHexLongLong:&wide] && wide==ULLONG_MAX && hex.atEnd);

        NSScanner *fields=[NSScanner scannerWithString:@" \n\u3000small cases of bananas"];
        CHECK([fields scanUpToString:@" OF" intoString:&actual] && [actual isEqual:@"small cases"]);
        CHECK([[fields.string substringFromIndex:fields.scanLocation] isEqual:@" of bananas"]);
        CHECK([fields scanString:@"of" intoString:NULL]);
        CHECK([fields scanUpToString:@"missing" intoString:&actual] && [actual isEqual:@"bananas"] && fields.atEnd);
        actual=@"unchanged";saved=fields.scanLocation;
        CHECK(![fields scanUpToString:@"x" intoString:&actual] && [actual isEqual:@"unchanged"] && fields.scanLocation==saved);
        fields=[NSScanner scannerWithString:@"  END trailing"];
        CHECK(![fields scanUpToString:@"end" intoString:&actual] && fields.scanLocation==0 && [actual isEqual:@"unchanged"]);
        fields.caseSensitive=YES;
        CHECK([fields scanUpToString:@"end" intoString:&actual] && [actual isEqual:@"END trailing"] && fields.atEnd);
        fields=[NSScanner scannerWithString:@" \n\t"];
        CHECK(![fields scanUpToString:@"end" intoString:&actual] && fields.scanLocation==0 && fields.atEnd);
        fields=[NSScanner scannerWithString:@"  tail"];
        CHECK([fields scanUpToString:@"" intoString:NULL] && fields.scanLocation==fields.string.length);
        fields=[NSScanner scannerWithString:@"  ab\U0001F6D1cd"];
        CHECK([fields scanUpToString:@"\U0001F6D1" intoString:&actual] && [actual isEqual:@"ab"] && fields.scanLocation==4);
        CHECK([fields scanString:@"\U0001F6D1" intoString:NULL] && fields.scanLocation==6);

        NSCharacterSet *delimiters=[NSCharacterSet characterSetWithCharactersInString:@",;\U0001F6D1"];
        fields=[NSScanner scannerWithString:@" \n\u3000alpha beta ,;\U0001F6D1tail"];
        CHECK([fields scanUpToCharactersFromSet:delimiters intoString:&actual] && [actual isEqual:@"alpha beta "]);
        saved=fields.scanLocation;actual=@"unchanged";
        CHECK(![fields scanUpToCharactersFromSet:delimiters intoString:&actual] && fields.scanLocation==saved && [actual isEqual:@"unchanged"]);
        CHECK([fields scanCharactersFromSet:delimiters intoString:&actual] && [actual isEqual:@",;\U0001F6D1"] && fields.scanLocation==saved+4);
        CHECK([fields scanUpToCharactersFromSet:delimiters intoString:&actual] && [actual isEqual:@"tail"] && fields.atEnd);
        CHECK(![fields scanUpToCharactersFromSet:delimiters intoString:NULL]);
        fields=[NSScanner scannerWithString:@"  ;tail"];
        saved=fields.scanLocation;actual=@"unchanged";
        CHECK(![fields scanUpToCharactersFromSet:delimiters intoString:&actual] && fields.scanLocation==saved && [actual isEqual:@"unchanged"]);
        fields.charactersToBeSkipped=nil;
        CHECK([fields scanUpToCharactersFromSet:delimiters intoString:&actual] && [actual isEqual:@"  "] && fields.scanLocation==2);
        fields=[NSScanner scannerWithString:@" \n\t"];
        CHECK(![fields scanUpToCharactersFromSet:delimiters intoString:NULL] && fields.scanLocation==0);
        fields=[NSScanner scannerWithString:@"  abc"];
        CHECK([fields scanUpToCharactersFromSet:[NSCharacterSet characterSetWithCharactersInString:@""] intoString:&actual] && [actual isEqual:@"abc"] && fields.atEnd);
        fields=[NSScanner scannerWithString:@"a stop"];
        fields.charactersToBeSkipped=[NSCharacterSet characterSetWithCharactersInString:@"A"];
        CHECK([fields scanUpToString:@" STOP" intoString:&actual] && [actual isEqual:@"a"] && fields.scanLocation==1);

        NSAssertionHandler *handler=NSAssertionHandler.currentHandler;
        CHECK(handler==NSAssertionHandler.currentHandler && NSThread.currentThread.threadDictionary[NSAssertionHandlerKey]==handler);
        BOOL raised=NO;
        @try {
            [handler handleFailureInMethod:@selector(description) object:scanner file:@"probe.m" lineNumber:42
                description:@"width %d %@",17,@"文本"];
        } @catch(NSException *error) {
            raised=[error.name isEqual:NSInternalInconsistencyException] &&
                [error.reason rangeOfString:@"width 17 文本"].location!=NSNotFound &&
                [error.reason rangeOfString:@"probe.m:42"].location!=NSNotFound;
        }
        CHECK(raised);

        NSAppleScript *script=[[[NSAppleScript alloc] initWithSource:@"tell application \"System Events\" to sleep"] autorelease];
        NSDictionary *error=nil;
        CHECK(script.source.length && !script.compiled && ![script compileAndReturnError:&error]);
        CHECK([error[NSAppleScriptErrorNumber] integerValue]==-4 && [error[NSAppleScriptErrorMessage] length]);
        error=nil;CHECK(![script executeAndReturnError:&error] && [error[NSAppleScriptErrorNumber] integerValue]==-4);

        LiteralCommand *parent=[LiteralCommand new],*child=[LiteralCommand new];
        child.directParameter=@"media";parent.arguments=@{@"child":child};
        CHECK(!NSScriptCommand.currentCommand && [[parent executeCommand] isEqual:@"media"] && !NSScriptCommand.currentCommand);
        child.arguments=@{@"raise":@YES};raised=NO;
        @try { [parent executeCommand]; } @catch(NSException *error) { raised=[error.name isEqual:@"CommandTest"]; }
        CHECK(raised && !NSScriptCommand.currentCommand);
        NSScriptCommand *base=[NSScriptCommand new];CHECK(![base executeCommand] && base.scriptErrorNumber==-1708);
        [base release];[parent release];[child release];
    }
    puts("foundation-services:hex scanning assertion failure literal commands and explicit OSA unavailability");return 0;
}
