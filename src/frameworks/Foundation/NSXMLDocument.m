/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#include <mine/xml_abi.h>
NSErrorDomain const NSXMLParserErrorDomain=@"NSXMLParserErrorDomain";
static void xmlError(NSError **error,struct mine_xml_error e) {
    if(error)*error=[NSError errorWithDomain:NSXMLParserErrorDomain code:e.code userInfo:@{
        NSLocalizedDescriptionKey:[NSString stringWithUTF8String:e.message],
        @"NSXMLParserErrorLineNumber":@(e.line),@"NSXMLParserErrorColumn":@(e.column)}];
}
@interface MineXMLWeakNode : NSObject
@property(nonatomic,weak) NSXMLNode *node;
@end
@implementation MineXMLWeakNode
@end
@interface MineXMLStorage : NSObject {
@public uintptr_t document;
@public uintptr_t standaloneDTD;
@public NSMutableDictionary *wrappers;
@public NSMutableArray *detachedDTDs;
}
@end
@implementation MineXMLStorage
- (instancetype)init { if((self=[super init]))wrappers=[NSMutableDictionary new];return self; }
- (void)dealloc {
    if(standaloneDTD)mine_xml_destroy_dtd(standaloneDTD);
    for(NSNumber *node in detachedDTDs)mine_xml_destroy_dtd((uintptr_t)node.unsignedLongLongValue);
    if(document)mine_xml_destroy(document);
    [detachedDTDs release];[wrappers release];[super dealloc];
}
@end
@interface NSXMLNode () {
@protected MineXMLStorage *_storage;
@protected uintptr_t _node;
}
- (instancetype)mineInitWithStorage:(MineXMLStorage *)storage node:(uintptr_t)node;
- (void)mineSetText:(NSString *)string field:(int32_t)field;
- (uintptr_t)mineNativeNode;
@end
static NSXMLNode *wrap(MineXMLStorage *storage,uintptr_t node) {
    if(!node)return nil;
    @synchronized(storage){
        NSNumber *key=@(node);MineXMLWeakNode *entry=storage->wrappers[key];
        NSXMLNode *existing=entry.node;if(existing)return existing;
        struct mine_xml_info info;mine_xml_info(node,&info);
        Class cls=info.kind==NSXMLDocumentKind ? NSXMLDocument.class : info.kind==NSXMLElementKind ?
            NSXMLElement.class : info.kind==NSXMLDTDKind ? NSXMLDTD.class : NSXMLNode.class;
        NSXMLNode *value=[[[cls alloc] mineInitWithStorage:storage node:node] autorelease];
        return value;
    }
}
@implementation NSXMLNode
- (instancetype)mineInitWithStorage:(MineXMLStorage *)storage node:(uintptr_t)node {
    if((self=[super init])){
        _storage=[storage retain];_node=node;
        MineXMLWeakNode *entry=[[[MineXMLWeakNode alloc] init] autorelease];entry.node=self;
        @synchronized(storage){storage->wrappers[@(node)]=entry;}
    }return self;
}
- (struct mine_xml_info)mineInfo { struct mine_xml_info info;mine_xml_info(_node,&info);return info; }
- (uintptr_t)mineNativeNode { return _node; }
- (NSString *)mineText:(int32_t)field {
    size_t length=mine_xml_text(_node,field,NULL,0);
    if(!length && (field==MINE_XML_URI || field==MINE_XML_NAME || field==MINE_XML_LOCAL_NAME || field>=MINE_XML_VERSION))return nil;
    NSMutableData *data=[NSMutableData dataWithLength:length+1];mine_xml_text(_node,field,data.mutableBytes,data.length);
    return [NSString stringWithUTF8String:data.bytes];
}
- (void)mineSetText:(NSString *)string field:(int32_t)field {
    @synchronized(_storage) {
        if (mine_xml_set_text(_node,field,string.UTF8String)) mineRaise(NSInvalidArgumentException,@"Invalid XML node property");
    }
}
- (NSArray *)mineQuery:(int32_t)query value:(NSString *)value error:(NSError **)error {
    if(error)*error=nil;struct mine_xml_error issue={};
    intptr_t count=mine_xml_nodes(_storage->document,_node,query,value.UTF8String,NULL,0,&issue);
    if(count<0){xmlError(error,issue);return nil;}
    NSMutableData *ids=[NSMutableData dataWithLength:sizeof(uintptr_t)*count];
    if(mine_xml_nodes(_storage->document,_node,query,value.UTF8String,ids.mutableBytes,count,&issue)<0){xmlError(error,issue);return nil;}
    NSMutableArray *result=[NSMutableArray array];uintptr_t *p=ids.mutableBytes;
    for(intptr_t n=0;n<count;++n)[result addObject:wrap(_storage,p[n])];
    return [[result copy] autorelease];
}
- (NSXMLNodeKind)kind { return [self mineInfo].kind; }
- (NSString *)name { return [self mineText:MINE_XML_NAME]; }
- (void)setName:(NSString *)name { [self mineSetText:name field:MINE_XML_NAME]; }
- (NSString *)localName { return [self mineText:MINE_XML_LOCAL_NAME]; }
- (NSString *)URI { return [self mineText:MINE_XML_URI]; }
- (NSString *)prefix { return [self mineText:MINE_XML_PREFIX]; }
- (NSString *)stringValue { return [self mineText:MINE_XML_VALUE]; }
- (NSString *)XMLString { return [self mineText:MINE_XML_MARKUP]; }
- (NSString *)XMLStringWithOptions:(NSXMLNodeOptions)options {
    if (!options && self.kind!=NSXMLDocumentKind) return self.XMLString;
    @synchronized(_storage) {
        size_t length=mine_xml_serialize(_node,(int32_t)options,NULL,0);
        if (!length) return self.kind==NSXMLDocumentKind ? @"" : self.XMLString;
        NSMutableData *data=[NSMutableData dataWithLength:length+1];
        mine_xml_serialize(_node,(int32_t)options,data.mutableBytes,data.length);
        return [[[NSString alloc] initWithBytes:data.bytes length:length encoding:NSUTF8StringEncoding] autorelease];
    }
}
- (NSInteger)lineNumber { return [self mineInfo].line; }
- (NSXMLNode *)parent { return wrap(_storage,[self mineInfo].parent); }
- (NSXMLNode *)nextSibling { return wrap(_storage,[self mineInfo].next); }
- (NSXMLNode *)previousSibling { return wrap(_storage,[self mineInfo].previous); }
- (NSArray *)children { return [self mineQuery:MINE_XML_CHILDREN value:nil error:NULL] ?: @[]; }
- (NSUInteger)childCount { return self.children.count; }
- (NSXMLNode *)childAtIndex:(NSUInteger)index { return [self.children objectAtIndex:index]; }
- (NSUInteger)index { return [self.parent.children indexOfObjectIdenticalTo:self]; }
- (NSUInteger)level { NSUInteger n=0;for(NSXMLNode *p=self.parent;p;p=p.parent)++n;return n; }
- (NSXMLDocument *)rootDocument { return _storage ? (id)wrap(_storage,_storage->document) : nil; }
- (NSArray *)nodesForXPath:(NSString *)expression error:(NSError **)error {
    if(!expression)mineRaise(NSInvalidArgumentException,@"Missing XPath expression");
    return [self mineQuery:MINE_XML_XPATH value:expression error:error];
}
- (void)dealloc { [_storage release];[super dealloc]; }
@end
@implementation NSXMLElement
- (NSArray *)attributes { return [self mineQuery:MINE_XML_ATTRIBUTES value:nil error:NULL]; }
- (NSXMLNode *)attributeForName:(NSString *)name {
    for(NSXMLNode *attribute in self.attributes)if([attribute.name isEqual:name])return attribute;return nil;
}
- (NSArray *)elementsForName:(NSString *)name { return [self mineQuery:MINE_XML_ELEMENTS value:name error:NULL]; }
@end
@implementation NSXMLDocument
- (instancetype)init { return [self initWithRootElement:nil]; }
- (instancetype)initWithRootElement:(NSXMLElement *)root {
    uintptr_t doc=mine_xml_create_document(root.mineNativeNode);
    if(!doc){[self release];return nil;}
    MineXMLStorage *storage=[MineXMLStorage new];storage->document=doc;
    self=[self mineInitWithStorage:storage node:doc];[storage release];return self;
}
- (instancetype)initWithData:(NSData *)data options:(NSXMLNodeOptions)options error:(NSError **)error {
    if(error)*error=nil;struct mine_xml_error issue={};
    uintptr_t doc=mine_xml_parse(data.bytes,data.length,options,&issue);
    if(!doc){xmlError(error,issue);[self release];return nil;}
    MineXMLStorage *storage=[MineXMLStorage new];storage->document=doc;
    self=[self mineInitWithStorage:storage node:doc];[storage release];return self;
}
- (instancetype)initWithXMLString:(NSString *)string options:(NSXMLNodeOptions)options error:(NSError **)error {
    return [self initWithData:[string dataUsingEncoding:NSUTF8StringEncoding] options:(options | MINE_XML_INPUT_UTF8) error:error];
}
- (instancetype)initWithContentsOfURL:(NSURL *)url options:(NSXMLNodeOptions)options error:(NSError **)error {
    NSData *data=[NSData dataWithContentsOfURL:url options:0 error:error];
    if(!data){[self release];return nil;}return [self initWithData:data options:options error:error];
}
- (NSXMLElement *)rootElement { return (id)wrap(_storage,mine_xml_root(_storage->document)); }
- (NSXMLDTD *)DTD { return (id)wrap(_storage,mine_xml_dtd(_storage->document)); }
- (void)setDTD:(NSXMLDTD *)dtd {
    if(dtd && ![dtd isKindOfClass:NSXMLDTD.class])mineRaise(NSInvalidArgumentException,@"An XML DTD is required");
    @synchronized(_storage) {
        uintptr_t detached=0;
        if(mine_xml_set_dtd(_storage->document,dtd.mineNativeNode,&detached))
            mineRaise(NSInternalInconsistencyException,@"Could not set XML document type");
        if(detached) {
            if(!_storage->detachedDTDs)_storage->detachedDTDs=[NSMutableArray new];
            [_storage->detachedDTDs addObject:@(detached)];
        }
    }
}
- (NSString *)version { return [self mineText:MINE_XML_VERSION]; }
- (void)setVersion:(NSString *)version { [self mineSetText:version field:MINE_XML_VERSION]; }
- (NSString *)characterEncoding { return [self mineText:MINE_XML_ENCODING]; }
- (void)setCharacterEncoding:(NSString *)encoding { [self mineSetText:encoding field:MINE_XML_ENCODING]; }
- (NSString *)XMLString { return [self XMLStringWithOptions:0]; }
- (NSData *)XMLData { return [self XMLDataWithOptions:0]; }
- (NSData *)XMLDataWithOptions:(NSXMLNodeOptions)options {
    @synchronized(_storage) {
        void *bytes=NULL;size_t length=0;
        if(mine_xml_serialize_data(_storage->document,(int32_t)options,&bytes,&length))return nil;
        return [NSData dataWithBytesNoCopy:bytes length:length freeWhenDone:YES];
    }
}
- (BOOL)validateAndReturnError:(NSError **)error {
    if(error)*error=nil;
    struct mine_xml_error issue={};
    @synchronized(_storage) {
        if(mine_xml_validate(_storage->document,&issue))return YES;
    }
    xmlError(error,issue);return NO;
}
@end
@implementation NSXMLDTD
- (instancetype)init { return [self initWithData:nil options:0 error:NULL]; }
- (instancetype)initWithData:(NSData *)data options:(NSXMLNodeOptions)options error:(NSError **)error {
    if(error)*error=nil;
    struct mine_xml_error issue={};
    const char empty=0;
    uintptr_t node=mine_xml_create_dtd(data ? data.bytes ?: &empty : NULL,data.length,options,&issue);
    if(!node){xmlError(error,issue);[self release];return nil;}
    MineXMLStorage *storage=[MineXMLStorage new];storage->standaloneDTD=node;
    self=[self mineInitWithStorage:storage node:node];[storage release];return self;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url options:(NSXMLNodeOptions)options error:(NSError **)error {
    NSData *data=[NSData dataWithContentsOfURL:url options:0 error:error];
    if(!data){[self release];return nil;}
    return [self initWithData:data options:options error:error];
}
- (NSString *)publicID { return [self mineText:MINE_XML_PUBLIC_ID]; }
- (void)setPublicID:(NSString *)value { [self mineSetText:value field:MINE_XML_PUBLIC_ID]; }
- (NSString *)systemID { return [self mineText:MINE_XML_SYSTEM_ID]; }
- (void)setSystemID:(NSString *)value { [self mineSetText:value field:MINE_XML_SYSTEM_ID]; }
@end
