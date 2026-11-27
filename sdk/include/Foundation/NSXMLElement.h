/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSXMLNode.h>
@interface NSXMLElement : NSXMLNode
@property(readonly,copy) NSArray *attributes;
- (NSXMLNode *)attributeForName:(NSString *)name;
- (NSArray *)elementsForName:(NSString *)name;
@end
