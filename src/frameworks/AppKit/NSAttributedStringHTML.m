/* SPDX-License-Identifier: MIT -- HTML text and run attributes using Mine's DOM. */
#import <AppKit/AppKit.h>
#import <AppKit/NSAttributedString.h>
#import <Foundation/NSXMLDocument.h>
#import <Foundation/NSXMLElement.h>
#include <math.h>
#include <stdio.h>

NSString *const NSLinkAttributeName=@"NSLink";
NSString *const NSDocumentTypeDocumentAttribute=@"DocumentType";
NSString *const NSHTMLTextDocumentType=@"NSHTML";

static NSString *trim(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
static BOOL htmlBreak(unichar c) { return c=='\n'||c==0x2028||c==0x2029; }
static BOOL htmlSpace(unichar c) { return c==' '||c=='\t'||c=='\n'||c=='\r'||c=='\f'; }
static NSString *attribute(NSXMLNode *node,NSString *name) {
    return [node isKindOfClass:NSXMLElement.class] ? [[(NSXMLElement *)node attributeForName:name] stringValue] : nil;
}
static NSColor *htmlColor(NSString *value) {
    NSString *s=trim(value).lowercaseString;
    if([s hasPrefix:@"#"]) {
        const char *p=[s substringFromIndex:1].UTF8String;unsigned v=0;char tail=0;
        if(sscanf(p,"%x%c",&v,&tail)!=1)return nil;
        if(s.length==4)return [NSColor colorWithSRGBRed:((v>>8)&15)/15. green:((v>>4)&15)/15. blue:(v&15)/15. alpha:1];
        if(s.length==7)return [NSColor colorWithSRGBRed:((v>>16)&255)/255. green:((v>>8)&255)/255. blue:(v&255)/255. alpha:1];
        return nil;
    }
    if([s isEqual:@"black"])return NSColor.blackColor;
    if([s isEqual:@"white"])return NSColor.whiteColor;
    if([s isEqual:@"red"])return NSColor.redColor;
    if([s isEqual:@"blue"])return NSColor.blueColor;
    if([s isEqual:@"green"])return [NSColor colorWithSRGBRed:0 green:.5 blue:0 alpha:1];
    if([s isEqual:@"gray"]||[s isEqual:@"grey"])return NSColor.grayColor;
    if([s isEqual:@"transparent"])return NSColor.clearColor;
    return nil;
}
static NSFont *htmlFont(NSString *families,CGFloat size,NSFont *fallback,BOOL explicitSize) {
    for(NSString *part in [families componentsSeparatedByString:@","]) {
        NSString *name=[trim(part) stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\"'"]];
        NSString *lower=name.lowercaseString;NSFont *font=nil;
        if([lower isEqual:@"-apple-system"]||[lower isEqual:@"system-ui"]||[lower isEqual:@"sans-serif"])font=[NSFont systemFontOfSize:size];
        else if([lower isEqual:@"serif"])font=[NSFont fontWithName:@"Times" size:size];
        else if([lower isEqual:@"monospace"])font=[NSFont userFixedPitchFontOfSize:explicitSize ? size : 13];
        else font=[NSFont fontWithName:name size:size];
        if(font) {
            NSFontManager *manager=NSFontManager.sharedFontManager;
            NSFontTraitMask traits=[manager traitsOfFont:fallback]&(NSBoldFontMask|NSItalicFontMask);
            NSFont *out=traits ? [manager convertFont:font toHaveTrait:traits] : font;
            if(getenv("MINE_TRACE_HTML"))fprintf(stderr,"mine: htmlFont fam=%s fallback=%s traits=%lu out=%s outTraits=%lu pt=%.1f\n",families.UTF8String,fallback.fontName.UTF8String,(unsigned long)traits,out.fontName.UTF8String,(unsigned long)[manager traitsOfFont:out],out.pointSize);
            return out;
        }
    }
    return fallback;
}
static void fontTrait(NSMutableDictionary *attrs,NSFontTraitMask trait,BOOL have) {
    NSFont *font=attrs[NSFontAttributeName];NSFontManager *manager=NSFontManager.sharedFontManager;
    NSFont *changed=have?[manager convertFont:font toHaveTrait:trait]:[manager convertFont:font toNotHaveTrait:trait];
    if(changed)attrs[NSFontAttributeName]=changed;
}
static void applyStyle(NSXMLNode *node,NSMutableDictionary *attrs,BOOL *pre,BOOL *explicitSize) {
    CGFloat inheritedPoints=[attrs[NSFontAttributeName] pointSize];
    NSString *tag=node.name.lowercaseString?:@"";
    if([tag isEqual:@"b"]||[tag isEqual:@"strong"])fontTrait(attrs,NSBoldFontMask,YES);
    if([tag isEqual:@"i"]||[tag isEqual:@"em"])fontTrait(attrs,NSItalicFontMask,YES);
    if([tag isEqual:@"u"])attrs[NSUnderlineStyleAttributeName]=@1;
    if([tag isEqual:@"pre"]||[tag isEqual:@"code"]||[tag isEqual:@"tt"]||[tag isEqual:@"kbd"]){
        attrs[NSFontAttributeName]=[NSFont userFixedPitchFontOfSize:*explicitSize ? [attrs[NSFontAttributeName] pointSize] : 13];if([tag isEqual:@"pre"])*pre=YES;
    }
    if([tag isEqual:@"a"]&&attribute(node,@"href")){
        NSString *href=attribute(node,@"href");NSURL *url=[NSURL URLWithString:href];
        if(url.host.length && !url.path.length &&
           ([url.scheme.lowercaseString isEqual:@"http"]||[url.scheme.lowercaseString isEqual:@"https"])) {
            NSURLComponents *parts=[NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
            parts.path=@"/";url=parts.URL;
        }
        if(url)attrs[NSLinkAttributeName]=url;
        attrs[NSForegroundColorAttributeName]=[NSColor colorWithSRGBRed:0 green:0 blue:1 alpha:1];attrs[NSUnderlineStyleAttributeName]=@1;
    }
    NSColor *color=htmlColor(attribute(node,@"color"));if(color)attrs[NSForegroundColorAttributeName]=color;
    NSString *families=attribute(node,@"face");if(families)attrs[NSFontAttributeName]=htmlFont(families,[attrs[NSFontAttributeName] pointSize],attrs[NSFontAttributeName],*explicitSize);
    NSString *style=attribute(node,@"style");
    for(NSString *rule in [style componentsSeparatedByString:@";"]) {
        NSRange colon=[rule rangeOfString:@":"];if(colon.location==NSNotFound)continue;
        NSString *key=trim([rule substringToIndex:colon.location]).lowercaseString;
        NSString *value=trim([rule substringFromIndex:colon.location+1]),*lower=value.lowercaseString;
        NSFont *font=attrs[NSFontAttributeName];
        if([key isEqual:@"font-family"])attrs[NSFontAttributeName]=htmlFont(value,font.pointSize,font,*explicitSize);
        else if([key isEqual:@"font-size"]){
            double size=value.doubleValue;
            if([lower hasSuffix:@"pt"])size*=4./3.;
            else if([lower hasSuffix:@"em"])size*=inheritedPoints;
            else if([lower hasSuffix:@"%"])size*=inheritedPoints/100.;
            if(size>0&&isfinite(size)){
                // Resizing a face is not a family lookup: the current font may
                // carry a PostScript or localized name that no family query
                // resolves. Keep the exact face and change only its size.
                NSFont *resized=[NSFontManager.sharedFontManager convertFont:font toSize:size];
                if(resized)attrs[NSFontAttributeName]=resized;
                *explicitSize=YES;
            }
        } else if([key isEqual:@"font-weight"])fontTrait(attrs,NSBoldFontMask,[lower isEqual:@"bold"]||[lower isEqual:@"bolder"]||value.doubleValue>=600);
        else if([key isEqual:@"font-style"])fontTrait(attrs,NSItalicFontMask,[lower isEqual:@"italic"]||[lower isEqual:@"oblique"]);
        else if([key isEqual:@"color"]){NSColor *c=htmlColor(value);if(c)attrs[NSForegroundColorAttributeName]=c;}
        else if([key isEqual:@"text-decoration"]){
            if([lower rangeOfString:@"underline"].location!=NSNotFound)attrs[NSUnderlineStyleAttributeName]=@1;
            else if([lower isEqual:@"none"])[attrs removeObjectForKey:NSUnderlineStyleAttributeName];
        } else if([key isEqual:@"text-align"]){
            NSMutableParagraphStyle *p=[[NSParagraphStyle.defaultParagraphStyle mutableCopy] autorelease];
            if([lower isEqual:@"left"])p.alignment=NSTextAlignmentLeft;else if([lower isEqual:@"right"])p.alignment=NSTextAlignmentRight;
            else if([lower isEqual:@"center"])p.alignment=NSTextAlignmentCenter;else if([lower isEqual:@"justify"])p.alignment=NSTextAlignmentJustified;
            attrs[NSParagraphStyleAttributeName]=[[p copy] autorelease];
        } else if([key isEqual:@"white-space"]) *pre=[lower isEqual:@"pre"]||[lower isEqual:@"pre-wrap"];
        else if([key isEqual:@"display"]&&[lower isEqual:@"none"])attrs[@"MineHTMLHidden"]=@YES;
    }
}
@interface MineHTMLText : NSObject {
    NSMutableAttributedString *_text;
    BOOL _space;
    NSDictionary *_spaceAttributes;
    NSUInteger _paragraphDepth;
}
- (void)visit:(NSXMLNode *)node attributes:(NSDictionary *)attrs pre:(BOOL)pre explicitSize:(BOOL)explicitSize;
- (NSAttributedString *)result;
@end
@implementation MineHTMLText
- (instancetype)init {if((self=[super init]))_text=[[NSMutableAttributedString alloc] initWithString:@""];return self;}
- (void)dealloc {[_text release];[_spaceAttributes release];[super dealloc];}
- (NSAttributedString *)result {return _text;}
- (void)append:(NSString *)value attributes:(NSDictionary *)attrs {
    if(value.length)[_text appendAttributedString:[[[NSAttributedString alloc] initWithString:value attributes:attrs] autorelease]];
}
- (void)clearSpace {
    _space=NO;[_spaceAttributes release];_spaceAttributes=nil;
}
- (void)flushSpace {
    if(_space&&_text.length&&!htmlBreak([_text.string characterAtIndex:_text.length-1]))
        [self append:@" " attributes:_spaceAttributes];
    [self clearSpace];
}
- (void)newline:(NSDictionary *)attrs {
    [self clearSpace];if(_text.length&&[_text.string characterAtIndex:_text.length-1]!='\n')[self append:@"\n" attributes:attrs];
}
- (void)visit:(NSXMLNode *)node attributes:(NSDictionary *)attrs pre:(BOOL)pre explicitSize:(BOOL)explicitSize {
    if(node.kind==NSXMLTextKind){
        NSString *input=node.stringValue;if(pre){[self flushSpace];[self append:input attributes:attrs];return;}
        NSMutableString *piece=[NSMutableString string];
        for(NSUInteger i=0;i<input.length;){
            unichar c=[input characterAtIndex:i];
            if(htmlSpace(c)){
                [self append:piece attributes:attrs];[piece setString:@""];
                if(!_space){_space=YES;_spaceAttributes=[attrs copy];}
                i++;continue;
            }
            [self flushSpace];NSUInteger count=c>=0xd800&&c<=0xdbff&&i+1<input.length&&[input characterAtIndex:i+1]>=0xdc00&&[input characterAtIndex:i+1]<=0xdfff?2:1;
            [piece appendString:[input substringWithRange:NSMakeRange(i,count)]];i+=count;
        }
        [self append:piece attributes:attrs];return;
    }
    if(node.kind!=NSXMLElementKind&&node.kind!=NSXMLDocumentKind)return;
    NSString *tag=node.name.lowercaseString?:@"";
    if([tag isEqual:@"head"]||[tag isEqual:@"script"]||[tag isEqual:@"style"])return;
    NSMutableDictionary *next=[NSMutableDictionary dictionaryWithDictionary:attrs];applyStyle(node,next,&pre,&explicitSize);
    if([next[@"MineHTMLHidden"] boolValue])return;[next removeObjectForKey:@"MineHTMLHidden"];
    if([tag isEqual:@"br"]){[self clearSpace];[self append:_paragraphDepth ? @"\u2028" : @"\n" attributes:next];return;}
    BOOL block=[@[@"p",@"div",@"pre",@"li",@"ul",@"ol",@"blockquote",@"h1",@"h2",@"h3",@"h4",@"h5",@"h6"] containsObject:tag];
    if(block)[self newline:next];
    if([tag isEqual:@"li"])[self append:@"• " attributes:next];
    if([tag isEqual:@"p"])_paragraphDepth++;
    for(NSXMLNode *child in node.children)[self visit:child attributes:next pre:pre explicitSize:explicitSize];
    if([tag isEqual:@"p"])_paragraphDepth--;
    if(block)[self newline:next];
}
@end
@implementation NSAttributedString (NSHTMLTextImport)
- (instancetype)initWithHTML:(NSData *)data documentAttributes:(NSDictionary **)attributes {
    return [self initWithHTML:data options:nil documentAttributes:attributes];
}
- (instancetype)initWithHTML:(NSData *)data options:(NSDictionary *)options documentAttributes:(NSDictionary **)attributes {
    if(attributes)*attributes=nil;
    NSStringEncoding encoding=[options[NSCharacterEncodingDocumentOption] unsignedIntegerValue]?:NSUTF8StringEncoding;
    NSString *source=[[[NSString alloc] initWithData:data encoding:encoding] autorelease];
    if(!source){[self release];return nil;}
    // Prefer a strict parse so author-written inline nesting survives exactly.
    // HTML tidy is a repair pass: it can reorder or drop inline elements such
    // as <b><i><span>. Fragments that are not well-formed XML still go through
    // tidy, which is the historical behaviour for real-world HTML.
    NSXMLDocument *doc=[[[NSXMLDocument alloc] initWithXMLString:source
                                                         options:NSXMLNodePreserveWhitespace
                                                           error:NULL] autorelease];
    if(!doc)doc=[[[NSXMLDocument alloc] initWithXMLString:source options:NSXMLDocumentTidyHTML error:NULL] autorelease];
    if(!doc){[self release];return nil;}
    NSDictionary *defaults=@{NSFontAttributeName:[NSFont fontWithName:@"Times" size:12] ?: [NSFont userFontOfSize:12],
        NSParagraphStyleAttributeName:NSParagraphStyle.defaultParagraphStyle};
    MineHTMLText *builder=[[[MineHTMLText alloc] init] autorelease];[builder visit:doc attributes:defaults pre:NO explicitSize:NO];
    self=[self initWithAttributedString:builder.result];
    if(attributes)*attributes=@{NSDocumentTypeDocumentAttribute:NSHTMLTextDocumentType};
    return self;
}
@end
