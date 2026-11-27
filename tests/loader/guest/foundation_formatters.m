/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <string.h>
static NSDecimalNumber *dec(NSString *s) {
    return [NSDecimalNumber decimalNumberWithString:s];
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 3) {
            id rows = [NSJSONSerialization
                JSONObjectWithData:[NSData dataWithContentsOfFile:[NSString
                                                                      stringWithUTF8String:argv[1]]]
                           options:0
                             error:NULL];
            NSMutableArray *out = [NSMutableArray array];
            for (NSArray *row in rows) {
                NSDecimalNumber *x = dec(row[1]), *y = dec(row[2]), *z;
                if ([row[0] isEqual:@"add"])
                    z = [x decimalNumberByAdding:y];
                else if ([row[0] isEqual:@"multiply"])
                    z = [x decimalNumberByMultiplyingBy:y];
                else {
                    NSDecimalNumberHandler *b = [NSDecimalNumberHandler
                        decimalNumberHandlerWithRoundingMode:NSRoundBankers
                                                       scale:[row[3] shortValue]
                                            raiseOnExactness:NO
                                             raiseOnOverflow:YES
                                            raiseOnUnderflow:YES
                                         raiseOnDivideByZero:YES];
                    z = [x decimalNumberByDividingBy:y withBehavior:b];
                }
                [out addObject:z];
            }
            NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:NULL];
            CHECK([json writeToFile:[NSString stringWithUTF8String:argv[2]] atomically:YES]);
            puts("foundation-formatters:independent decimal JSON exchange");
            return 0;
        }
        NSDecimalNumber *a = dec(@"123456789012345678901234567890.19"),
                        *c = [a decimalNumberByAdding:dec(@"0.81")];
        CHECK([c.stringValue isEqual:@"123456789012345678901234567891"] &&
              [a compare:c] == NSOrderedAscending);
        CHECK([[dec(@"0.1") decimalNumberByMultiplyingBy:dec(@"0.3")].stringValue isEqual:@"0.03"]);
        NSDecimalNumberHandler *bank =
            [NSDecimalNumberHandler decimalNumberHandlerWithRoundingMode:NSRoundBankers
                                                                   scale:2
                                                        raiseOnExactness:NO
                                                         raiseOnOverflow:NO
                                                        raiseOnUnderflow:NO
                                                     raiseOnDivideByZero:NO];
        CHECK([[dec(@"1.245") decimalNumberByRoundingAccordingToBehavior:bank].stringValue
            isEqual:@"1.24"]);
        CHECK([[dec(@"-1.255") decimalNumberByRoundingAccordingToBehavior:bank].stringValue
            isEqual:@"-1.26"]);
        CHECK([[dec(@"1") decimalNumberByDividingBy:dec(@"8")
                                       withBehavior:bank].stringValue isEqual:@"0.12"]);
        CHECK([[dec(@"3") decimalNumberByRaisingToPower:4].stringValue isEqual:@"81"]);
        CHECK(
            [[dec(@"12.5") decimalNumberByMultiplyingByPowerOf10:-2].stringValue isEqual:@"0.125"]);
        CHECK([[dec(@"4") decimalNumberByDividingBy:dec(@"0") withBehavior:bank]
            isEqualToNumber:NSDecimalNumber.notANumber]);
        NSDecimal x = dec(@"10.0").decimalValue, y = dec(@"0.25").decimalValue, result;
        CHECK(sizeof(x) == 20 && NSDecimalNormalize(&x, &y, NSRoundPlain) == 0 &&
              x._exponent == y._exponent);
        CHECK(NSDecimalAdd(&result, &x, &y, NSRoundPlain) == 0 &&
              [NSDecimalString(&result, nil) isEqual:@"10.25"]);
        CHECK([@(18446744073709551615ULL) compare:dec(@"18446744073709551616")] ==
              NSOrderedAscending);
        NSNumberFormatter *num = [NSNumberFormatter new];
        num.locale = [NSLocale localeWithLocaleIdentifier:@"de_DE"];
        num.numberStyle = NSNumberFormatterDecimalStyle;
        num.minimumFractionDigits = 2;
        num.maximumFractionDigits = 2;
        num.usesGroupingSeparator = YES;
        num.generatesDecimalNumbers = YES;
        CHECK([[num stringFromNumber:dec(@"12345.6")] isEqual:@"12.345,60"]);
        NSNumber *round = [num numberFromString:@"12.345,60"];
        CHECK([round isKindOfClass:NSDecimalNumber.class] &&
              [round.stringValue isEqual:@"12345.6"] && ![num numberFromString:@"1,2x"]);
        NSTimeZone *zone = [NSTimeZone timeZoneWithName:@"America/New_York"];
        CHECK(zone && ![NSTimeZone timeZoneWithName:@"Mine/Missing"]);
        NSDate *winter = [NSDate dateWithTimeIntervalSince1970:1704067200],
               *summer = [NSDate dateWithTimeIntervalSince1970:1719792000];
        CHECK([zone secondsFromGMTForDate:winter] == -18000 &&
              [zone secondsFromGMTForDate:summer] == -14400 &&
              [zone isDaylightSavingTimeForDate:summer]);
        CHECK([zone nextDaylightSavingTimeTransitionAfterDate:winter].timeIntervalSince1970 ==
              1710054000);
        NSDateFormatter *fmt = [NSDateFormatter new];
        fmt.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        fmt.timeZone = zone;
        fmt.dateFormat = @"yyyy-MM-dd HH:mm XXX";
        NSString *s = [fmt stringFromDate:summer];
        CHECK([s isEqual:@"2024-06-30 20:00 -04:00"] &&
              [fmt dateFromString:s].timeIntervalSince1970 == summer.timeIntervalSince1970);
        CHECK(![fmt dateFromString:@"2024-02-31 12:00 -05:00"] &&
              ![fmt dateFromString:[s stringByAppendingString:@"junk"]]);
        [fmt setLocalizedDateFormatFromTemplate:@"yMMMMd"];
        CHECK([[fmt stringFromDate:summer] containsString:@"June"]);
    }
    puts("foundation-formatters:decimal ABI exact arithmetic rounding ICU numbers dates zones DST");
    return 0;
}
