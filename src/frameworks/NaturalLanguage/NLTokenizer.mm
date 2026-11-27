/* SPDX-License-Identifier: MIT -- real cached ICU tokenization and shared Mine Unicode grapheme data.
 * Public use is serialized by the caller, as documented by Apple. No ML language model is claimed.
 */
#import <NaturalLanguage/NaturalLanguage.h>
#include <unicode/ubrk.h>
#include <unicode/uchar.h>
#include <unicode/utf16.h>
#include "GraphemeState.hpp"
#include <limits.h>
#include <stdlib.h>
struct Token {NSRange range;NLTokenizerAttributes attributes;};
static void invalid(NSString *reason){[[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil]raise];}
static BOOL nonspace(const UChar *text,int32_t start,int32_t end){
 while(start<end){UChar32 cp;U16_NEXT(text,start,end,cp);if(!u_isUWhiteSpace(cp))return YES;}return NO;
}
static BOOL emoji(const UChar *text,int32_t start,int32_t end){
 while(start<end){UChar32 cp;U16_NEXT(text,start,end,cp);uint8_t p=mine::text::property((uint32_t)cp);
  if((p&16)||(p&15)==mine::text::Regional_Indicator||cp==0x20e3)return YES;
 }return NO;
}
static BOOL symbolic(const UChar *text,int32_t start,int32_t end){
 while(start<end){UChar32 cp;U16_NEXT(text,start,end,cp);int8_t t=u_charType(cp);
  if(t==U_MATH_SYMBOL||t==U_CURRENCY_SYMBOL||t==U_MODIFIER_SYMBOL||t==U_OTHER_SYMBOL)return YES;
 }return NO;
}
static void append(NSMutableData *data,int32_t start,int32_t end,NLTokenizerAttributes attributes){
 if(end>start){Token token={NSMakeRange((NSUInteger)start,(NSUInteger)(end-start)),attributes};[data appendBytes:&token length:sizeof(token)];}
}
@interface NLTokenizer (MinePrivate)
- (NSData *)mineTokens;
- (void)mineCheckRange:(NSRange)range;
@end
@implementation NLTokenizer
@synthesize unit=_unit;
- (instancetype)init {[self release];return nil;}
- (instancetype)initWithUnit:(NLTokenUnit)unit {
 if(unit<NLTokenUnitWord||unit>NLTokenUnitDocument){[self release];return nil;}
 if((self=[super init]))_unit=unit;return self;
}
- (NSString *)string{return _string;}
- (void)setString:(NSString *)value {
 if(value&&![value isKindOfClass:NSString.class])invalid(@"NLTokenizer string requires NSString");
 [value retain];[_string release];_string=value;[_cache release];_cache=nil;[_cacheString release];_cacheString=nil;
}
- (void)setLanguage:(NLLanguage)value {
 if(value&&![value isKindOfClass:NSString.class])invalid(@"NLTokenizer language requires a language tag");
 NSString *copy=[value copy];[_language release];_language=copy;[_cache release];_cache=nil;
}
- (void)mineCheckRange:(NSRange)range {
 NSUInteger length=_string.length;
 if(range.location>length||range.length>length-range.location)
  [[NSException exceptionWithName:NSRangeException reason:@"NLTokenizer range exceeds the assigned UTF16 string" userInfo:nil]raise];
}
- (NSData *)mineTokens {
 BOOL mutableString=[_string isKindOfClass:NSMutableString.class];
 if(_cache&&(!mutableString||[_string isEqualToString:_cacheString]))return _cache;
 NSString *snapshot=[_string copy];NSUInteger length=snapshot.length;
 if(length>INT32_MAX){[snapshot release];invalid(@"NLTokenizer currently supports ICU's signed32 UTF16 length");return nil;}
 NSMutableData *result=[NSMutableData data];
 if(length){
  UChar *text=(UChar *)malloc(length*sizeof(UChar));if(!text){[snapshot release];invalid(@"NLTokenizer UTF16 allocation failed");return nil;}
  [snapshot getCharacters:(unichar *)text range:NSMakeRange(0,length)];
  @try {
   if(_unit==NLTokenUnitDocument)append(result,0,(int32_t)length,(NLTokenizerAttributes)0);
   else if(_unit==NLTokenUnitParagraph){
    int32_t begin=0;
    for(int32_t i=0;i<(int32_t)length;i++)if(text[i]=='\r'||text[i]=='\n'||text[i]==0x2029){
     int32_t end=i+1;if(text[i]=='\r'&&end<(int32_t)length&&text[end]=='\n'){end++;i++;}
     if(nonspace(text,begin,end))append(result,begin,end,(NLTokenizerAttributes)0);begin=end;
    }
    if(nonspace(text,begin,(int32_t)length))append(result,begin,(int32_t)length,(NLTokenizerAttributes)0);
   }else{
    UErrorCode error=U_ZERO_ERROR;
    UBreakIterator *iterator=ubrk_open(_unit==NLTokenUnitWord?UBRK_WORD:UBRK_SENTENCE,_language?_language.UTF8String:NULL,text,(int32_t)length,&error);
    if(U_FAILURE(error)||!iterator){if(iterator)ubrk_close(iterator);invalid(@"ICU could not create a tokenizer for the supplied language");}
    @try {
     int32_t covered=0,begin=ubrk_first(iterator),end;
     while((end=ubrk_next(iterator))!=UBRK_DONE){
      if(begin<covered){begin=end;continue;}
      int32_t status=ubrk_getRuleStatus(iterator);
      if(_unit==NLTokenUnitSentence){if(nonspace(text,begin,end))append(result,begin,end,(NLTokenizerAttributes)0);}
      else{
       NSRange cluster=[snapshot rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)begin];
       int32_t clusterEnd=(int32_t)NSMaxRange(cluster);
       if(emoji(text,begin,clusterEnd)){append(result,begin,clusterEnd,NLTokenizerAttributeEmoji);covered=clusterEnd;}
       else if(status>=UBRK_WORD_NUMBER){append(result,begin,end,status<UBRK_WORD_NUMBER_LIMIT?NLTokenizerAttributeNumeric:(NLTokenizerAttributes)0);covered=end;}
       else if(symbolic(text,begin,end)){append(result,begin,end,NLTokenizerAttributeSymbolic);covered=end;}
      }
      begin=end;
     }
    }@finally{ubrk_close(iterator);}
   }
  }@finally{free(text);}
 }
 [_cache release];_cache=[result copy];[_cacheString release];_cacheString=snapshot;return _cache;
}
- (NSRange)tokenRangeAtIndex:(NSUInteger)index {
 NSData *data=[self mineTokens];const Token *tokens=(const Token *)data.bytes;NSUInteger count=data.length/sizeof(Token),lo=0,hi=count;
 while(lo<hi){NSUInteger mid=lo+(hi-lo)/2;if(NSMaxRange(tokens[mid].range)<=index)lo=mid+1;else hi=mid;}
 return lo<count&&index>=tokens[lo].range.location?tokens[lo].range:NSMakeRange(NSNotFound,0);
}
- (NSRange)tokenRangeForRange:(NSRange)range {
 [self mineCheckRange:range];if(!range.length)return [self tokenRangeAtIndex:range.location];
 NSData *data=[self mineTokens];const Token *tokens=(const Token *)data.bytes;NSUInteger count=data.length/sizeof(Token),first=NSNotFound,last=0;
 for(NSUInteger i=0;i<count;i++)if(tokens[i].range.location<NSMaxRange(range)&&NSMaxRange(tokens[i].range)>range.location){if(first==NSNotFound)first=tokens[i].range.location;last=NSMaxRange(tokens[i].range);}
 return first==NSNotFound?NSMakeRange(NSNotFound,0):NSMakeRange(first,last-first);
}
- (void)enumerateTokensInRange:(NSRange)range usingBlock:(void(__attribute__((noescape)) ^)(NSRange,NLTokenizerAttributes,BOOL *))block {
 [self mineCheckRange:range];if(!block||!range.length)return;
 NSData *data=[[self mineTokens]retain];const Token *tokens=(const Token *)data.bytes;NSUInteger count=data.length/sizeof(Token);BOOL stop=NO;
 @try {for(NSUInteger i=0;i<count&&!stop;i++)if(tokens[i].range.location<NSMaxRange(range)&&NSMaxRange(tokens[i].range)>range.location)block(tokens[i].range,tokens[i].attributes,&stop);}
 @finally{[data release];}
}
- (NSArray *)tokensForRange:(NSRange)range {
 NSMutableArray *result=[NSMutableArray array];[self enumerateTokensInRange:range usingBlock:^(NSRange token,NLTokenizerAttributes attributes,BOOL *stop){[result addObject:[NSValue valueWithRange:token]];}];return [[result copy]autorelease];
}
- (void)dealloc {[_string release];[_language release];[_cacheString release];[_cache release];[super dealloc];}
@end
