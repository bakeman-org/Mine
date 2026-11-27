/* SPDX-License-Identifier: MIT */
#pragma once
#import <StoreKit/SKRequest.h>
#import <StoreKit/SKProduct.h>
@class SKProductsRequest, SKProductsResponse;
@protocol SKProductsRequestDelegate <SKRequestDelegate>
- (void)productsRequest:(SKProductsRequest *)request didReceiveResponse:(SKProductsResponse *)response;
@end
@interface SKProductsRequest : SKRequest
- (instancetype)initWithProductIdentifiers:(NSSet<NSString *> *)identifiers;
@property(nonatomic,weak) id<SKProductsRequestDelegate> delegate;
@end
@interface SKProductsResponse : NSObject
@property(nonatomic,readonly,copy) NSArray<SKProduct *> *products;
@property(nonatomic,readonly,copy) NSArray<NSString *> *invalidProductIdentifiers;
@end
