/* SPDX-License-Identifier: MIT -- authored HTML text import contracts, no external resources. */
#import <AppKit/AppKit.h>
#import <AppKit/NSAttributedString.h>
#include <stdio.h>
#include <stdlib.h>
#include <math.h>
static unsigned checks;
#define CHECK(x) do{checks++;if(!(x)){fprintf(stderr,"html:%d %s\n",__LINE__,#x);abort();}}while(0)
static NSAttributedString *import(NSString *html){return [[[NSAttributedString alloc]initWithHTML:[html dataUsingEncoding:NSUTF8StringEncoding] options:@{NSCharacterEncodingDocumentOption:@(NSUTF8StringEncoding)} documentAttributes:NULL]autorelease];}
static NSDictionary *at(NSAttributedString *s,NSString *needle){NSRange range=[s.string rangeOfString:needle];CHECK(range.location!=NSNotFound);return [s attributesAtIndex:range.location effectiveRange:NULL];}
static BOOL near(CGFloat a,CGFloat b){return fabs(a-b)<.00001;}
static void paragraphs(void){
 NSDictionary *metadata=nil;NSString *html=@"<div style='font-family:-apple-system;text-align:left'><p>Alpha 中文 <a href='https://example.test/x'><span style='text-decoration:underline;color:#0057ae'>Link</span></a> tail.</p><p>Second<br>line &amp; &#x1f600;.</p></div>";
 NSAttributedString *s=[[[NSAttributedString alloc]initWithHTML:[html dataUsingEncoding:NSUTF8StringEncoding] options:@{NSCharacterEncodingDocumentOption:@(NSUTF8StringEncoding)} documentAttributes:&metadata]autorelease];CHECK(s);CHECK([s.string isEqual:@"Alpha 中文 Link tail.\nSecond\u2028line & 😀.\n"]);CHECK([metadata[NSDocumentTypeDocumentAttribute]isEqual:NSHTMLTextDocumentType]);CHECK(!metadata[NSCharacterEncodingDocumentOption]);
 NSRange linkRange=NSMakeRange(0,0);[s attribute:NSLinkAttributeName atIndex:9 effectiveRange:&linkRange];CHECK(NSEqualRanges(linkRange,NSMakeRange(9,4)));CHECK(![s attribute:NSLinkAttributeName atIndex:8 effectiveRange:NULL]);
 NSDictionary *link=at(s,@"Link");CHECK([link[NSLinkAttributeName]isKindOfClass:NSURL.class]);CHECK([[link[NSLinkAttributeName]absoluteString]isEqual:@"https://example.test/x"]);CHECK([link[NSUnderlineStyleAttributeName]integerValue]==1);CHECK([link[NSForegroundColorAttributeName]isEqual:[NSColor colorWithSRGBRed:0 green:87./255 blue:174./255 alpha:1]]);CHECK([link[NSFontAttributeName]isKindOfClass:NSFont.class]);CHECK(!at(s,@"tail")[NSLinkAttributeName]);
 NSAttributedString *spaces=import(@" \t<p>  A \n B <span>C</span>\t <b>D</b> E &nbsp; F </p> \n<p>G</p>");CHECK([spaces.string isEqual:@"A B C D E \u00a0 F\nG\n"]);
 NSAttributedString *inlineLink=import(@"A <a href='https://example.test'>B</a>");CHECK(![inlineLink attribute:NSLinkAttributeName atIndex:1 effectiveRange:NULL]);CHECK([[[inlineLink attribute:NSLinkAttributeName atIndex:2 effectiveRange:&linkRange] absoluteString]isEqual:@"https://example.test/"]);CHECK(NSEqualRanges(linkRange,NSMakeRange(2,1)));
 NSAttributedString *mono=import(@"<span style='font-family:monospace'>Mono</span>");CHECK([at(mono,@"Mono")[NSFontAttributeName]pointSize]==13);
 NSAttributedString *br=import(@"A<br><br>B");CHECK([br.string isEqual:@"A\n\nB"]);
 NSAttributedString *recover=import(@"<p>First<p>Second &amp; 中文");CHECK([recover.string isEqual:@"First\nSecond & 中文\n"]);
 NSAttributedString *hidden=import(@"<html><head><title>Ignored</title><script>secret</script><style>p{color:red}</style></head><body><p>Visible<span style='display:none'>Hidden</span><script>nottext</script></p></body></html>");CHECK([hidden.string isEqual:@"Visible\n"]);
 NSAttributedString *pre=import(@"<pre>A\t B\n  C</pre><p>D</p>");CHECK([pre.string isEqual:@"A\t B\n  C\nD\n"]);
}
static void runs(void){
 NSAttributedString *s=import(@"<div style='font-family:-apple-system;font-size:16pt;color:#123456'>Plain <strong>Bold <em>Both</em></strong> <i>Italic</i> <span style='font-size:200%;color:blue;text-decoration:underline'>Big</span> <span style='font-size:20px;color:red'>Pixel</span> <a href='https://example.test/path?q=a&amp;b=c' style='color:#f00;text-decoration:none'>URL</a></div>");CHECK(s);
 NSFontManager *fm=NSFontManager.sharedFontManager;NSDictionary *plain=at(s,@"Plain"),*bold=at(s,@"Bold"),*both=at(s,@"Both"),*italic=at(s,@"Italic"),*big=at(s,@"Big"),*pixel=at(s,@"Pixel"),*url=at(s,@"URL");
 NSAttributedString *inherit=import(@"<b><i><span style='font-family:sans-serif;font-size:20pt'>Inherited</span></i></b>");
 CHECK(([fm traitsOfFont:at(inherit,@"Inherited")[NSFontAttributeName]]&(NSBoldFontMask|NSItalicFontMask))==(NSBoldFontMask|NSItalicFontMask));
 CHECK(near([plain[NSFontAttributeName]pointSize],16*4./3.));CHECK([plain[NSForegroundColorAttributeName]isEqual:[NSColor colorWithSRGBRed:18./255 green:52./255 blue:86./255 alpha:1]]);CHECK(([fm traitsOfFont:bold[NSFontAttributeName]]&NSBoldFontMask)!=0);CHECK(([fm traitsOfFont:both[NSFontAttributeName]]&(NSBoldFontMask|NSItalicFontMask))==(NSBoldFontMask|NSItalicFontMask));CHECK(([fm traitsOfFont:italic[NSFontAttributeName]]&NSItalicFontMask)!=0);CHECK(near([big[NSFontAttributeName]pointSize],16*8./3.));CHECK([big[NSForegroundColorAttributeName]isEqual:NSColor.blueColor]);CHECK([big[NSUnderlineStyleAttributeName]integerValue]==1);CHECK(near([pixel[NSFontAttributeName]pointSize],20));CHECK([pixel[NSForegroundColorAttributeName]isEqual:NSColor.redColor]);CHECK([url[NSLinkAttributeName]isKindOfClass:NSURL.class]);CHECK([[url[NSLinkAttributeName]absoluteString]isEqual:@"https://example.test/path?q=a&b=c"]);CHECK(!url[NSUnderlineStyleAttributeName]);CHECK([url[NSForegroundColorAttributeName]isEqual:NSColor.redColor]);CHECK(s.size.width>100&&s.size.height>=32);
}
static void encoding(void){
 const unsigned char latin[]={'<','p','>',0xE9,'<','/','p','>'};NSData *data=[NSData dataWithBytes:latin length:sizeof(latin)];NSDictionary *metadata=nil;NSAttributedString *s=[[[NSAttributedString alloc]initWithHTML:data options:@{NSCharacterEncodingDocumentOption:@(NSISOLatin1StringEncoding)} documentAttributes:&metadata]autorelease];CHECK(s&&[s.string isEqual:@"é\n"]);CHECK(!metadata[NSCharacterEncodingDocumentOption]);
 const unsigned char invalid[]={0xc0,0xff,0xc1};metadata=(id)@"not a result";NSAttributedString *bad=[[[NSAttributedString alloc]initWithHTML:[NSData dataWithBytes:invalid length:sizeof(invalid)] options:@{NSCharacterEncodingDocumentOption:@(NSUTF8StringEncoding)} documentAttributes:&metadata]autorelease];CHECK(!bad&&!metadata);
 NSString *unicode=@"<p>中文 😀 &amp; Ω</p>";s=[[[NSAttributedString alloc]initWithHTML:[unicode dataUsingEncoding:NSUnicodeStringEncoding] options:@{NSCharacterEncodingDocumentOption:@(NSUnicodeStringEncoding)} documentAttributes:&metadata]autorelease];CHECK(s&&[s.string isEqual:@"中文 😀 & Ω\n"]);CHECK(!metadata[NSCharacterEncodingDocumentOption]);
}
static void mutableAndLifetime(void){
 NSAttributedString *saved=nil;NSDictionary *metadata=nil;@autoreleasepool{
  saved=[[NSAttributedString alloc]initWithHTML:[@"<p><b>Saved</b> <a href='https://example.test'>Link</a></p>"dataUsingEncoding:NSUTF8StringEncoding] options:nil documentAttributes:&metadata];[metadata retain];CHECK(saved&&saved.length);
 }CHECK([saved.string isEqual:@"Saved Link\n"]);CHECK([at(saved,@"Link")[NSLinkAttributeName]isKindOfClass:NSURL.class]);CHECK([metadata[NSDocumentTypeDocumentAttribute]isEqual:NSHTMLTextDocumentType]);[metadata release];
 NSMutableAttributedString *mutable=[[NSMutableAttributedString alloc]initWithHTML:[@"<p>One <b>Two</b></p>"dataUsingEncoding:NSUTF8StringEncoding] documentAttributes:NULL];CHECK([mutable isKindOfClass:NSMutableAttributedString.class]);CHECK([mutable.string isEqual:@"One Two\n"]);NSAttributedString *copy=[[mutable copy]autorelease];[mutable replaceCharactersInRange:NSMakeRange(0,3)withString:@"Three"];CHECK([mutable.string isEqual:@"Three Two\n"]);CHECK([copy.string isEqual:@"One Two\n"]);[mutable setAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:12],NSForegroundColorAttributeName:NSColor.grayColor}range:NSMakeRange(0,mutable.length)];CHECK([mutable.string isEqual:@"Three Two\n"]);for(NSUInteger n=0;n<mutable.length;n++){NSDictionary *a=[mutable attributesAtIndex:n effectiveRange:NULL];CHECK([a[NSFontAttributeName]pointSize]==12);CHECK(!a[NSLinkAttributeName]);}CHECK([at(copy,@"Two")[NSFontAttributeName]isKindOfClass:NSFont.class]);[mutable release];[saved release];
}
int main(void){@try{@autoreleasepool{paragraphs();runs();encoding();mutableAndLifetime();printf("html-import:paragraphs unicode whitespace styled runs fonts colors links underline mutable encoding metadata lifetime\n");}}@catch(NSException *e){fprintf(stderr,"%s: %s\n",e.name.UTF8String,e.reason.UTF8String);return 1;}return 0;}
