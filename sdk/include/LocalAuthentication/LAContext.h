/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/Foundation.h>
typedef NSInteger LAPolicy, LAError, LABiometryType;
enum { LAPolicyDeviceOwnerAuthenticationWithBiometrics=1, LAPolicyDeviceOwnerAuthentication=2 };
enum { LABiometryTypeNone=0, LABiometryTypeTouchID=1, LABiometryTypeFaceID=2, LABiometryTypeOpticID=4 };
enum { LAErrorAuthenticationFailed=-1, LAErrorUserCancel=-2, LAErrorUserFallback=-3, LAErrorSystemCancel=-4,
       LAErrorPasscodeNotSet=-5, LAErrorBiometryNotAvailable=-6, LAErrorBiometryNotEnrolled=-7,
       LAErrorBiometryLockout=-8, LAErrorAppCancel=-9, LAErrorInvalidContext=-10, LAErrorNotInteractive=-1004 };
FOUNDATION_EXPORT NSErrorDomain const LAErrorDomain;
@interface LAContext : NSObject
@property(copy) NSString *localizedCancelTitle, *localizedFallbackTitle, *localizedReason;
@property BOOL interactionNotAllowed;
@property(readonly) LABiometryType biometryType;
- (BOOL)canEvaluatePolicy:(LAPolicy)policy error:(NSError **)error;
- (void)evaluatePolicy:(LAPolicy)policy localizedReason:(NSString *)reason reply:(void (^)(BOOL,NSError *))reply;
- (void)invalidate;
@end
