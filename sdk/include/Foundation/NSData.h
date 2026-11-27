/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>
@class NSError, NSURL;
#if __has_feature(blocks)
typedef void (^NSDataDeallocator)(void *, NSInteger);
FOUNDATION_EXPORT NSDataDeallocator const NSDataDeallocatorVM, NSDataDeallocatorUnmap, NSDataDeallocatorFree;
#endif
typedef enum __attribute__((flag_enum,enum_extensibility(open),swift_name("NSData.ReadingOptions"))) NSDataReadingOptions : NSUInteger {
    NSDataReadingMappedIfSafe=1, NSDataReadingUncached=2, NSDataReadingMappedAlways=8
} NSDataReadingOptions;
typedef enum __attribute__((flag_enum,enum_extensibility(open),swift_name("NSData.WritingOptions"))) NSDataWritingOptions : NSUInteger {
    NSDataWritingAtomic=1, NSDataWritingWithoutOverwriting=2
} NSDataWritingOptions;
typedef enum __attribute__((flag_enum,enum_extensibility(open),swift_name("NSData.Base64EncodingOptions"))) NSDataBase64EncodingOptions : NSUInteger {
    NSDataBase64Encoding64CharacterLineLength=1, NSDataBase64Encoding76CharacterLineLength=2,
    NSDataBase64EncodingEndLineWithCarriageReturn=16, NSDataBase64EncodingEndLineWithLineFeed=32
} NSDataBase64EncodingOptions;
typedef enum __attribute__((flag_enum,enum_extensibility(open),swift_name("NSData.Base64DecodingOptions"))) NSDataBase64DecodingOptions : NSUInteger {
    NSDataBase64DecodingIgnoreUnknownCharacters=1
} NSDataBase64DecodingOptions;
typedef enum __attribute__((flag_enum,enum_extensibility(open),swift_name("NSData.SearchOptions"))) NSDataSearchOptions : NSUInteger {
    NSDataSearchBackwards=1, NSDataSearchAnchored=2
} NSDataSearchOptions;
@interface NSData : NSObject <NSCopying, NSMutableCopying>
+ (instancetype)data;
+ (instancetype)dataWithData:(NSData *)data;
+ (instancetype)dataWithBytes:(const void *)bytes length:(NSUInteger)n;
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)n;
+ (instancetype)dataWithBytesNoCopy:(void *)bytes length:(NSUInteger)n freeWhenDone:(BOOL)owned;
- (instancetype)initWithData:(NSData *)data;
- (instancetype)initWithBytes:(const void *)bytes length:(NSUInteger)n;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)n;
- (instancetype)initWithBytesNoCopy:(void *)bytes length:(NSUInteger)n freeWhenDone:(BOOL)owned;
#if __has_feature(blocks)
- (instancetype)initWithBytesNoCopy:(void *)bytes
                            length:(NSUInteger)n
                       deallocator:(void (^ _Nullable)(void *bytes, NSUInteger length))deallocator;
#endif
@property(readonly) const void *bytes;
@property(readonly) NSUInteger length;
- (void)getBytes:(void *)buffer;
- (void)getBytes:(void *)buffer length:(NSUInteger)n;
- (void)getBytes:(void *)buffer range:(NSRange)range;
- (NSData *)subdataWithRange:(NSRange)range;
- (BOOL)isEqualToData:(NSData *)other;
- (NSRange)rangeOfData:(NSData *)needle options:(NSDataSearchOptions)options range:(NSRange)range __attribute__((swift_name("range(of:options:in:)")));
+ (instancetype)dataWithContentsOfFile:(NSString *)path;
+ (instancetype)dataWithContentsOfFile:(NSString *)path
                               options:(NSDataReadingOptions)options
                                 error:(NSError **)error;
- (instancetype)initWithContentsOfFile:(NSString *)path;
- (instancetype)initWithContentsOfFile:(NSString *)path
                               options:(NSDataReadingOptions)options
                                 error:(NSError **)error;
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomic;
- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)options error:(NSError **)error;
- (instancetype)initWithBase64EncodedString:(NSString *)string
                                    options:(NSDataBase64DecodingOptions)options;
- (instancetype)initWithBase64EncodedData:(NSData *)data
                                  options:(NSDataBase64DecodingOptions)options;
- (NSString *)base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)options __attribute__((swift_name("base64EncodedString(options:)")));
- (NSData *)base64EncodedDataWithOptions:(NSDataBase64EncodingOptions)options __attribute__((swift_name("base64EncodedData(options:)")));
#if __has_feature(blocks)
- (void)enumerateByteRangesUsingBlock:(void (__attribute__((noescape)) ^)(const void * _Nonnull bytes, NSRange range, BOOL * _Nonnull stop))block __attribute__((swift_name("enumerateBytes(_:)")));
#endif
@end
@interface NSMutableData : NSData
+ (instancetype)dataWithLength:(NSUInteger)n;
+ (instancetype)dataWithCapacity:(NSUInteger)n;
- (instancetype)initWithLength:(NSUInteger)n;
- (instancetype)initWithCapacity:(NSUInteger)n;
@property NSUInteger length;
@property(readonly) void *mutableBytes;
- (void)appendData:(NSData *)data;
- (void)appendBytes:(const void *)bytes length:(NSUInteger)n;
- (void)increaseLengthBy:(NSUInteger)n;
- (void)resetBytesInRange:(NSRange)range;
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes;
- (void)replaceBytesInRange:(NSRange)range withBytes:(const void *)bytes length:(NSUInteger)n;
@end
@interface NSString (NSStringData)
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding;
- (NSData *)dataUsingEncoding:(NSStringEncoding)encoding allowLossyConversion:(BOOL)lossy;
- (instancetype)initWithData:(NSData *)data encoding:(NSStringEncoding)encoding;
@end
@class NSURL, NSError;
@interface NSData (NSDataURL)
+ (instancetype)dataWithContentsOfURL:(NSURL *)url;
+ (instancetype)dataWithContentsOfURL:(NSURL *)url
                              options:(NSDataReadingOptions)options
                                error:(NSError **)error;
- (instancetype)initWithContentsOfURL:(NSURL *)url;
- (instancetype)initWithContentsOfURL:(NSURL *)url
                              options:(NSDataReadingOptions)options
                                error:(NSError **)error;
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomic;
- (BOOL)writeToURL:(NSURL *)url options:(NSDataWritingOptions)options error:(NSError **)error;
@end
