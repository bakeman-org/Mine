/* SPDX-License-Identifier: MIT */
#pragma once
#import <StoreKit/SKPayment.h>
typedef NSInteger SKPaymentTransactionState;
enum { SKPaymentTransactionStatePurchasing,SKPaymentTransactionStatePurchased,SKPaymentTransactionStateFailed,SKPaymentTransactionStateRestored,SKPaymentTransactionStateDeferred };
@interface SKPaymentTransaction : NSObject
@property(nonatomic,readonly) SKPaymentTransactionState transactionState;
@property(nonatomic,readonly,retain) SKPayment *payment;
@property(nonatomic,readonly,retain) NSError *error;
@property(nonatomic,readonly,copy) NSString *transactionIdentifier;
@property(nonatomic,readonly,copy) NSDate *transactionDate;
@property(nonatomic,readonly,retain) SKPaymentTransaction *originalTransaction;
@property(nonatomic,readonly,copy) NSArray *downloads;
@end
