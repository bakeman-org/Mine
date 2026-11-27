/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSCoder.h>
#import <Foundation/NSPropertyList.h>
FOUNDATION_EXPORT NSString *const NSKeyedArchiveRootObjectKey;
@interface NSKeyedUnarchiver : NSCoder
@property(readwrite) NSDecodingFailurePolicy decodingFailurePolicy;
+ (id)unarchiveObjectWithData:(NSData *)data;
+ (id)unarchiveObjectWithFile:(NSString *)path;
+ (id)unarchiveTopLevelObjectWithData:(NSData *)data error:(NSError **)error;
+ (id)unarchivedObjectOfClass:(Class)cls fromData:(NSData *)data error:(NSError **)error;
+ (id)unarchivedObjectOfClasses:(NSSet<Class> *)classes
                       fromData:(NSData *)data
                          error:(NSError **)error;
- (instancetype)initForReadingWithData:(NSData *)data;
- (instancetype)initForReadingFromData:(NSData *)data error:(NSError **)error;
@property BOOL requiresSecureCoding;
- (id)decodeTopLevelObjectForKey:(NSString *)key error:(NSError **)error;
- (id)decodeTopLevelObjectOfClass:(Class)cls forKey:(NSString *)key error:(NSError **)error;
- (id)decodeTopLevelObjectOfClasses:(NSSet<Class> *)classes forKey:(NSString *)key error:(NSError **)error;
- (void)finishDecoding;
+ (void)setClass:(Class)cls forClassName:(NSString *)name;
+ (Class)classForClassName:(NSString *)name;
- (void)setClass:(Class)cls forClassName:(NSString *)name;
- (Class)classForClassName:(NSString *)name;
@end

FOUNDATION_EXPORT NSExceptionName const NSInvalidArchiveOperationException;
@interface NSKeyedArchiver : NSCoder
+ (NSData *)archivedDataWithRootObject:(id)object;
+ (NSData *)archivedDataWithRootObject:(id)object requiringSecureCoding:(BOOL)secure error:(NSError **)error;
+ (BOOL)archiveRootObject:(id)object toFile:(NSString *)path;
- (instancetype)initForWritingWithMutableData:(NSMutableData *)data;
- (instancetype)initRequiringSecureCoding:(BOOL)secure;
@property BOOL requiresSecureCoding;
@property NSPropertyListFormat outputFormat;
@property(readonly,copy) NSData *encodedData;
- (void)finishEncoding;
- (void)setClassName:(NSString *)name forClass:(Class)cls;
- (NSString *)classNameForClass:(Class)cls;
+ (void)setClassName:(NSString *)name forClass:(Class)cls;
+ (NSString *)classNameForClass:(Class)cls;
@end
