/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
static NSString *feed=@"<?xml version='1.0' encoding='UTF-8'?><rss xmlns:sparkle='http://www.andymatuschak.org/xml-namespaces/sparkle'>\n"
    "<channel><item><title>VLC &amp; Mine 😀</title><enclosure url='https://example.invalid/vlc.zip' sparkle:version='42'/>"
    "<description xml:lang='zh'><![CDATA[<p>更新</p>]]></description></item><item><title>old</title></item></channel></rss>";
int main(void) {
    @autoreleasepool {
        NSError *error=nil;
        NSXMLDocument *doc=[[[NSXMLDocument alloc] initWithXMLString:feed options:NSXMLNodeLoadExternalEntitiesNever error:&error] autorelease];
        CHECK(doc && !error && doc.kind==NSXMLDocumentKind && !doc.name);
        NSArray *items=[doc nodesForXPath:@"/rss/channel/item" error:&error];CHECK(items.count==2 && !error);
        NSXMLElement *item=items[0],*enclosure=[item elementsForName:@"enclosure"].firstObject;
        CHECK([item isKindOfClass:NSXMLElement.class] && item.rootDocument==doc && doc.rootElement.rootDocument==doc);
        CHECK(item.childCount==3 && item.children[1]==enclosure && [item childAtIndex:1]==enclosure);
        CHECK(enclosure.previousSibling==item.children[0] && enclosure.nextSibling==item.children[2] && enclosure.parent==item);
        CHECK(enclosure.index==1 && enclosure.level==4 && enclosure.lineNumber==2);
        CHECK([[item.children[0] stringValue] isEqual:@"VLC & Mine 😀"]);
        CHECK([[enclosure attributeForName:@"url"].stringValue isEqual:@"https://example.invalid/vlc.zip"]);
        NSXMLNode *version=[enclosure attributeForName:@"sparkle:version"];
        CHECK(version.kind==NSXMLAttributeKind && [version.name isEqual:@"sparkle:version"] && [version.localName isEqual:@"version"]);
        CHECK([version.prefix isEqual:@"sparkle"] && [version.URI isEqual:@"http://www.andymatuschak.org/xml-namespaces/sparkle"]);
        CHECK([[enclosure nodesForXPath:@"@sparkle:version" error:&error].firstObject stringValue] && !error);
        CHECK([enclosure nodesForXPath:@"@sparkle:version" error:&error].firstObject==version);
        NSXMLElement *description=item.children[2];CHECK([[description attributeForName:@"xml:lang"].stringValue isEqual:@"zh"]);
        CHECK([description.stringValue isEqual:@"<p>更新</p>"] && [doc nodesForXPath:@"//missing" error:&error].count==0 && !error);
        CHECK(![doc nodesForXPath:@"//*[" error:&error] && [error.domain isEqual:NSXMLParserErrorDomain]);
        CHECK(![doc nodesForXPath:@"count(//item)" error:&error] && error);
        NSXMLDocument *roundtrip=[[[NSXMLDocument alloc] initWithData:doc.XMLData options:0 error:&error] autorelease];
        CHECK(roundtrip && !error && [roundtrip nodesForXPath:@"/rss/channel/item" error:&error].count==2);
        CHECK(![[[NSXMLDocument alloc] initWithXMLString:@"<rss>\n<bad></rss>" options:0 error:&error] autorelease]);
        CHECK(error && [error.userInfo[@"NSXMLParserErrorLineNumber"] integerValue]==2);
        CHECK(![[[NSXMLDocument alloc] initWithXMLString:feed options:1UL<<11 error:&error] autorelease] && error);
        NSXMLDocument *spaces=[[[NSXMLDocument alloc] initWithXMLString:@"<root>\n <a/>\n</root>" options:NSXMLNodePreserveWhitespace error:&error] autorelease];
        CHECK(spaces.rootElement.childCount==3 && [spaces.rootElement.children[0] kind]==NSXMLTextKind);
        NSXMLElement *retained=nil;
        @autoreleasepool {
            NSXMLDocument *shortLived=[[[NSXMLDocument alloc] initWithXMLString:feed options:0 error:&error] autorelease];
            retained=[shortLived.rootElement retain];
        }
        CHECK([retained.name isEqual:@"rss"] && [retained.rootDocument nodesForXPath:@"/rss/channel/item" error:&error].count==2);
        [retained release];
        char directory[]="/tmp/mine-xml-XXXXXX";CHECK(mkdtemp(directory));
        NSString *root=[NSString stringWithUTF8String:directory],*path=[root stringByAppendingPathComponent:@"feed.xml"];
        @try {
            CHECK([feed writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:&error]);
            NSXMLDocument *file=[[[NSXMLDocument alloc] initWithContentsOfURL:[NSURL fileURLWithPath:path]
                options:NSXMLNodeLoadExternalEntitiesNever error:&error] autorelease];
            CHECK(file && !error && [file nodesForXPath:@"/rss/channel/item" error:&error].count==2);
            NSString *external=[NSString stringWithFormat:@"<!DOCTYPE root [<!ENTITY ext SYSTEM 'file://%@'>]><root>&ext;</root>",path];
            NSXMLDocument *noEntities=[[[NSXMLDocument alloc] initWithXMLString:external options:NSXMLNodeLoadExternalEntitiesNever error:&error] autorelease];
            CHECK(noEntities && !error && ![noEntities.rootElement.stringValue containsString:@"VLC"]);
        } @finally { [NSFileManager.defaultManager removeItemAtPath:root error:NULL]; }
    }
    puts("xml:Sparkle appcast XPath namespaces attributes immutable DOM lifetime and parse errors");return 0;
}
