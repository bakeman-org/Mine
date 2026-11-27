/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCoder.h>

@interface NSUnarchiver : NSCoder
- (instancetype)initForReadingWithData:(NSData *)data;
+ (id)unarchiveObjectWithData:(NSData *)data;
+ (id)unarchiveObjectWithFile:(NSString *)path;
+ (void)decodeClassName:(NSString *)archiveName asClassName:(NSString *)className;
+ (NSString *)classNameDecodedForArchiveClassName:(NSString *)archiveName;
- (void)decodeClassName:(NSString *)archiveName asClassName:(NSString *)className;
- (NSString *)classNameDecodedForArchiveClassName:(NSString *)archiveName;
- (void)replaceObject:(id)object withObject:(id)replacement;
@property(readonly, getter=isAtEnd) BOOL atEnd;
@property(readonly) unsigned int systemVersion;
@property NSZone *objectZone;
@end
