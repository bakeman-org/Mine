/* SPDX-License-Identifier: MIT */
#import <LocalAuthentication/LAContext.h>
#include <dispatch/dispatch.h>
#include <mine/local_auth.h>

NSErrorDomain const LAErrorDomain=@"com.apple.LocalAuthentication";
static NSError *authError(int status) {
    return status ? [NSError errorWithDomain:LAErrorDomain code:status userInfo:nil] : nil;
}
@implementation LAContext { uint32_t _handle; }
- (instancetype)init {
    if ((self=[super init])) _handle=mine_auth_context();
    return self;
}
- (void)invalidate {
    @synchronized(self) {
        if (_handle) mine_auth_invalidate(_handle);
        _handle=0;
    }
}
- (void)dealloc {
    [self invalidate];
    [_localizedCancelTitle release]; [_localizedFallbackTitle release]; [_localizedReason release];
    [super dealloc];
}
- (LABiometryType)biometryType { return LABiometryTypeNone; }
- (BOOL)canEvaluatePolicy:(LAPolicy)policy error:(NSError **)error {
    uint32_t handle;
    @synchronized(self) { handle=_handle; }
    int status=mine_auth_check(handle,(int)policy);
    if (error) *error=authError(status);
    return status==0;
}
- (void)evaluatePolicy:(LAPolicy)policy localizedReason:(NSString *)reason reply:(void (^)(BOOL,NSError *))reply {
    if (!reply) return;
    NSString *message=[reason copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT,0),^{
        @autoreleasepool {
            uint32_t handle;
            @synchronized(self) { handle=self->_handle; }
            int status=handle ? (self.interactionNotAllowed ? LAErrorNotInteractive :
                mine_auth_evaluate(handle,(int)policy,message.UTF8String)) : LAErrorInvalidContext;
            reply(status==0,authError(status));
        }
    });
    [message release];
}
@end
