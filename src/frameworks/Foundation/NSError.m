/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSError.h>
#include <errno.h>
#include <stdio.h>
NSErrorDomain const NSCocoaErrorDomain = @"NSCocoaErrorDomain",
                    NSPOSIXErrorDomain = @"NSPOSIXErrorDomain",
                    NSOSStatusErrorDomain = @"NSOSStatusErrorDomain",
                    NSURLErrorDomain = @"NSURLErrorDomain";
NSString *const NSLocalizedDescriptionKey = @"NSLocalizedDescription",
                *const NSLocalizedFailureErrorKey = @"NSLocalizedFailure",
                *const NSLocalizedFailureReasonErrorKey = @"NSLocalizedFailureReason",
                *const NSLocalizedRecoverySuggestionErrorKey = @"NSLocalizedRecoverySuggestion",
                *const NSLocalizedRecoveryOptionsErrorKey = @"NSLocalizedRecoveryOptions",
                *const NSFilePathErrorKey = @"NSFilePath",
                *const NSUnderlyingErrorKey = @"NSUnderlyingError", *const NSMultipleUnderlyingErrorsKey = @"NSMultipleUnderlyingErrors", *const NSURLErrorKey = @"NSURL";
#include <mine/guest_identity.h>
NSErrorDomain const NSMachErrorDomain = @"NSMachErrorDomain";
NSString *const NSDebugDescriptionErrorKey = @"NSDebugDescription";
NSString *const NSHelpAnchorErrorKey = @"NSHelpAnchor", *const NSRecoveryAttempterErrorKey = @"NSRecoveryAttempter",
         *const NSStringEncodingErrorKey = @"NSStringEncodingErrorKey";
double NSFoundationVersionNumber;
__attribute__((constructor)) static void mineFoundationVersion(void) {
    // Both frameworks publish the version of the implemented compatibility profile.
    NSFoundationVersionNumber = mine_guest_identity_profile()->cf_version;
}
@implementation NSError {
    /* Swift ErrorObject's open-source NSError-compatible header reserves a
     * second CF runtime word after isa, then code/domain/userInfo. Preserve
     * that one shared layout for native Swift error boxes and Cocoa objects. */
    void *_reserved;
    NSInteger _code;
    NSString *_domain;
    NSDictionary *_userInfo;
}
@synthesize domain = _domain, code = _code, userInfo = _userInfo;
+ (instancetype)errorWithDomain:(NSString *)domain
                           code:(NSInteger)code
                       userInfo:(NSDictionary *)info {
    return [[[self alloc] initWithDomain:domain code:code userInfo:info] autorelease];
}
- (instancetype)initWithDomain:(NSString *)domain
                          code:(NSInteger)code
                      userInfo:(NSDictionary *)info {
    if (!domain) {
        [self release];
        mineRaise(NSInvalidArgumentException, @"NSError requires a domain");
    }
    if ((self = [super init])) {
        _domain = [domain copy];
        _code = code;
        _userInfo = [(info ?: @{}) copy];
    }
    return self;
}
- (NSString *)localizedDescription {
    NSString *given = self.userInfo[NSLocalizedDescriptionKey];
    if (given)
        return given;
    char suffix[80];
    snprintf(suffix, sizeof(suffix), " error %ld", self.code);
    return [self.domain stringByAppendingString:[NSString stringWithUTF8String:suffix]];
}
- (NSString *)localizedFailureReason {
    return self.userInfo[NSLocalizedFailureReasonErrorKey];
}
- (NSString *)localizedRecoverySuggestion {
    return self.userInfo[NSLocalizedRecoverySuggestionErrorKey];
}
- (NSArray *)localizedRecoveryOptions {
    return self.userInfo[NSLocalizedRecoveryOptionsErrorKey];
}
- (id)recoveryAttempter { return self.userInfo[NSRecoveryAttempterErrorKey]; }
- (NSString *)helpAnchor { return self.userInfo[NSHelpAnchorErrorKey]; }
- (NSString *)description {
    return self.localizedDescription;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (BOOL)isEqual:(id)other {
    return [other isKindOfClass:[NSError class]] && self.code == [other code] &&
           [self.domain isEqual:[other domain]] && [self.userInfo isEqual:[other userInfo]];
}
- (NSUInteger)hash {
    return self.domain.hash ^ (NSUInteger)self.code;
}
- (void)dealloc {
    [_domain release];
    [_userInfo release];
    [super dealloc];
}
@end
void mineFileError(NSError **error, NSString *path, int status, BOOL writing) {
    if (!error)
        return;
    NSInteger code = writing ? 512 : 256;
    if (status == ENOENT)
        code = writing ? 4 : 260;
    else if (status == EACCES || status == EPERM)
        code = writing ? 513 : 257;
    else if (status == EEXIST && writing)
        code = 516;
    else if (status == ENOSPC && writing)
        code = 640;
    else if (status == EROFS && writing)
        code = 642;
    NSError *cause = [NSError errorWithDomain:NSPOSIXErrorDomain code:status userInfo:nil];
    NSDictionary *info = path ? @{NSFilePathErrorKey : path, NSUnderlyingErrorKey : cause}
                              : @{NSUnderlyingErrorKey : cause};
    *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
}
