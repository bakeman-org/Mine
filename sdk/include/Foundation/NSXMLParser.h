/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
#import <Foundation/NSSet.h>
@class NSInputStream, NSURL, NSXMLParser;
FOUNDATION_EXPORT NSErrorDomain const NSXMLParserErrorDomain;
typedef NSInteger NSXMLParserError;
enum {NSXMLParserInternalError=1,NSXMLParserOutOfMemoryError=2,NSXMLParserDocumentStartError=3,
    NSXMLParserEmptyDocumentError=4,NSXMLParserPrematureDocumentEndError=5,
    NSXMLParserInvalidHexCharacterRefError=6,NSXMLParserInvalidDecimalCharacterRefError=7,
    NSXMLParserInvalidCharacterRefError=8,NSXMLParserInvalidCharacterError=9,
    NSXMLParserUndeclaredEntityError=26,NSXMLParserEntityIsExternalError=29,
    NSXMLParserUnknownEncodingError=31,NSXMLParserEncodingNotSupportedError=32,
    NSXMLParserAttributeRedefinedError=42,NSXMLParserTagNameMismatchError=76,
    NSXMLParserNotWellBalancedError=85,NSXMLParserExtraContentError=86,
    NSXMLParserEntityRefLoopError=89,NSXMLParserDelegateAbortedParseError=512};
typedef NSUInteger NSXMLParserExternalEntityResolvingPolicy;
enum {NSXMLParserResolveExternalEntitiesNever,NSXMLParserResolveExternalEntitiesNoNetwork,
    NSXMLParserResolveExternalEntitiesSameOriginOnly,NSXMLParserResolveExternalEntitiesAlways};
@protocol NSXMLParserDelegate <NSObject>
@optional
- (void)parserDidStartDocument:(NSXMLParser *)parser;
- (void)parserDidEndDocument:(NSXMLParser *)parser;
- (void)parser:(NSXMLParser *)parser didStartElement:(NSString *)name namespaceURI:(NSString *)URI qualifiedName:(NSString *)qualifiedName attributes:(NSDictionary<NSString *,NSString *> *)attributes;
- (void)parser:(NSXMLParser *)parser didEndElement:(NSString *)name namespaceURI:(NSString *)URI qualifiedName:(NSString *)qualifiedName;
- (void)parser:(NSXMLParser *)parser didStartMappingPrefix:(NSString *)prefix toURI:(NSString *)URI;
- (void)parser:(NSXMLParser *)parser didEndMappingPrefix:(NSString *)prefix;
- (void)parser:(NSXMLParser *)parser foundCharacters:(NSString *)string;
- (void)parser:(NSXMLParser *)parser foundIgnorableWhitespace:(NSString *)string;
- (void)parser:(NSXMLParser *)parser foundProcessingInstructionWithTarget:(NSString *)target data:(NSString *)data;
- (void)parser:(NSXMLParser *)parser foundComment:(NSString *)comment;
- (void)parser:(NSXMLParser *)parser foundCDATA:(NSData *)CDATABlock;
- (void)parser:(NSXMLParser *)parser foundNotationDeclarationWithName:(NSString *)name publicID:(NSString *)publicID systemID:(NSString *)systemID;
- (void)parser:(NSXMLParser *)parser foundUnparsedEntityDeclarationWithName:(NSString *)name publicID:(NSString *)publicID systemID:(NSString *)systemID notationName:(NSString *)notationName;
- (void)parser:(NSXMLParser *)parser foundAttributeDeclarationWithName:(NSString *)attributeName forElement:(NSString *)elementName type:(NSString *)type defaultValue:(NSString *)defaultValue;
- (void)parser:(NSXMLParser *)parser foundElementDeclarationWithName:(NSString *)elementName model:(NSString *)model;
- (void)parser:(NSXMLParser *)parser foundInternalEntityDeclarationWithName:(NSString *)name value:(NSString *)value;
- (void)parser:(NSXMLParser *)parser foundExternalEntityDeclarationWithName:(NSString *)name publicID:(NSString *)publicID systemID:(NSString *)systemID;
- (NSData *)parser:(NSXMLParser *)parser resolveExternalEntityName:(NSString *)name systemID:(NSString *)systemID;
- (void)parser:(NSXMLParser *)parser parseErrorOccurred:(NSError *)parseError;
- (void)parser:(NSXMLParser *)parser validationErrorOccurred:(NSError *)validationError;
@end
@interface NSXMLParser : NSObject
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithStream:(NSInputStream *)stream;
@property(weak) id<NSXMLParserDelegate> delegate;
@property BOOL shouldProcessNamespaces,shouldReportNamespacePrefixes,shouldResolveExternalEntities;
@property NSXMLParserExternalEntityResolvingPolicy externalEntityResolvingPolicy;
@property(copy) NSSet<NSURL *> *allowedExternalEntityURLs;
@property(readonly,copy) NSError *parserError;
@property(readonly) NSInteger lineNumber,columnNumber;
@property(readonly,copy) NSString *publicID,*systemID;
- (BOOL)parse;
- (void)abortParsing;
@end
