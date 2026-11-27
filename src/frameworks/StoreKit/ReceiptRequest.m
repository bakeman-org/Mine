/* SPDX-License-Identifier: MIT */
#import <StoreKit/SKReceiptRefreshRequest.h>
#include <errno.h>

NSString *const SKErrorDomain = @"SKErrorDomain";

typedef enum {
    RequestIdle,
    RequestPending,
    RequestFinished,
    RequestCancelled,
} RequestState;

@implementation SKRequest {
    RequestState _state;
}

- (void)start {
    @synchronized (self) {
        if (_state != RequestIdle) return;
        _state = RequestPending;
        [[NSRunLoop mainRunLoop] performSelector:@selector(mineCompleteUnavailable:)
            target:self argument:nil order:0 modes:@[NSRunLoopCommonModes]];
    }
}

- (void)cancel {
    @synchronized (self) {
        if (_state != RequestPending) return;
        _state = RequestCancelled;
    }
    [[NSRunLoop mainRunLoop] cancelPerformSelector:@selector(mineCompleteUnavailable:) target:self argument:nil];
}

- (NSString *)mineUnavailableReason { return @"The authenticated App Store service is unavailable."; }

- (void)mineCompleteUnavailable:(id)unused {
    (void)unused;
    @synchronized (self) {
        if (_state != RequestPending) return;
        _state = RequestFinished;
    }
    id<SKRequestDelegate> delegate = self.delegate;
    if (![delegate respondsToSelector:@selector(request:didFailWithError:)]) return;

    NSError *service = [NSError errorWithDomain:NSPOSIXErrorDomain code:ENOSYS userInfo:nil];
    NSError *error = [NSError errorWithDomain:SKErrorDomain code:SKErrorUnknown
        userInfo:@{NSLocalizedDescriptionKey: [self mineUnavailableReason],
                   NSUnderlyingErrorKey: service}];
    [delegate request:self didFailWithError:error];
}
@end

@implementation SKReceiptRefreshRequest
- (NSString *)mineUnavailableReason { return @"The authenticated App Store receipt service is unavailable."; }

- (instancetype)init {
    return [self initWithReceiptProperties:nil];
}

- (instancetype)initWithReceiptProperties:(NSDictionary<NSString *, id> *)properties {
    if ((self = [super init])) _receiptProperties = [properties copy];
    return self;
}
@end
