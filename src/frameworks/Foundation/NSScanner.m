/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSScanner.h>
#import <Foundation/NSLocale.h>
#include <limits.h>
#include <locale.h>
#include <pthread.h>
#include <stdlib.h>
static unsigned digit(unichar ch) {
    if(ch>='0' && ch<='9')return ch-'0';
    if(ch>='a' && ch<='f')return ch-'a'+10;
    if(ch>='A' && ch<='F')return ch-'A'+10;
    return 16;
}
static uint32_t scalarAt(NSString *string,NSUInteger at,NSUInteger *length) {
    unichar lead=[string characterAtIndex:at];
    *length=1;
    if (lead>=0xd800 && lead<=0xdbff && at+1<string.length) {
        unichar trail=[string characterAtIndex:at+1];
        if (trail>=0xdc00 && trail<=0xdfff) { *length=2;return 0x10000+((lead-0xd800)<<10)+(trail-0xdc00); }
    }
    return lead;
}
static pthread_once_t floatingLocaleOnce=PTHREAD_ONCE_INIT;
static locale_t floatingLocale;
static void createFloatingLocale(void) { floatingLocale=newlocale(LC_NUMERIC_MASK,"C",NULL); }
@implementation NSScanner {
    NSString *_string;
    NSCharacterSet *_skip;
    NSUInteger _location;
}
+ (instancetype)scannerWithString:(NSString *)string { return [[[self alloc] initWithString:string] autorelease]; }
- (instancetype)initWithString:(NSString *)string {
    if(!string)mineRaise(NSInvalidArgumentException,@"Scanner needs a string");
    if((self=[super init])){_string=[string copy];_skip=[NSCharacterSet.whitespaceAndNewlineCharacterSet copy];}
    return self;
}
- (NSString *)string { return _string; }
- (NSUInteger)scanLocation { return _location; }
- (void)setScanLocation:(NSUInteger)location {
    if(location>_string.length)mineRaise(NSRangeException,@"Scanner location is outside its string");_location=location;
}
- (NSCharacterSet *)charactersToBeSkipped { return _skip; }
- (void)setCharactersToBeSkipped:(NSCharacterSet *)set { NSCharacterSet *old=_skip;_skip=[set copy];[old release]; }
- (NSUInteger)mineStart {
    NSUInteger i=_location;
    while(_skip && i<_string.length) {
        NSUInteger length;
        if (![_skip longCharacterIsMember:scalarAt(_string,i,&length)]) break;
        i+=length;
    }
    return i;
}
- (BOOL)isAtEnd { return [self mineStart]==_string.length; }
- (BOOL)mineHex:(unsigned long long *)value maximum:(unsigned long long)maximum {
    NSUInteger start=[self mineStart],i=start,n=_string.length;
    if(i+2<n && [_string characterAtIndex:i]=='0' &&
        ([_string characterAtIndex:i+1]=='x' || [_string characterAtIndex:i+1]=='X') && digit([_string characterAtIndex:i+2])<16)i+=2;
    NSUInteger digits=i;unsigned long long result=0;BOOL overflow=NO;
    while(i<n){
        unsigned d=digit([_string characterAtIndex:i]);if(d==16)break;
        if(result>(maximum-d)/16)overflow=YES;
        if(!overflow)result=result*16+d;++i;
    }
    if(i==digits)return NO;
    if(value)*value=overflow ? maximum : result;_location=i;return YES;
}
- (BOOL)scanHexInt:(unsigned int *)value {
    unsigned long long result;
    if(![self mineHex:&result maximum:UINT_MAX])return NO;
    if(value)*value=(unsigned int)result;return YES;
}
- (BOOL)scanHexLongLong:(unsigned long long *)value { return [self mineHex:value maximum:ULLONG_MAX]; }
- (BOOL)mineScanFloating:(void *)output hex:(BOOL)hex single:(BOOL)single {
    NSUInteger start=[self mineStart],i=start,end=_string.length;
    if (i>=end) return NO;
    unichar c=[_string characterAtIndex:i];
    if (c=='-' || c=='+') ++i;
    if (hex) {
        if (end-i<2 || [_string characterAtIndex:i]!='0') return NO;
        c=[_string characterAtIndex:i+1];if (c!='x' && c!='X') return NO;
        i+=2;
    }
    unsigned radix=hex ? 16 : 10;
    NSUInteger wholeStart=i;
    while (i<end && digit([_string characterAtIndex:i])<radix) ++i;
    BOOL hasDigits=i>wholeStart;
    NSString *separator=hex ? @"." : [self.locale objectForKey:NSLocaleDecimalSeparator] ?: @".";
    NSUInteger separatorIndex=NSNotFound;
    if (separator.length && separator.length<=end-i &&
        [[_string substringWithRange:NSMakeRange(i,separator.length)] isEqual:separator]) {
        separatorIndex=i;i+=separator.length;
        NSUInteger fractionStart=i;
        while (i<end && digit([_string characterAtIndex:i])<radix) ++i;
        hasDigits|=i>fractionStart;
    }
    if (!hasDigits) return NO;
    if (i<end) {
        c=[_string characterAtIndex:i];
        if ((hex && (c=='p'||c=='P')) || (!hex && (c=='e'||c=='E'))) {
            NSUInteger exponent=i+1;
            if (exponent<end) {
                c=[_string characterAtIndex:exponent];if (c=='-' || c=='+') ++exponent;
            }
            NSUInteger exponentStart=exponent;
            while (exponent<end && digit([_string characterAtIndex:exponent])<10) ++exponent;
            if (exponent>exponentStart) i=exponent;
        }
    }
    if (output) {
        NSString *token=[_string substringWithRange:NSMakeRange(start,i-start)];
        if (separatorIndex!=NSNotFound && ![separator isEqual:@"."])
            token=[token stringByReplacingCharactersInRange:NSMakeRange(separatorIndex-start,separator.length) withString:@"."];
        const char *bytes=token.UTF8String;
        pthread_once(&floatingLocaleOnce,createFloatingLocale);
        locale_t previous=floatingLocale ? uselocale(floatingLocale) : NULL;
        if (single) *(float *)output=strtof(bytes,NULL);
        else *(double *)output=strtod(bytes,NULL);
        if (previous) uselocale(previous);
    }
    _location=i;return YES;
}
- (BOOL)scanDouble:(double *)value { return [self mineScanFloating:value hex:NO single:NO]; }
- (BOOL)scanFloat:(float *)value { return [self mineScanFloating:value hex:NO single:YES]; }
- (BOOL)scanHexDouble:(double *)value { return [self mineScanFloating:value hex:YES single:NO]; }
- (BOOL)scanHexFloat:(float *)value { return [self mineScanFloating:value hex:YES single:YES]; }
- (BOOL)scanCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result {
    NSUInteger start=[self mineStart],i=start;
    while (i<_string.length) {
        NSUInteger length;
        if (![set longCharacterIsMember:scalarAt(_string,i,&length)]) break;
        i+=length;
    }
    if (i==start) return NO;
    if (result) *result=[_string substringWithRange:NSMakeRange(start,i-start)];
    _location=i;return YES;
}
- (BOOL)scanString:(NSString *)string intoString:(NSString **)result {
    NSUInteger start=[self mineStart];
    if(!string.length)return NO;
    NSRange found=[_string rangeOfString:string options:NSAnchoredSearch|(self.caseSensitive ? 0 : NSCaseInsensitiveSearch)
        range:NSMakeRange(start,_string.length-start)];
    if(found.location==NSNotFound)return NO;
    if(result)*result=[_string substringWithRange:found];_location=NSMaxRange(found);return YES;
}
- (BOOL)scanUpToString:(NSString *)string intoString:(NSString **)result {
    NSUInteger start=[self mineStart],end=_string.length;
    NSRange found=[_string rangeOfString:string options:self.caseSensitive ? 0 : NSCaseInsensitiveSearch
        range:NSMakeRange(start,end-start)];
    // An empty search string, like an absent delimiter, scans the remainder.
    NSUInteger stop=found.length ? found.location : end;
    if(stop==start)return NO;
    if(result)*result=[_string substringWithRange:NSMakeRange(start,stop-start)];
    _location=stop;return YES;
}
- (BOOL)scanUpToCharactersFromSet:(NSCharacterSet *)set intoString:(NSString **)result {
    NSUInteger start=[self mineStart],stop=start;
    while(stop<_string.length) {
        NSUInteger length;
        if([set longCharacterIsMember:scalarAt(_string,stop,&length)])break;
        stop+=length;
    }
    if(stop==start)return NO;
    if(result)*result=[_string substringWithRange:NSMakeRange(start,stop-start)];
    _location=stop;return YES;
}
- (id)copyWithZone:(NSZone *)zone {
    NSScanner *copy=[[[self class] alloc] initWithString:_string];copy.scanLocation=_location;
    copy.charactersToBeSkipped=_skip;copy.caseSensitive=self.caseSensitive;copy.locale=self.locale;return copy;
}
- (void)dealloc { [_string release];[_skip release];[_locale release];[super dealloc]; }
@end
