/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
@interface SKProduct : NSObject
@property(nonatomic,readonly,copy) NSString *productIdentifier,*localizedTitle,*localizedDescription;
@property(nonatomic,readonly,copy) NSDecimalNumber *price;
@property(nonatomic,readonly,copy) NSLocale *priceLocale;
@property(nonatomic,readonly,getter=isDownloadable) BOOL downloadable;
@property(nonatomic,readonly,copy) NSArray *downloadContentLengths;
@property(nonatomic,readonly,copy) NSString *downloadContentVersion;
@end
