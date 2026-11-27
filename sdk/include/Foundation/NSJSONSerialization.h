/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSData.h>
#import <Foundation/NSError.h>
@class NSInputStream,NSOutputStream;
typedef NSUInteger NSJSONReadingOptions, NSJSONWritingOptions;
enum {
    NSJSONReadingMutableContainers = 1,
    NSJSONReadingMutableLeaves = 2,
    NSJSONReadingAllowFragments = 4,
    NSJSONReadingFragmentsAllowed = 4,
    NSJSONWritingPrettyPrinted = 1,
    NSJSONWritingSortedKeys = 2,
    NSJSONWritingFragmentsAllowed = 4,
    NSJSONWritingWithoutEscapingSlashes = 8
};
@interface NSJSONSerialization : NSObject
+ (NSInteger)writeJSONObject:(id)object toStream:(NSOutputStream *)stream options:(NSJSONWritingOptions)options error:(NSError **)error;
+ (id)JSONObjectWithStream:(NSInputStream *)stream options:(NSJSONReadingOptions)options error:(NSError **)error;
+ (BOOL)isValidJSONObject:(id)object;
+ (id)JSONObjectWithData:(NSData *)data
                 options:(NSJSONReadingOptions)options
                   error:(NSError **)error;
+ (NSData *)dataWithJSONObject:(id)object
                       options:(NSJSONWritingOptions)options
                         error:(NSError **)error;
@end
