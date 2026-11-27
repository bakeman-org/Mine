/* SPDX-License-Identifier: MIT */
#import <StoreKit/StoreKit.h>

@implementation SKProduct
@end

@implementation SKPayment {
@protected
    NSString *_productIdentifier, *_applicationUsername;
    NSData *_requestData;
    NSInteger _quantity;
    BOOL _simulatesAskToBuyInSandbox;
}
@synthesize productIdentifier=_productIdentifier, applicationUsername=_applicationUsername, requestData=_requestData,
            quantity=_quantity, simulatesAskToBuyInSandbox=_simulatesAskToBuyInSandbox;
- (instancetype)init {
    if((self=[super init]))_quantity=1;
    return self;
}
+ (instancetype)paymentWithProduct:(SKProduct *)product {
    return [self paymentWithProductIdentifier:product.productIdentifier];
}
+ (instancetype)paymentWithProductIdentifier:(NSString *)identifier {
    if (![identifier isKindOfClass:NSString.class] || !identifier.length) return nil;
    SKPayment *payment=[[self alloc] init];
    payment->_productIdentifier=[identifier copy];
    return payment;
}
- (id)copyWithZone:(NSZone *)zone {
    if (![self isKindOfClass:SKMutablePayment.class]) return self;
    return [self mineCopyWithClass:SKPayment.class];
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [self mineCopyWithClass:SKMutablePayment.class]; }
- (id)mineCopyWithClass:(Class)kind {
    SKPayment *copy=[[kind alloc] init];
    copy->_productIdentifier=[_productIdentifier copy]; copy->_applicationUsername=[_applicationUsername copy];
    copy->_requestData=[_requestData copy]; copy->_quantity=_quantity; copy->_simulatesAskToBuyInSandbox=_simulatesAskToBuyInSandbox;
    return copy;
}
@end
@implementation SKMutablePayment
@dynamic productIdentifier,applicationUsername,requestData,quantity,simulatesAskToBuyInSandbox;
- (void)setProductIdentifier:(NSString *)value { _productIdentifier=[value copy]; }
- (void)setApplicationUsername:(NSString *)value { _applicationUsername=[value copy]; }
- (void)setRequestData:(NSData *)value { _requestData=[value copy]; }
- (void)setQuantity:(NSInteger)quantity { _quantity=quantity; }
- (void)setSimulatesAskToBuyInSandbox:(BOOL)value { _simulatesAskToBuyInSandbox=value; }
@end

@implementation SKProductsResponse
@end
@implementation SKProductsRequest {
    NSSet<NSString *> *_identifiers;
}
@dynamic delegate;
- (instancetype)initWithProductIdentifiers:(NSSet<NSString *> *)identifiers {
    if (![identifiers isKindOfClass:NSSet.class]) return nil;
    for (id value in identifiers) if (![value isKindOfClass:NSString.class]) return nil;
    if ((self=[super init])) _identifiers=[identifiers copy];
    return self;
}
- (NSString *)mineUnavailableReason { return @"The authenticated App Store product catalog is unavailable."; }
@end

static NSError *paymentError(SKErrorCode code,NSString *reason) {
    return [NSError errorWithDomain:SKErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:reason}];
}
@implementation SKPaymentTransaction
- (instancetype)initWithPayment:(SKPayment *)payment error:(NSError *)error {
    if ((self=[super init])) {
        _payment=[payment copy]; _error=error;
        _transactionState=SKPaymentTransactionStateFailed;
        _downloads=@[];
    }
    return self;
}
@end

@implementation SKPaymentQueue {
    NSMutableArray<SKPaymentTransaction *> *_pending;
    NSHashTable *_observers;
}
+ (SKPaymentQueue *)defaultQueue {
    static SKPaymentQueue *queue;
    @synchronized(SKPaymentQueue.class) { if(!queue) queue=[SKPaymentQueue new]; }
    return queue;
}
+ (BOOL)canMakePayments { return NO; }
- (instancetype)init {
    if ((self=[super init])) { _pending=[NSMutableArray new]; _observers=[NSHashTable weakObjectsHashTable]; }
    return self;
}
- (NSArray *)transactions { @synchronized(self){ return [_pending copy]; } }
- (NSArray *)transactionObservers { @synchronized(self){return _observers.allObjects;} }
- (void)addTransactionObserver:(id<SKPaymentTransactionObserver>)observer {
    if (!observer) return;
    @synchronized(self) {
        if ([_observers containsObject:observer]) return;
        [_observers addObject:observer];
        if (_pending.count) {
            NSArray *delivery = @[observer, [_pending copy]];
            [[NSRunLoop mainRunLoop] performSelector:@selector(mineDeliverSnapshot:) target:self
                                            argument:delivery order:0 modes:@[NSRunLoopCommonModes]];
        }
    }
}
- (void)removeTransactionObserver:(id<SKPaymentTransactionObserver>)observer {
    @synchronized(self) { [_observers removeObject:observer]; }
}
- (void)mineDeliverSnapshot:(NSArray *)delivery {
    id<SKPaymentTransactionObserver> observer = delivery.firstObject;
    NSMutableArray *remaining = [NSMutableArray array];
    @synchronized(self) {
        if (![_observers containsObject:observer]) return;
        for (SKPaymentTransaction *transaction in delivery.lastObject)
            if ([_pending indexOfObjectIdenticalTo:transaction] != NSNotFound) [remaining addObject:transaction];
    }
    if (remaining.count) [observer paymentQueue:self updatedTransactions:remaining];
}
- (void)addPayment:(SKPayment *)payment {
    if(![payment isKindOfClass:SKPayment.class])
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"A StoreKit payment is required." userInfo:nil];
    NSError *error = payment.productIdentifier.length && payment.quantity>0 && payment.quantity<=10 ?
        paymentError(SKErrorPaymentNotAllowed,@"The authenticated App Store payment service is unavailable.") :
        paymentError(SKErrorPaymentInvalid,@"Invalid product identifier or quantity.");
    SKPaymentTransaction *transaction=[[SKPaymentTransaction alloc] initWithPayment:payment error:error];
    [[NSRunLoop mainRunLoop] performSelector:@selector(mineAddTransaction:) target:self argument:transaction order:0 modes:@[NSRunLoopCommonModes]];
}
- (void)mineAddTransaction:(SKPaymentTransaction *)transaction {
    NSArray *observers;
    @synchronized(self){[_pending addObject:transaction];observers=_observers.allObjects;}
    for(id observer in observers)[observer paymentQueue:self updatedTransactions:@[transaction]];
}
- (void)finishTransaction:(SKPaymentTransaction *)transaction {
    @synchronized(self) {
        NSUInteger index=[_pending indexOfObjectIdenticalTo:transaction]; if(index==NSNotFound)return;
        [_pending removeObjectAtIndex:index];
    }
    [[NSRunLoop mainRunLoop] performSelector:@selector(mineRemoved:) target:self argument:transaction order:0 modes:@[NSRunLoopCommonModes]];
}
- (void)mineRemoved:(SKPaymentTransaction *)transaction {
    for(id o in self.transactionObservers)if([o respondsToSelector:@selector(paymentQueue:removedTransactions:)])
        [o paymentQueue:self removedTransactions:@[transaction]];
}
- (void)restoreCompletedTransactions { [self restoreCompletedTransactionsWithApplicationUsername:nil]; }
- (void)restoreCompletedTransactionsWithApplicationUsername:(NSString *)username {
    [[NSRunLoop mainRunLoop] performSelector:@selector(mineRestoreFailed:) target:self argument:nil order:0 modes:@[NSRunLoopCommonModes]];
}
- (void)mineRestoreFailed:(id)unused {
    NSError *error=paymentError(SKErrorPaymentNotAllowed,@"The authenticated App Store purchase history is unavailable.");
    for(id o in self.transactionObservers)if([o respondsToSelector:@selector(paymentQueue:restoreCompletedTransactionsFailedWithError:)])
        [o paymentQueue:self restoreCompletedTransactionsFailedWithError:error];
}
@end
