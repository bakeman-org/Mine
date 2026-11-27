/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSXMLNode.h>
@class NSData,NSURL;
@interface NSXMLDTD : NSXMLNode
- (instancetype)initWithData:(NSData *)data options:(NSXMLNodeOptions)options error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)url options:(NSXMLNodeOptions)options error:(NSError **)error;
@property(nonatomic,copy) NSString *publicID,*systemID;
@end
