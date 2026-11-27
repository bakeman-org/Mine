/* SPDX-License-Identifier: MIT -- real byte encodings, SAX events and failures. */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#import <Foundation/NSXMLParser.h>
#include <pthread.h>
#include <unistd.h>
static NSUInteger checks;
#undef CHECK
#define CHECK(value) do{NSUInteger current=__atomic_add_fetch(&checks,1,__ATOMIC_RELAXED);if(!(value)){fprintf(stderr,"XML check %lu line %d: %s\n",(unsigned long)current,__LINE__,#value);abort();}}while(0)
@interface XMLRecord:NSObject<NSXMLParserDelegate>
@property(retain) NSMutableArray *events,*elements,*namespaces,*declarations;
@property(retain) NSMutableString *characters;
@property(retain) NSMutableData *CDATA;
@property(retain) NSError *error;
@property(copy) NSString *abortName,*throwName;
@property(retain) NSData *resolved;
@property(copy) NSString *resolvedName;
@property BOOL nested;
@end
@implementation XMLRecord
- (instancetype)init {if((self=[super init])){_events=[NSMutableArray new];_elements=[NSMutableArray new];_namespaces=[NSMutableArray new];_declarations=[NSMutableArray new];_characters=[NSMutableString new];_CDATA=[NSMutableData new];}return self;}
- (void)parserDidStartDocument:(NSXMLParser *)parser {(void)parser;[_events addObject:@"document-start"];}
- (void)parserDidEndDocument:(NSXMLParser *)parser {(void)parser;[_events addObject:@"document-end"];}
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)URI qualifiedName:(NSString *)qualifiedName attributes:(NSDictionary *)attributes {
    [_events addObject:[@"start:" stringByAppendingString:name]];[_elements addObject:@{ @"name":name,@"URI":URI?:NSNull.null,@"qualified":qualifiedName?:NSNull.null,@"attributes":attributes }];
    CHECK(parser.lineNumber>0&&parser.columnNumber>0);
    if([name isEqual:_abortName])[parser abortParsing];
    if([name isEqual:_throwName])[[NSException exceptionWithName:@"XMLDelegate" reason:@"actual callback exception" userInfo:nil]raise];
    if(_nested){_nested=NO;NSData *data=[@"<nested/>"dataUsingEncoding:NSUTF8StringEncoding];NSXMLParser *nested=[[NSXMLParser alloc]initWithData:data];CHECK([nested parse]);[nested release];}
}
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)URI qualifiedName:(NSString *)qualifiedName {(void)parser;(void)URI;(void)qualifiedName;[_events addObject:[@"end:" stringByAppendingString:name]];}
- (void)parser:(NSXMLParser *)parser didStartMappingPrefix:(NSString *)prefix toURI:(NSString *)URI {(void)parser;[_namespaces addObject:[NSString stringWithFormat:@"+%@=%@",prefix,URI]];}
- (void)parser:(NSXMLParser *)parser didEndMappingPrefix:(NSString *)prefix {(void)parser;[_namespaces addObject:[@"-"stringByAppendingString:prefix]];}
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string {(void)parser;[_characters appendString:string];}
- (void)parser:(NSXMLParser *)parser foundIgnorableWhitespace:(NSString *)string {(void)parser;[_characters appendString:string];}
- (void)parser:(NSXMLParser *)parser foundComment:(NSString *)comment {(void)parser;[_events addObject:[@"comment:"stringByAppendingString:comment]];}
- (void)parser:(NSXMLParser *)parser foundProcessingInstructionWithTarget:(NSString *)target data:(NSString *)data {(void)parser;[_events addObject:[NSString stringWithFormat:@"instruction:%@=%@",target,data]];}
- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)data {(void)parser;[_CDATA appendData:data];}
- (void)parser:(NSXMLParser *)parser foundInternalEntityDeclarationWithName:(NSString *)name value:(NSString *)value {(void)parser;[_declarations addObject:[NSString stringWithFormat:@"entity:%@=%@",name,value]];}
- (void)parser:(NSXMLParser *)parser foundExternalEntityDeclarationWithName:(NSString *)name publicID:(NSString *)publicID systemID:(NSString *)systemID {(void)parser;(void)publicID;[_declarations addObject:[NSString stringWithFormat:@"external:%@=%@",name,systemID]];}
- (void)parser:(NSXMLParser *)parser foundElementDeclarationWithName:(NSString *)name model:(NSString *)model {(void)parser;[_declarations addObject:[NSString stringWithFormat:@"element:%@=%@",name,model]];}
- (void)parser:(NSXMLParser *)parser foundAttributeDeclarationWithName:(NSString *)name forElement:(NSString *)element type:(NSString *)type defaultValue:(NSString *)value {(void)parser;[_declarations addObject:[NSString stringWithFormat:@"attribute:%@.%@:%@=%@",element,name,type,value]];}
- (void)parser:(NSXMLParser *)parser foundNotationDeclarationWithName:(NSString *)name publicID:(NSString *)publicID systemID:(NSString *)systemID {(void)parser;(void)publicID;(void)systemID;[_declarations addObject:[@"notation:"stringByAppendingString:name]];}
- (void)parser:(NSXMLParser *)parser foundUnparsedEntityDeclarationWithName:(NSString *)name publicID:(NSString *)publicID systemID:(NSString *)systemID notationName:(NSString *)notationName {(void)parser;(void)publicID;(void)systemID;[_declarations addObject:[NSString stringWithFormat:@"unparsed:%@=%@",name,notationName]];}
- (NSData *)parser:(NSXMLParser *)parser resolveExternalEntityName:(NSString *)name systemID:(NSString *)systemID {(void)parser;(void)systemID;self.resolvedName=name;return _resolved;}
- (void)parser:(NSXMLParser *)parser parseErrorOccurred:(NSError *)error {(void)parser;self.error=error;[_events addObject:@"error"];}
- (void)dealloc {[_events release];[_elements release];[_namespaces release];[_declarations release];[_characters release];[_CDATA release];[_error release];[_abortName release];[_throwName release];[_resolved release];[_resolvedName release];[super dealloc];}
@end
@interface TinyInput:NSInputStream
@property NSUInteger reads;
@property BOOL closed;
@end
@implementation TinyInput
- (NSInteger)read:(uint8_t *)buffer maxLength:(NSUInteger)length {++_reads;return[super read:buffer maxLength:length?1:0];}
- (void)close {_closed=YES;[super close];}
@end
@interface FailingInput:TinyInput @end
@implementation FailingInput
- (NSInteger)read:(uint8_t *)buffer maxLength:(NSUInteger)length {(void)buffer;(void)length;return -1;}
- (NSError *)streamError {return[NSError errorWithDomain:@"InputFixture"code:71 userInfo:nil];}
@end
static NSData *utf8(NSString *s){return[s dataUsingEncoding:NSUTF8StringEncoding];}
static NSXMLParser *parser(NSData *data,XMLRecord **record){NSXMLParser *p=[[[NSXMLParser alloc]initWithData:data]autorelease];*record=[[[XMLRecord alloc]init]autorelease];p.delegate=*record;return p;}
static void *worker(void *unused){(void)unused;@autoreleasepool{NSXMLParser *p=[[NSXMLParser alloc]initWithData:utf8(@"<parallel>雪</parallel>")];CHECK([p parse]&&!p.parserError);[p release];}return NULL;}
int main(void){@autoreleasepool{
    NSString *sample=@"<?xml version='1.0'?><!DOCTYPE r [<!ELEMENT r (#PCDATA|n:child)*><!ELEMENT n:child EMPTY><!ATTLIST n:child a CDATA 'default'><!ENTITY hello 'héllo'>]><r xmlns='urn:root' xmlns:n='urn:n'>&hello; &#x1F603;<n:child n:x='x&amp;y'/><![CDATA[<raw>]]><!--comment--><?task data?></r>";
    XMLRecord *record;NSXMLParser *p=parser(utf8(sample),&record);CHECK(!p.shouldProcessNamespaces&&!p.shouldReportNamespacePrefixes&&!p.shouldResolveExternalEntities&&p.externalEntityResolvingPolicy==NSXMLParserResolveExternalEntitiesNever);p.shouldProcessNamespaces=YES;p.shouldReportNamespacePrefixes=YES;record.nested=YES;
    CHECK([p parse]&&!p.parserError);CHECK([record.characters isEqual:@"héllo 😃"]);CHECK([record.elements[0][@"name"]isEqual:@"r"]&&[record.elements[0][@"URI"]isEqual:@"urn:root"]);CHECK([record.elements[1][@"name"]isEqual:@"child"]&&[record.elements[1][@"qualified"]isEqual:@"n:child"]);CHECK([record.elements[1][@"attributes"][@"n:x"]isEqual:@"x&y"]&&[record.elements[1][@"attributes"][@"a"]isEqual:@"default"]);CHECK(!record.elements[0][@"attributes"][@"xmlns"]);CHECK((record.namespaces.count==4&&[record.namespaces containsObject:@"+=urn:root"]&&[record.namespaces containsObject:@"+n=urn:n"]&&[record.namespaces containsObject:@"-"]&&[record.namespaces containsObject:@"-n"]));CHECK([record.CDATA isEqual:utf8(@"<raw>")]);CHECK([record.events containsObject:@"comment:comment"]&&[record.events containsObject:@"instruction:task=data"]);CHECK([record.events.firstObject isEqual:@"document-start"]&&[record.events.lastObject isEqual:@"document-end"]);CHECK([record.declarations containsObject:@"entity:hello=héllo"]&&[record.declarations containsObject:@"attribute:n:child.a:CDATA=default"]);CHECK(p.lineNumber>0&&p.columnNumber>0);
    p=parser(utf8(sample),&record);p.shouldReportNamespacePrefixes=YES;CHECK([p parse]);CHECK(record.elements[0][@"URI"]==NSNull.null&&record.elements[0][@"qualified"]==NSNull.null);CHECK([record.elements[0][@"attributes"][@"xmlns"]isEqual:@"urn:root"]&&[record.elements[1][@"name"]isEqual:@"n:child"]);CHECK(record.namespaces.count==4);
    NSString *wide=@"<?xml version='1.0' encoding='UTF-16'?><r>雪🙂</r>";NSData *wideData=[wide dataUsingEncoding:NSUnicodeStringEncoding];p=parser(wideData,&record);CHECK([p parse]&&[record.characters isEqual:@"雪🙂"]);
    const char latin[]="<?xml version='1.0' encoding='ISO-8859-1'?><r>caf\xe9</r>";p=parser([NSData dataWithBytes:latin length:sizeof(latin)-1],&record);CHECK([p parse]&&[record.characters isEqual:@"café"]);
    p=parser(utf8(@"<r>\n<child></wrong></r>"),&record);CHECK(![p parse]);CHECK([p.parserError.domain isEqual:NSXMLParserErrorDomain]&&p.parserError.code==NSXMLParserTagNameMismatchError&&record.error==p.parserError);CHECK([p.parserError.userInfo[@"NSXMLParserErrorLineNumber"]integerValue]==2&&p.lineNumber==2&&p.columnNumber>0);CHECK(![record.events containsObject:@"document-end"]);
    p=parser([NSData data],&record);CHECK(![p parse]&&p.parserError.code==NSXMLParserEmptyDocumentError);
    const uint8_t invalid[]={ '<','r','>',0xff,'<','/','r','>' };p=parser([NSData dataWithBytes:invalid length:sizeof(invalid)],&record);CHECK(![p parse]&&p.parserError);
    p=parser(utf8(@"<root><stop/><after/></root>"),&record);record.abortName=@"stop";CHECK(![p parse]&&p.parserError.code==NSXMLParserDelegateAbortedParseError&&record.error==p.parserError);CHECK(![record.events containsObject:@"start:after"]&&![record.events containsObject:@"document-end"]);
    p=parser(utf8(@"<root/>"),&record);record.throwName=@"root";BOOL caught=NO;@try{[p parse];}@catch(NSException *e){caught=[e.name isEqual:@"XMLDelegate"];}CHECK(caught);p=parser(utf8(@"<recovered/>"),&record);CHECK([p parse]);
    TinyInput *stream=[[TinyInput alloc]initWithData:wideData];record=[[[XMLRecord alloc]init]autorelease];p=[[[NSXMLParser alloc]initWithStream:stream]autorelease];p.delegate=record;CHECK([p parse]&&[record.characters isEqual:@"雪🙂"]&&stream.reads>wideData.length&&stream.closed);[stream release];
    FailingInput *failure=[[FailingInput alloc]initWithData:[NSData data]];p=[[[NSXMLParser alloc]initWithStream:failure]autorelease];CHECK(![p parse]&&[p.parserError.domain isEqual:@"InputFixture"]&&p.parserError.code==71&&failure.closed);[failure release];
    NSString *dir=[NSTemporaryDirectory()stringByAppendingPathComponent:[NSString stringWithFormat:@"mine-xml-%d",getpid()]];CHECK([NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL]);NSString *entity=[dir stringByAppendingPathComponent:@"external.ent"],*document=[dir stringByAppendingPathComponent:@"document.xml"];CHECK([utf8(@"from-file")writeToFile:entity atomically:NO]);CHECK([utf8(@"<!DOCTYPE r [<!ENTITY ext SYSTEM 'external.ent'>]><r>&ext;</r>")writeToFile:document atomically:NO]);
    p=[[[NSXMLParser alloc]initWithContentsOfURL:[NSURL fileURLWithPath:document]]autorelease];record=[[[XMLRecord alloc]init]autorelease];p.delegate=record;CHECK([p parse]&&record.characters.length==0&&record.resolvedName==nil);
    // Delegate data resolves even with the default policy forbidding automatic IO.
    p=[[[NSXMLParser alloc]initWithContentsOfURL:[NSURL fileURLWithPath:document]]autorelease];record=[[[XMLRecord alloc]init]autorelease];record.resolved=utf8(@"delegate-雪");p.delegate=record;p.shouldResolveExternalEntities=YES;CHECK([p parse]&&[record.characters isEqual:@"delegate-雪"]&&[record.resolvedName isEqual:@"ext"]);
    // A separate no-external-DTD document exercises relative automatic file IO.
    CHECK([utf8(@"<!DOCTYPE r [<!ENTITY ext SYSTEM 'external.ent'>]><r>&ext;</r>")writeToFile:document atomically:NO]);p=[[[NSXMLParser alloc]initWithContentsOfURL:[NSURL fileURLWithPath:document]]autorelease];record=[[[XMLRecord alloc]init]autorelease];p.delegate=record;p.shouldResolveExternalEntities=YES;p.externalEntityResolvingPolicy=NSXMLParserResolveExternalEntitiesNoNetwork;CHECK([p parse]&&[record.characters isEqual:@"from-file"]&&[record.resolvedName isEqual:@"ext"]);
    p=[[[NSXMLParser alloc]initWithContentsOfURL:[NSURL fileURLWithPath:document]]autorelease];record=[[[XMLRecord alloc]init]autorelease];p.delegate=record;p.shouldResolveExternalEntities=YES;p.allowedExternalEntityURLs=[NSSet setWithObject:[NSURL fileURLWithPath:entity]];CHECK([p parse]&&[record.characters isEqual:@"from-file"]);CHECK([NSFileManager.defaultManager removeItemAtPath:dir error:NULL]);
    p=parser(utf8(@"<!DOCTYPE r [<!ELEMENT r EMPTY><!NOTATION image SYSTEM 'image/jpeg'><!ENTITY picture SYSTEM 'picture.jpg' NDATA image>]><r/>"),&record);CHECK([p parse]);CHECK([record.declarations containsObject:@"notation:image"]&&[record.declarations containsObject:@"unparsed:picture=image"]&&[record.declarations containsObject:@"element:r=EMPTY"]);
    XMLRecord *weakDelegate=[XMLRecord new];p=[[[NSXMLParser alloc]initWithData:utf8(@"<node/>")]autorelease];p.delegate=weakDelegate;[weakDelegate release];CHECK(p.delegate==nil&&[p parse]);
    pthread_t thread;CHECK(!pthread_create(&thread,NULL,worker,NULL));p=parser(utf8(@"<main-thread/>"),&record);CHECK([p parse]);CHECK(!pthread_join(thread,NULL));
    printf("xml-parser: %lu checks passed; real encodings/namespaces/DTD/entities/stream/error/abort/reentrant/weak delegates\n",(unsigned long)checks);
}return 0;}
