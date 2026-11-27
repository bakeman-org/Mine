/* SPDX-License-Identifier: MIT -- currently implemented read-only XML interfaces. */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSError.h>
@class NSXMLDocument;
typedef NSUInteger NSXMLNodeKind;
enum { NSXMLInvalidKind,NSXMLDocumentKind,NSXMLElementKind,NSXMLAttributeKind,NSXMLNamespaceKind,
    NSXMLProcessingInstructionKind,NSXMLCommentKind,NSXMLTextKind,NSXMLDTDKind,NSXMLEntityDeclarationKind,
    NSXMLAttributeDeclarationKind,NSXMLElementDeclarationKind,NSXMLNotationDeclarationKind };
typedef NSUInteger NSXMLNodeOptions;
enum { NSXMLNodeExpandEmptyElement=1UL<<1,NSXMLNodeCompactEmptyElement=1UL<<2,
    NSXMLDocumentTidyHTML=1UL<<9,NSXMLDocumentTidyXML=1UL<<10,NSXMLDocumentValidate=1UL<<13,
    NSXMLNodePrettyPrint=1UL<<17,NSXMLNodeLoadExternalEntitiesNever=1UL<<19,NSXMLNodePreserveEntities=1UL<<22,
    NSXMLNodePreserveCDATA=1UL<<24,NSXMLNodePreserveWhitespace=1UL<<25,NSXMLNodePreserveDTD=1UL<<26 };
FOUNDATION_EXPORT NSErrorDomain const NSXMLParserErrorDomain;
@interface NSXMLNode : NSObject
@property(readonly) NSXMLNodeKind kind;
@property(nonatomic,copy) NSString *name;
@property(readonly,copy) NSString *localName,*URI,*prefix,*stringValue,*XMLString;
@property(readonly) NSInteger lineNumber;
@property(readonly) NSUInteger childCount,index,level;
@property(readonly,retain) NSXMLNode *parent,*nextSibling,*previousSibling;
@property(readonly,retain) NSXMLDocument *rootDocument;
@property(readonly,copy) NSArray *children;
- (NSXMLNode *)childAtIndex:(NSUInteger)index;
- (NSString *)XMLStringWithOptions:(NSXMLNodeOptions)options;
- (NSArray *)nodesForXPath:(NSString *)expression error:(NSError **)error;
@end
