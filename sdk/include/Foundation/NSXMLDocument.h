/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSXMLElement.h>
#import <Foundation/NSData.h>
#import <Foundation/NSURL.h>
@class NSXMLDTD;
@interface NSXMLDocument : NSXMLNode
- (instancetype)initWithRootElement:(NSXMLElement *)root;
- (instancetype)initWithData:(NSData *)data options:(NSXMLNodeOptions)options error:(NSError **)error;
- (instancetype)initWithXMLString:(NSString *)string options:(NSXMLNodeOptions)options error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)url options:(NSXMLNodeOptions)options error:(NSError **)error;
@property(readonly,retain) NSXMLElement *rootElement;
@property(nonatomic,retain) NSXMLDTD *DTD;
@property(nonatomic,copy) NSString *version,*characterEncoding;
@property(readonly,copy) NSData *XMLData;
- (NSData *)XMLDataWithOptions:(NSXMLNodeOptions)options;
- (BOOL)validateAndReturnError:(NSError **)error;
@end
