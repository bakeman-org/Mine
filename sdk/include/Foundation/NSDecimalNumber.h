/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSDecimal.h>
#import <Foundation/NSException.h>
#import <Foundation/NSNumber.h>
@class NSDecimalNumber, NSCoder;
FOUNDATION_EXPORT NSExceptionName const NSDecimalNumberExactnessException,
    NSDecimalNumberOverflowException, NSDecimalNumberUnderflowException,
    NSDecimalNumberDivideByZeroException;
@protocol NSDecimalNumberBehaviors
- (NSRoundingMode)roundingMode;
- (short)scale;
- (NSDecimalNumber *)exceptionDuringOperation:(SEL)operation
                                        error:(NSCalculationError)error
                                  leftOperand:(NSDecimalNumber *)left
                                 rightOperand:(NSDecimalNumber *)right;
@end
@interface NSDecimalNumberHandler : NSObject <NSDecimalNumberBehaviors>
+ (NSDecimalNumberHandler *)defaultDecimalNumberHandler;
+ (instancetype)decimalNumberHandlerWithRoundingMode:(NSRoundingMode)mode
                                               scale:(short)scale
                                    raiseOnExactness:(BOOL)exact
                                     raiseOnOverflow:(BOOL)over
                                    raiseOnUnderflow:(BOOL)under
                                 raiseOnDivideByZero:(BOOL)zero;
- (instancetype)initWithRoundingMode:(NSRoundingMode)mode
                               scale:(short)scale
                    raiseOnExactness:(BOOL)exact
                     raiseOnOverflow:(BOOL)over
                    raiseOnUnderflow:(BOOL)under
                 raiseOnDivideByZero:(BOOL)zero;
@end
@interface NSDecimalNumber : NSNumber
+ (BOOL)supportsSecureCoding;
- (instancetype)initWithCoder:(NSCoder *)coder;
+ (NSDecimalNumber *)zero;
+ (NSDecimalNumber *)one;
+ (NSDecimalNumber *)notANumber;
+ (NSDecimalNumber *)maximumDecimalNumber;
+ (NSDecimalNumber *)minimumDecimalNumber;
+ (id<NSDecimalNumberBehaviors>)defaultBehavior;
+ (void)setDefaultBehavior:(id<NSDecimalNumberBehaviors>)behavior;
+ (instancetype)decimalNumberWithString:(NSString *)s;
+ (instancetype)decimalNumberWithString:(NSString *)s locale:(id)locale;
+ (instancetype)decimalNumberWithDecimal:(NSDecimal)d;
+ (instancetype)decimalNumberWithMantissa:(unsigned long long)mantissa
                                 exponent:(short)exponent
                               isNegative:(BOOL)negative;
- (instancetype)initWithString:(NSString *)s;
- (instancetype)initWithString:(NSString *)s locale:(id)locale;
- (instancetype)initWithDecimal:(NSDecimal)d;
- (instancetype)initWithMantissa:(unsigned long long)mantissa
                        exponent:(short)exponent
                      isNegative:(BOOL)negative;
@property(readonly) NSDecimal decimalValue;
#define MINE_DECIMAL_BINARY(Name)                                                                  \
    -(NSDecimalNumber *)decimalNumberBy##Name : (NSDecimalNumber *)other;                          \
    -(NSDecimalNumber *)decimalNumberBy##Name : (NSDecimalNumber *)other withBehavior              \
        : (id<NSDecimalNumberBehaviors>)behavior;
MINE_DECIMAL_BINARY(Adding)
    MINE_DECIMAL_BINARY(Subtracting) MINE_DECIMAL_BINARY(MultiplyingBy)
        MINE_DECIMAL_BINARY(DividingBy)
#undef MINE_DECIMAL_BINARY
    - (NSDecimalNumber *)decimalNumberByRaisingToPower : (NSUInteger)p;
- (NSDecimalNumber *)decimalNumberByRaisingToPower:(NSUInteger)p
                                      withBehavior:(id<NSDecimalNumberBehaviors>)behavior;
- (NSDecimalNumber *)decimalNumberByMultiplyingByPowerOf10:(short)p;
- (NSDecimalNumber *)decimalNumberByMultiplyingByPowerOf10:(short)p
                                              withBehavior:(id<NSDecimalNumberBehaviors>)behavior;
- (NSDecimalNumber *)decimalNumberByRoundingAccordingToBehavior:
    (id<NSDecimalNumberBehaviors>)behavior;
@end
@interface NSNumber (NSDecimalNumberExtensions)
@property(readonly) NSDecimal decimalValue;
@end
