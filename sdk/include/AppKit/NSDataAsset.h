/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
typedef NSString *NSDataAssetName;
@interface NSDataAsset : NSObject <NSCopying>
- (instancetype)initWithName:(NSDataAssetName)name;
- (instancetype)initWithName:(NSDataAssetName)name bundle:(NSBundle *)bundle;
@property(readonly,copy) NSDataAssetName name;
@property(readonly,copy) NSData *data;
@property(readonly,copy) NSString *typeIdentifier;
@end
