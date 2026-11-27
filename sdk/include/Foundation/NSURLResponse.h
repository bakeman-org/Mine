/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSURLRequest.h>
@interface NSURLResponse : NSObject <NSCopying>
- (instancetype)initWithURL:(NSURL *)url
                   MIMEType:(NSString *)type
      expectedContentLength:(NSInteger)length
           textEncodingName:(NSString *)encoding;
@property(readonly, copy) NSURL *URL;
@property(readonly, copy) NSString *MIMEType, *textEncodingName, *suggestedFilename;
@property(readonly) long long expectedContentLength;
@end
@interface NSHTTPURLResponse : NSURLResponse
- (instancetype)initWithURL:(NSURL *)url
                 statusCode:(NSInteger)status
                HTTPVersion:(NSString *)version
               headerFields:(NSDictionary *)fields;
@property(readonly) NSInteger statusCode;
@property(readonly, copy) NSDictionary *allHeaderFields;
- (NSString *)valueForHTTPHeaderField:(NSString *)field;
+ (NSString *)localizedStringForStatusCode:(NSInteger)code;
@end
