/* SPDX-License-Identifier: MIT */
#pragma once
#import <StoreKit/SKPaymentTransaction.h>
@class SKPaymentQueue;
@protocol SKPaymentTransactionObserver <NSObject>
- (void)paymentQueue:(SKPaymentQueue *)queue updatedTransactions:(NSArray<SKPaymentTransaction *> *)transactions;
@optional
- (void)paymentQueue:(SKPaymentQueue *)queue removedTransactions:(NSArray<SKPaymentTransaction *> *)transactions;
- (void)paymentQueue:(SKPaymentQueue *)queue restoreCompletedTransactionsFailedWithError:(NSError *)error;
- (void)paymentQueueRestoreCompletedTransactionsFinished:(SKPaymentQueue *)queue;
@end
@interface SKPaymentQueue : NSObject
+ (SKPaymentQueue *)defaultQueue;
+ (BOOL)canMakePayments;
@property(nonatomic,readonly,copy) NSArray<SKPaymentTransaction *> *transactions;
@property(nonatomic,readonly,copy) NSArray<id<SKPaymentTransactionObserver>> *transactionObservers;
- (void)addTransactionObserver:(id<SKPaymentTransactionObserver>)observer;
- (void)removeTransactionObserver:(id<SKPaymentTransactionObserver>)observer;
- (void)addPayment:(SKPayment *)payment;
- (void)finishTransaction:(SKPaymentTransaction *)transaction;
- (void)restoreCompletedTransactions;
- (void)restoreCompletedTransactionsWithApplicationUsername:(NSString *)username;
@end
