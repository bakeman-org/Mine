/* SPDX-License-Identifier: MIT -- independent UTF16 token/range/ownership oracles, no ML model claim. */
#import <NaturalLanguage/NaturalLanguage.h>
#include <mach/mach_time.h>
#include <stdio.h>
static unsigned checks,failed;
#define CHECK(...) do{checks++;if(!(__VA_ARGS__)){failed++;fprintf(stderr,"NL:%d:%s\n",__LINE__,#__VA_ARGS__);}}while(0)
static NSRange token(NSArray *array,NSUInteger index){return [[array objectAtIndex:index]rangeValue];}
int main(){@autoreleasepool{
 NLTokenizer *t=[[[NLTokenizer alloc]initWithUnit:NLTokenUnitWord]autorelease];CHECK(t.unit==NLTokenUnitWord&&t.string==nil);
 t.string=@"Hello, world! 123 👩‍👩‍👧‍👦";[t setLanguage:@"en"];
 NSArray *tokens=[t tokensForRange:NSMakeRange(0,t.string.length)];CHECK(tokens.count==4);
 if(tokens.count==4){CHECK(NSEqualRanges(token(tokens,0),NSMakeRange(0,5)));CHECK(NSEqualRanges(token(tokens,1),NSMakeRange(7,5)));CHECK(NSEqualRanges(token(tokens,2),NSMakeRange(14,3)));CHECK(NSEqualRanges(token(tokens,3),NSMakeRange(18,11)));}
 CHECK(NSEqualRanges([t tokenRangeAtIndex:19],NSMakeRange(18,11)));CHECK([t tokenRangeAtIndex:5].location==NSNotFound);
 CHECK(NSEqualRanges([t tokenRangeForRange:NSMakeRange(2,8)],NSMakeRange(0,12)));
 CHECK(NSEqualRanges([t tokenRangeForRange:NSMakeRange(2,0)],NSMakeRange(0,5)));
 CHECK([t tokensForRange:NSMakeRange(2,0)].count==0);
 CHECK([t tokensForRange:NSMakeRange(3,5)].count==2);
 __block unsigned visited=0;[t enumerateTokensInRange:NSMakeRange(0,t.string.length)usingBlock:^(NSRange r,NLTokenizerAttributes a,BOOL *stop){visited++;if(r.location==14)CHECK(a&NLTokenizerAttributeNumeric);if(r.location==18)CHECK(a&NLTokenizerAttributeEmoji);}];CHECK(visited==4);
 visited=0;[t enumerateTokensInRange:NSMakeRange(0,t.string.length)usingBlock:^(NSRange r,NLTokenizerAttributes a,BOOL *stop){visited++;*stop=YES;}];CHECK(visited==1);
 uint64_t start=mach_absolute_time();NSUInteger sum=0;for(unsigned i=0;i<10000;i++)sum+=[t tokenRangeAtIndex:i%5].length;uint64_t elapsed=mach_absolute_time()-start;CHECK(sum==50000);
 NSMutableString *mutable=[NSMutableString stringWithString:@"one"];t.string=mutable;CHECK(t.string==mutable);CHECK([t tokensForRange:NSMakeRange(0,mutable.length)].count==1);[mutable appendString:@" two"];CHECK([t tokensForRange:NSMakeRange(0,mutable.length)].count==2);CHECK(NSEqualRanges([t tokenRangeAtIndex:5],NSMakeRange(4,3)));
 t.string=@"naïve café Русский 中文";tokens=[t tokensForRange:NSMakeRange(0,t.string.length)];CHECK(tokens.count>=4);CHECK(NSEqualRanges(token(tokens,0),NSMakeRange(0,5)));CHECK(NSEqualRanges(token(tokens,1),NSMakeRange(6,4)));
 t.string=nil;CHECK([t tokensForRange:NSMakeRange(0,0)].count==0);CHECK([t tokenRangeAtIndex:0].location==NSNotFound);
 NLTokenizer *sentence=[[[NLTokenizer alloc]initWithUnit:NLTokenUnitSentence]autorelease];sentence.string=@"One. Two!";tokens=[sentence tokensForRange:NSMakeRange(0,sentence.string.length)];CHECK(tokens.count==2);if(tokens.count==2){CHECK(NSEqualRanges(token(tokens,0),NSMakeRange(0,5)));CHECK(NSEqualRanges(token(tokens,1),NSMakeRange(5,4)));}
 NLTokenizer *paragraph=[[[NLTokenizer alloc]initWithUnit:NLTokenUnitParagraph]autorelease];paragraph.string=@"A\r\nB\n\nC\u2029D";tokens=[paragraph tokensForRange:NSMakeRange(0,paragraph.string.length)];CHECK(tokens.count==4);if(tokens.count==4){CHECK(NSEqualRanges(token(tokens,0),NSMakeRange(0,3)));CHECK(NSEqualRanges(token(tokens,2),NSMakeRange(6,2)));}
 NLTokenizer *document=[[[NLTokenizer alloc]initWithUnit:NLTokenUnitDocument]autorelease];document.string=@"😀abc";CHECK(NSEqualRanges([document tokenRangeAtIndex:1],NSMakeRange(0,5)));
 BOOL exception=NO;@try{[document tokensForRange:NSMakeRange(4,2)];}@catch(NSException *e){exception=[e.name isEqual:NSRangeException];}CHECK(exception);
 CHECK([[[NLTokenizer alloc]initWithUnit:999]autorelease]==nil);
 printf("NLTokenizer checks=%u failed=%u real ICU Unicode/UTF16/emoji/cache/stop; cached10000 ticks=%llu\n",checks,failed,(unsigned long long)elapsed);return failed?1:0;
}}
