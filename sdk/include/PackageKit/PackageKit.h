/* SPDX-License-Identifier: MIT -- PackageKit's read-only receipt surface. */
#pragma once
#import <Foundation/Foundation.h>

@interface PKReceipt : NSObject
- (instancetype)init __attribute__((unavailable("use receiptsOnVolumeAtPath:")));
+ (NSArray<PKReceipt *> *)receiptsOnVolumeAtPath:(NSString *)volumePath;
@property(nonatomic, readonly, copy) NSString *packageIdentifier;
@property(nonatomic, readonly, copy) NSString *packageVersion;
@property(nonatomic, readonly, copy) NSDate *installDate;
@property(nonatomic, readonly, copy) NSString *installProcessName;
@property(nonatomic, readonly, copy) NSString *installPrefixPath;
@property(nonatomic, readonly, copy) NSArray<NSString *> *receiptStoragePaths;
@end
