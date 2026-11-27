/* SPDX-License-Identifier: MIT -- SAX2 callbacks over Mine's locked guest libxml2.
 * A context-local loader and error handler permit simultaneous/nested parsers.
 * Delegate exceptions are caught before leaving callbacks through C frames.
 */
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#import <Foundation/NSXMLParser.h>
#import <Foundation/NSStream.h>
#include <libxml/parser.h>
#include <libxml/SAX2.h>
#include <libxml/entities.h>
#include <libxml/valid.h>
#include <string.h>
@interface NSXMLParser () {
@package
    NSData *_data;
    NSInputStream *_stream;
    NSURL *_url;
    __weak id<NSXMLParserDelegate> _delegate;
    NSError *_parserError;
    id _callbackException;
    xmlParserCtxt *_context;
    NSMutableArray *_namespaceFrames;
    NSMutableDictionary *_externalEntities;
    BOOL _parsing,_finished,_aborted;
    BOOL _shouldProcessNamespaces,_shouldReportNamespacePrefixes,_shouldResolveExternalEntities;
    NSXMLParserExternalEntityResolvingPolicy _externalEntityResolvingPolicy;
    NSSet *_allowedExternalEntityURLs;
    NSInteger _line,_column;
    NSString *_publicID,*_systemID;
}
- (void)mineCaptureException:(id)exception;
- (void)mineError:(NSError *)error;
@end
static NSString *text(const xmlChar *value) {return value?[NSString stringWithUTF8String:(const char *)value]:nil;}
static NSString *slice(const xmlChar *bytes,size_t length) {return [[[NSString alloc]initWithBytes:bytes length:length encoding:NSUTF8StringEncoding]autorelease];}
static NSString *qualified(const xmlChar *local,const xmlChar *prefix) {NSString *name=text(local);return prefix?[NSString stringWithFormat:@"%@:%@",text(prefix),name]:name;}
#define EVENT_BEGIN NSXMLParser *p=(id)context;if(p->_aborted||p->_callbackException)return;@try {
#define EVENT_END } @catch(id exception){[p mineCaptureException:exception];}
#define SEND(selName,call) do{id<NSXMLParserDelegate>d=p.delegate;if([d respondsToSelector:@selector(selName)]){call;}}while(0)
static void documentStart(void *context) {EVENT_BEGIN
    xmlSAX2StartDocument(p->_context);
    SEND(parserDidStartDocument:,[d parserDidStartDocument:p]);
EVENT_END}
static void documentEnd(void *context) {EVENT_BEGIN
    xmlSAX2EndDocument(p->_context);
    if(!p->_parserError)SEND(parserDidEndDocument:,[d parserDidEndDocument:p]);
EVENT_END}
static void start(void *context,const xmlChar *local,const xmlChar *prefix,const xmlChar *URI,int namespaceCount,const xmlChar **namespaces,int attributeCount,int defaulted,const xmlChar **attributes) {
    (void)defaulted;EVENT_BEGIN
    NSMutableDictionary *values=[NSMutableDictionary dictionary];NSMutableArray *frame=[NSMutableArray array];
    for(int i=0;i<namespaceCount;++i){NSString *key=text(namespaces[i*2])?:@"",*value=text(namespaces[i*2+1])?:@"";
        if(p->_shouldReportNamespacePrefixes){[frame addObject:key];SEND(parser:didStartMappingPrefix:toURI:,[d parser:p didStartMappingPrefix:key toURI:value]);if(p->_aborted)return;}
        if(!p->_shouldProcessNamespaces)values[key.length?[@"xmlns:" stringByAppendingString:key]:@"xmlns"]=value;
    }
    [p->_namespaceFrames addObject:frame];
    for(int i=0;i<attributeCount;++i){const xmlChar **a=attributes+i*5;values[qualified(a[0],a[1])]=slice(a[3],(size_t)(a[4]-a[3]))?:@"";}
    NSString *name=p->_shouldProcessNamespaces?text(local):qualified(local,prefix),*uri=p->_shouldProcessNamespaces?(text(URI)?:@""):nil,*qname=p->_shouldProcessNamespaces?qualified(local,prefix):nil;
    SEND(parser:didStartElement:namespaceURI:qualifiedName:attributes:,[d parser:p didStartElement:name namespaceURI:uri qualifiedName:qname attributes:values]);
EVENT_END}
static void end(void *context,const xmlChar *local,const xmlChar *prefix,const xmlChar *URI) {EVENT_BEGIN
    NSString *name=p->_shouldProcessNamespaces?text(local):qualified(local,prefix),*uri=p->_shouldProcessNamespaces?(text(URI)?:@""):nil,*qname=p->_shouldProcessNamespaces?qualified(local,prefix):nil;
    SEND(parser:didEndElement:namespaceURI:qualifiedName:,[d parser:p didEndElement:name namespaceURI:uri qualifiedName:qname]);
    NSArray *frame=[[[p->_namespaceFrames lastObject]retain]autorelease];[p->_namespaceFrames removeLastObject];
    for(NSString *key in [frame reverseObjectEnumerator]){if(p->_aborted)break;SEND(parser:didEndMappingPrefix:,[d parser:p didEndMappingPrefix:key]);}
EVENT_END}
static void characters(void *context,const xmlChar *bytes,int length) {EVENT_BEGIN
    SEND(parser:foundCharacters:,[d parser:p foundCharacters:slice(bytes,(size_t)length)]);
EVENT_END}
static void whitespace(void *context,const xmlChar *bytes,int length) {EVENT_BEGIN
    id<NSXMLParserDelegate>d=p.delegate;NSString *value=slice(bytes,(size_t)length);
    if([d respondsToSelector:@selector(parser:foundIgnorableWhitespace:)])[d parser:p foundIgnorableWhitespace:value];
    else if([d respondsToSelector:@selector(parser:foundCharacters:)])[d parser:p foundCharacters:value];
EVENT_END}
static void cdata(void *context,const xmlChar *bytes,int length) {EVENT_BEGIN
    SEND(parser:foundCDATA:,[d parser:p foundCDATA:[NSData dataWithBytes:bytes length:(NSUInteger)length]]);
EVENT_END}
static void comment(void *context,const xmlChar *bytes) {EVENT_BEGIN SEND(parser:foundComment:,[d parser:p foundComment:text(bytes)]);EVENT_END}
static void instruction(void *context,const xmlChar *target,const xmlChar *data) {EVENT_BEGIN
    SEND(parser:foundProcessingInstructionWithTarget:data:,[d parser:p foundProcessingInstructionWithTarget:text(target) data:text(data)]);
EVENT_END}
static void subset(void *context,const xmlChar *name,const xmlChar *publicID,const xmlChar *systemID) {EVENT_BEGIN
    [p->_publicID release];p->_publicID=[text(publicID)copy];[p->_systemID release];p->_systemID=[text(systemID)copy];
    if(systemID)p->_externalEntities[text(systemID)]=text(name)?:@"";
    xmlSAX2InternalSubset(p->_context,name,publicID,systemID);
EVENT_END}
static void externalSubset(void *context,const xmlChar *name,const xmlChar *publicID,const xmlChar *systemID) {EVENT_BEGIN
    if(p->_shouldResolveExternalEntities)xmlSAX2ExternalSubset(p->_context,name,publicID,systemID);
EVENT_END}
static xmlEntity *entity(void *context,const xmlChar *name) {
    NSXMLParser *p=(id)context;if(p->_aborted||p->_callbackException)return NULL;
    @try {return xmlSAX2GetEntity(p->_context,name);}@catch(id exception){[p mineCaptureException:exception];return NULL;}
}
static xmlEntity *parameterEntity(void *context,const xmlChar *name) {
    NSXMLParser *p=(id)context;if(p->_aborted||p->_callbackException)return NULL;
    @try {return xmlSAX2GetParameterEntity(p->_context,name);}@catch(id exception){[p mineCaptureException:exception];return NULL;}
}
static void entityDeclaration(void *context,const xmlChar *name,int type,const xmlChar *publicID,const xmlChar *systemID,xmlChar *content) {EVENT_BEGIN
    xmlSAX2EntityDecl(p->_context,name,type,publicID,systemID,content);
    if(systemID)p->_externalEntities[text(systemID)]=text(name);
    if(type==XML_INTERNAL_GENERAL_ENTITY||type==XML_INTERNAL_PARAMETER_ENTITY)SEND(parser:foundInternalEntityDeclarationWithName:value:,[d parser:p foundInternalEntityDeclarationWithName:text(name) value:text(content)]);
    else if(p->_shouldResolveExternalEntities)SEND(parser:foundExternalEntityDeclarationWithName:publicID:systemID:,[d parser:p foundExternalEntityDeclarationWithName:text(name) publicID:text(publicID) systemID:text(systemID)]);
EVENT_END}
static NSString *contentModel(xmlElementContent *node) {
    if(!node)return @"";NSString *value;
    switch(node->type){
    case XML_ELEMENT_CONTENT_PCDATA:value=@"#PCDATA";break;
    case XML_ELEMENT_CONTENT_ELEMENT:value=qualified(node->name,node->prefix);break;
    case XML_ELEMENT_CONTENT_SEQ:case XML_ELEMENT_CONTENT_OR:value=[NSString stringWithFormat:@"(%@%@%@)",contentModel(node->c1),node->type==XML_ELEMENT_CONTENT_SEQ?@",":@"|",contentModel(node->c2)];break;
    default:mineRaise(NSInternalInconsistencyException,@"Unknown XML content model");}
    NSString *suffix=node->ocur==XML_ELEMENT_CONTENT_OPT?@"?":node->ocur==XML_ELEMENT_CONTENT_MULT?@"*":node->ocur==XML_ELEMENT_CONTENT_PLUS?@"+":@"";return[value stringByAppendingString:suffix];
}
static void elementDeclaration(void *context,const xmlChar *name,int type,xmlElementContent *content) {EVENT_BEGIN
    NSString *model=type==XML_ELEMENT_TYPE_EMPTY?@"EMPTY":type==XML_ELEMENT_TYPE_ANY?@"ANY":contentModel(content);
    xmlSAX2ElementDecl(p->_context,name,type,content);
    SEND(parser:foundElementDeclarationWithName:model:,[d parser:p foundElementDeclarationWithName:text(name) model:model]);
EVENT_END}
static void attributeDeclaration(void *context,const xmlChar *element,const xmlChar *name,int type,int definition,const xmlChar *defaultValue,xmlEnumeration *tree) {EVENT_BEGIN
    NSString *kind=nil;static const char *types[]={"","CDATA","ID","IDREF","IDREFS","ENTITY","ENTITIES","NMTOKEN","NMTOKENS"};
    if(type>0&&type<=XML_ATTRIBUTE_NMTOKENS)kind=[NSString stringWithUTF8String:types[type]];
    else {NSMutableArray *items=[NSMutableArray array];for(xmlEnumeration *n=tree;n;n=n->next)[items addObject:text(n->name)];kind=[NSString stringWithFormat:type==XML_ATTRIBUTE_NOTATION?@"NOTATION (%@)":@"(%@)",[items componentsJoinedByString:@"|"]];}
    xmlSAX2AttributeDecl(p->_context,element,name,type,definition,defaultValue,tree);
    SEND(parser:foundAttributeDeclarationWithName:forElement:type:defaultValue:,[d parser:p foundAttributeDeclarationWithName:text(name) forElement:text(element) type:kind defaultValue:text(defaultValue)]);
EVENT_END}
static void notation(void *context,const xmlChar *name,const xmlChar *publicID,const xmlChar *systemID) {EVENT_BEGIN
    xmlSAX2NotationDecl(p->_context,name,publicID,systemID);
    SEND(parser:foundNotationDeclarationWithName:publicID:systemID:,[d parser:p foundNotationDeclarationWithName:text(name) publicID:text(publicID) systemID:text(systemID)]);
EVENT_END}
static void unparsed(void *context,const xmlChar *name,const xmlChar *publicID,const xmlChar *systemID,const xmlChar *notationName) {EVENT_BEGIN
    xmlSAX2UnparsedEntityDecl(p->_context,name,publicID,systemID,notationName);
    SEND(parser:foundUnparsedEntityDeclarationWithName:publicID:systemID:notationName:,[d parser:p foundUnparsedEntityDeclarationWithName:text(name) publicID:text(publicID) systemID:text(systemID) notationName:text(notationName)]);
EVENT_END}
static void issue(void *context,const xmlError *error) {EVENT_BEGIN
    if(error&&error->level>=XML_ERR_ERROR){NSString *description=text((const xmlChar *)error->message)?:@"XML parsing failed";
        NSError *failure=[NSError errorWithDomain:NSXMLParserErrorDomain code:error->code userInfo:@{NSLocalizedDescriptionKey:description,@"NSXMLParserErrorLineNumber":@(error->line),@"NSXMLParserErrorColumn":@(error->int2)}];[p mineError:failure];}
EVENT_END}
static BOOL same(id a,id b){return a==b||[a isEqual:b];}
static xmlParserErrors loadResource(void *context,const char *url,const char *publicID,xmlResourceType type,xmlParserInputFlags flags,xmlParserInput **out) {
    (void)publicID;(void)type;(void)flags;*out=NULL;NSXMLParser *p=(id)context;if(p->_aborted||p->_callbackException||!p->_shouldResolveExternalEntities)return XML_ERR_OK;
    @try {
        NSString *identifier=[NSString stringWithUTF8String:url],*name=p->_externalEntities[identifier];
        NSURL *target=[NSURL URLWithString:identifier relativeToURL:p->_url];
        if(!name)for(NSString *key in p->_externalEntities)if([[[NSURL URLWithString:key relativeToURL:p->_url]absoluteString]isEqual:target.absoluteString]){name=p->_externalEntities[key];break;}
        NSData *data=nil;id<NSXMLParserDelegate>d=p.delegate;
        if([d respondsToSelector:@selector(parser:resolveExternalEntityName:systemID:)])data=[d parser:p resolveExternalEntityName:name?:identifier systemID:identifier];
        if(p->_aborted)return XML_ERR_OK;
        if(data&&![data isKindOfClass:NSData.class])mineRaise(NSInvalidArgumentException,@"An XML entity resolver must return NSData or nil");
        BOOL allowed=[p->_allowedExternalEntityURLs containsObject:target];
        if(!data&&!allowed)switch(p->_externalEntityResolvingPolicy){
            case NSXMLParserResolveExternalEntitiesNever:return XML_ERR_OK;
            case NSXMLParserResolveExternalEntitiesNoNetwork:allowed=target.isFileURL;break;
            case NSXMLParserResolveExternalEntitiesSameOriginOnly:allowed=p->_url&&same(target.scheme,p->_url.scheme)&&same(target.host,p->_url.host)&&same(target.port,p->_url.port);break;
            case NSXMLParserResolveExternalEntitiesAlways:allowed=YES;break;
        }
        if(!data&&allowed){NSError *error=nil;data=[NSData dataWithContentsOfURL:target options:0 error:&error];if(!data){[p mineError:error?:[NSError errorWithDomain:NSXMLParserErrorDomain code:XML_IO_LOAD_ERROR userInfo:@{NSLocalizedDescriptionKey:@"Cannot read XML external entity"}]];return XML_IO_LOAD_ERROR;}}
        if(!data)return XML_ERR_OK;
        *out=xmlNewInputFromMemory(url,data.bytes?data.bytes:"",data.length,0);return*out?XML_ERR_OK:XML_ERR_NO_MEMORY;
    }@catch(id exception){[p mineCaptureException:exception];return XML_ERR_USER_STOP;}
}
@implementation NSXMLParser
@synthesize delegate=_delegate,shouldProcessNamespaces=_shouldProcessNamespaces,shouldReportNamespacePrefixes=_shouldReportNamespacePrefixes,shouldResolveExternalEntities=_shouldResolveExternalEntities,allowedExternalEntityURLs=_allowedExternalEntityURLs;
- (instancetype)init { [self release];mineRaise(NSInvalidArgumentException,@"Initialize an XML parser with data, a stream or a URL"); }
- (instancetype)mineInit {if((self=[super init])){_namespaceFrames=[NSMutableArray new];_externalEntities=[NSMutableDictionary new];}return self;}
- (instancetype)initWithData:(NSData *)data {if(![data isKindOfClass:NSData.class]){[self release];mineRaise(NSInvalidArgumentException,@"An XML parser requires data");}if((self=[self mineInit]))_data=[data copy];return self;}
- (instancetype)initWithStream:(NSInputStream *)stream {if(![stream isKindOfClass:NSInputStream.class]){[self release];mineRaise(NSInvalidArgumentException,@"An XML parser requires an input stream");}if((self=[self mineInit]))_stream=[stream retain];return self;}
- (instancetype)initWithContentsOfURL:(NSURL *)url {NSData *data=[NSData dataWithContentsOfURL:url options:0 error:NULL];if(!data){[self release];return nil;}self=[self initWithData:data];if(self)_url=[url copy];return self;}
- (NSXMLParserExternalEntityResolvingPolicy)externalEntityResolvingPolicy{return _externalEntityResolvingPolicy;}
- (void)setExternalEntityResolvingPolicy:(NSXMLParserExternalEntityResolvingPolicy)policy {if(policy>NSXMLParserResolveExternalEntitiesAlways)mineRaise(NSInvalidArgumentException,@"Invalid XML external-entity policy");_externalEntityResolvingPolicy=policy;}
- (NSError *)parserError{return _parserError;}
- (NSInteger)lineNumber{return _context?xmlSAX2GetLineNumber(_context):_line;}
- (NSInteger)columnNumber{return _context?xmlSAX2GetColumnNumber(_context):_column;}
- (NSString *)publicID{return _context?(text(xmlSAX2GetPublicId(_context))?:_publicID):_publicID;}
- (NSString *)systemID{return _context?(text(xmlSAX2GetSystemId(_context))?:_systemID):_systemID;}
- (void)mineCaptureException:(id)exception {if(!_callbackException)_callbackException=[exception retain];if(_context)xmlStopParser(_context);}
- (void)mineError:(NSError *)error {if(_parserError||_aborted||_callbackException)return;_parserError=[error retain];id<NSXMLParserDelegate>d=self.delegate;if([d respondsToSelector:@selector(parser:parseErrorOccurred:)])[d parser:self parseErrorOccurred:error];}
- (void)abortParsing {if(_parsing){_aborted=YES;if(_context)xmlStopParser(_context);}}
- (BOOL)parse {
    @synchronized(self){if(_parsing||_finished)mineRaise(NSInternalInconsistencyException,@"An XML parser is single-use and cannot recursively parse itself");_parsing=YES;}
    [self retain];BOOL opened=NO;int result=0;
    @try {
        xmlSAXHandler sax;memset(&sax,0,sizeof(sax));sax.initialized=XML_SAX2_MAGIC;
        sax.startDocument=documentStart;sax.endDocument=documentEnd;sax.startElementNs=start;sax.endElementNs=end;sax.characters=characters;sax.ignorableWhitespace=whitespace;sax.cdataBlock=cdata;sax.comment=comment;sax.processingInstruction=instruction;sax.internalSubset=subset;sax.externalSubset=externalSubset;sax.getEntity=entity;sax.getParameterEntity=parameterEntity;sax.entityDecl=entityDeclaration;sax.elementDecl=elementDeclaration;sax.attributeDecl=attributeDeclaration;sax.notationDecl=notation;sax.unparsedEntityDecl=unparsed;
        _context=xmlCreatePushParserCtxt(&sax,self,NULL,0,_url.absoluteString.UTF8String);
        if(!_context){[self mineError:[NSError errorWithDomain:NSXMLParserErrorDomain code:NSXMLParserOutOfMemoryError userInfo:nil]];return NO;}
        xmlCtxtSetErrorHandler(_context,issue,self);xmlCtxtSetResourceLoader(_context,loadResource,self);
        int options=XML_PARSE_NOENT|XML_PARSE_DTDATTR;if(_shouldResolveExternalEntities)options|=XML_PARSE_DTDLOAD;else options|=XML_PARSE_NO_XXE;
        if(xmlCtxtUseOptions(_context,options))mineRaise(NSInternalInconsistencyException,@"Required XML parser options are unavailable");
        if(_stream){[_stream open];opened=YES;uint8_t buffer[32768];
            while(!_aborted&&!_callbackException&&!result){NSInteger length=[_stream read:buffer maxLength:sizeof(buffer)];
                if(length<0){[self mineError:_stream.streamError?:[NSError errorWithDomain:NSXMLParserErrorDomain code:XML_IO_EIO userInfo:nil]];break;}
                result=xmlParseChunk(_context,(const char *)buffer,(int)length,length==0);if(!length)break;
            }
        }else {const char *bytes=_data.bytes;NSUInteger offset=0;
            while(offset<_data.length&&!_aborted&&!_callbackException&&!result){NSUInteger length=((_data.length-offset)<32768?(_data.length-offset):32768);result=xmlParseChunk(_context,bytes+offset,(int)length,0);offset+=length;}
            if(!_aborted&&!_callbackException&&!result)result=xmlParseChunk(_context,NULL,0,1);
        }
        if(_callbackException)@throw _callbackException;
        if(_aborted){NSError *error=[NSError errorWithDomain:NSXMLParserErrorDomain code:NSXMLParserDelegateAbortedParseError userInfo:@{NSLocalizedDescriptionKey:@"XML parsing was aborted by the delegate"}];[_parserError release];_parserError=nil;_aborted=NO;[self mineError:error];_aborted=YES;}
        else if(result&&!_parserError){const xmlError *error=xmlCtxtGetLastError(_context);if(error)issue(self,error);if(!_parserError)[self mineError:[NSError errorWithDomain:NSXMLParserErrorDomain code:result userInfo:nil]];}
        return !result&&!_parserError&&!_aborted;
    } @finally {
        if(opened)[_stream close];if(_context){_line=xmlSAX2GetLineNumber(_context);_column=xmlSAX2GetColumnNumber(_context);xmlDoc *doc=xmlCtxtGetDocument(_context);xmlFreeParserCtxt(_context);_context=NULL;xmlFreeDoc(doc);}
        _parsing=NO;_finished=YES;[self release];
    }
}
- (void)dealloc {[_data release];[_stream release];[_url release];[_parserError release];[_callbackException release];[_namespaceFrames release];[_externalEntities release];[_allowedExternalEntityURLs release];[_publicID release];[_systemID release];[super dealloc];}
@end
