/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSString.h>
#import <Foundation/NSArray.h>
@class NSDictionary, NSNumber;
typedef NSString *NSExceptionName;
FOUNDATION_EXPORT NSExceptionName const NSInvalidArgumentException;
FOUNDATION_EXPORT NSExceptionName const NSRangeException;
FOUNDATION_EXPORT NSExceptionName const NSInternalInconsistencyException;
FOUNDATION_EXPORT NSExceptionName const NSGenericException;
FOUNDATION_EXPORT NSExceptionName const NSParseErrorException;
FOUNDATION_EXPORT NSExceptionName const NSMallocException;
@interface NSException : NSObject <NSCopying>
@property(readonly, copy) NSExceptionName name;
@property(readonly, copy) NSString *reason;
@property(readonly, copy) NSDictionary *userInfo;
@property(readonly, copy) NSArray<NSString *> *callStackSymbols;
@property(readonly, copy) NSArray<NSNumber *> *callStackReturnAddresses;
+ (instancetype)exceptionWithName:(NSExceptionName)name
                           reason:(NSString *)reason
                         userInfo:(NSDictionary *)info;
+ (void)raise:(NSExceptionName)name format:(NSString *)format, ... __attribute__((noreturn));
+ (void)raise:(NSExceptionName)name format:(NSString *)format arguments:(va_list)arguments __attribute__((noreturn));
- (instancetype)initWithName:(NSExceptionName)name
                      reason:(NSString *)reason
                    userInfo:(NSDictionary *)info;
- (void)raise __attribute__((noreturn));
@end
FOUNDATION_EXPORT NSString *const NSAssertionHandlerKey;
@interface NSAssertionHandler : NSObject
+ (NSAssertionHandler *)currentHandler;
- (void)handleFailureInMethod:(SEL)selector object:(id)object file:(NSString *)file
                  lineNumber:(NSInteger)line description:(NSString *)format, ...;
- (void)handleFailureInFunction:(NSString *)function file:(NSString *)file
                    lineNumber:(NSInteger)line description:(NSString *)format, ...;
@end

typedef void NSUncaughtExceptionHandler(NSException *exception);
FOUNDATION_EXPORT NSUncaughtExceptionHandler *NSGetUncaughtExceptionHandler(void);
FOUNDATION_EXPORT void NSSetUncaughtExceptionHandler(NSUncaughtExceptionHandler *handler);
