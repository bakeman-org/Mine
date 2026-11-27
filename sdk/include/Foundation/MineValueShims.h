/* SPDX-License-Identifier: MIT -- real existing unarchiver/error operation. */
#pragma once
#import <Foundation/Foundation.h>
static inline id _Nullable MineUnarchiveTopLevel(Class _Nonnull archiveClass,
        NSData * _Nonnull data, NSError * _Nullable * _Nullable error) {
    return [archiveClass unarchiveTopLevelObjectWithData:data error:error];
}
static inline id _Nullable MineUnarchivedObjectOfClass(Class _Nonnull archiveClass,
        Class _Nonnull cls, NSData * _Nonnull data, NSError * _Nullable * _Nullable error) {
    return [archiveClass unarchivedObjectOfClass:cls fromData:data error:error];
}
static inline id _Nullable MineUnarchivedObjectOfClasses(Class _Nonnull archiveClass,
        NSSet * _Nonnull classes, NSData * _Nonnull data, NSError * _Nullable * _Nullable error) {
    return [archiveClass unarchivedObjectOfClasses:classes fromData:data error:error];
}
static inline id _Nullable MineDecodeObjectOfClass(NSCoder * _Nonnull coder, Class _Nonnull cls,
        NSString * _Nonnull key) {
    return [coder decodeObjectOfClass:cls forKey:key];
}
static inline id _Nullable MineDecodeObjectOfClasses(NSCoder * _Nonnull coder, NSSet * _Nullable classes,
        NSString * _Nonnull key) {
    return [coder decodeObjectOfClasses:classes forKey:key];
}
static inline NSString * _Nonnull MineReplaceOccurrences(NSString * _Nonnull string,
        NSString * _Nonnull search, NSString * _Nonnull replacement,
        NSStringCompareOptions options, NSRange range) {
    return [string stringByReplacingOccurrencesOfString:search withString:replacement options:options range:range];
}
static inline NSString * _Nullable MineScanCharacters(NSScanner * _Nonnull scanner,
                                                       NSCharacterSet * _Nonnull set) {
    NSString *result=nil;
    return [scanner scanCharactersFromSet:set intoString:&result] ? result : nil;
}
