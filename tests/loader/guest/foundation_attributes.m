/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
int main(void) {
    @autoreleasepool {
        NSMutableAttributedString *text =
            [[NSMutableAttributedString alloc] initWithString:@"A🧪BC"
                                                   attributes:@{@"font" : @"small"}];
        [text addAttribute:@"ink" value:@"red" range:NSMakeRange(1, 3)];
        NSRange run;
        CHECK([[text attribute:@"font"
                                atIndex:2
                  longestEffectiveRange:&run
                                inRange:NSMakeRange(0, text.length)] isEqual:@"small"] &&
              run.location == 0 && run.length == 5);
        CHECK([[text attributesAtIndex:2 effectiveRange:&run][@"ink"] isEqual:@"red"] &&
              run.location == 1 && run.length == 3);
        NSAttributedString *snap = [text copy];
        NSMutableString *proxy = text.mutableString;
        [proxy insertString:@"X" atIndex:3];
        CHECK([text.string isEqual:@"A🧪XBC"] && [[text attribute:@"ink"
                                                            atIndex:3
                                                     effectiveRange:NULL] isEqual:@"red"]);
        [text removeAttribute:@"ink" range:NSMakeRange(1, 4)];
        CHECK([text attributesAtIndex:1 effectiveRange:&run] && run.location == 0 &&
              run.length == text.length);
        NSAttributedString *marked = [snap attributedSubstringFromRange:NSMakeRange(1, 2)];
        [text replaceCharactersInRange:NSMakeRange(0, 1) withAttributedString:marked];
        CHECK([proxy hasPrefix:@"🧪🧪"] && [[text attribute:@"ink" atIndex:0
                                               effectiveRange:NULL] isEqual:@"red"]);
        __block NSUInteger callbacks = 0;
        [text enumerateAttribute:@"ink"
                         inRange:NSMakeRange(0, text.length)
                         options:0
                      usingBlock:^(id value, NSRange r, BOOL *stop) {
                        callbacks++;
                        if (value)
                            [text replaceCharactersInRange:r withString:@"-"];
                      }];
        CHECK(callbacks == 2 && [text.string hasPrefix:@"-🧪"]);
        [proxy appendString:proxy];
        CHECK([text.string isEqual:@"-🧪XBC-🧪XBC"] && [snap.string isEqual:@"A🧪BC"]);
        NSArray *objects = @[
            @{@"department" : @"B", @"name" : @"z"}, @{@"department" : @"A", @"name" : @"a"},
            @{@"department" : @"A", @"name" : @"z"}
        ];
        NSSortDescriptor *dept = [NSSortDescriptor sortDescriptorWithKey:@"department"
                                                               ascending:YES],
                         *name = [NSSortDescriptor
                             sortDescriptorWithKey:@"name"
                                         ascending:YES
                                        comparator:^NSComparisonResult(NSString *a, NSString *b) {
                                          return [a compare:b];
                                        }];
        NSArray *sorted =
            [objects sortedArrayUsingDescriptors:@[ dept, name.reversedSortDescriptor ]];
        CHECK(sorted[0] == objects[2] && sorted[1] == objects[1] && sorted[2] == objects[0]);
        CHECK(([[[NSSet setWithArray:objects] sortedArrayUsingDescriptors:@[ dept, name ]]
                   lastObject] == objects[0]));
    }
    puts("foundation-attributes:utf16 runs mutable proxy edits longest ranges descriptor sorting");
    return 0;
}
