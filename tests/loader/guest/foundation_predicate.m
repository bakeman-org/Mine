/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
static void indexedHexPredicates(void) {
    NSDictionary *row=@{@"eventName":@"NSKeyDown",@"firstCharacter":@27,
        @"partArray":@{@"partPaths":@[@"background",@"body",@"TLKTimelineItem.TLKLeadingEdge"]}};
    CHECK([[NSPredicate predicateWithFormat:@"eventName == 'NSKeyDown' and firstCharacter == 0x1b"] evaluateWithObject:row]);
    CHECK([[NSPredicate predicateWithFormat:@"firstCharacter == 0X1B and -0x1b == -27"] evaluateWithObject:row]);
    NSPredicate *indexed=[NSPredicate predicateWithFormat:@"(partArray.partPaths)[2] BEGINSWITH 'TLKTimelineItem.TLKLeadingEdge'"];
    CHECK([indexed evaluateWithObject:row] &&
        [[NSPredicate predicateWithFormat:indexed.predicateFormat argumentArray:@[]] evaluateWithObject:row]);
    NSExpression *left=[(NSComparisonPredicate *)indexed leftExpression];
    CHECK(left && [[left expressionValueWithObject:row context:nil] isEqual:@"TLKTimelineItem.TLKLeadingEdge"]);
    NSExpression *decoded=[NSKeyedUnarchiver unarchiveObjectWithData:[NSKeyedArchiver archivedDataWithRootObject:left]];
    CHECK([[decoded expressionValueWithObject:row context:nil] isEqual:@"TLKTimelineItem.TLKLeadingEdge"]);
    CHECK([[NSPredicate predicateWithFormat:@"partArray.partPaths[0] == 'background' AND missing[0] == nil"] evaluateWithObject:row]);
    CHECK(![indexed evaluateWithObject:@{}] &&
        ![indexed evaluateWithObject:@{@"partArray":@{@"partPaths":NSNull.null}}]);
    NSArray *badObjects=@[@{@"partArray":@{@"partPaths":@[@0]}},
        @{@"partArray":@{@"partPaths":@"not-an-array"}},[NSObject new]];
    NSArray *names=@[NSRangeException,NSInvalidArgumentException,NSUndefinedKeyException];
    for(NSUInteger i=0;i<badObjects.count;i++) {
        BOOL caught=NO;@try { (void)[indexed evaluateWithObject:badObjects[i]]; }
        @catch(NSException *e) { caught=[e.name isEqual:names[i]]; } CHECK(caught);
    }
    for(NSString *format in @[@"SELF == 0x",@"SELF == 0xG",@"SELF == 0x10000000000000000",
        @"SELF == -0x8000000000000001",@"SELF[1.5] == 0",@"SELF[-1] == 0"]) {
        BOOL caught=NO;@try { (void)[NSPredicate predicateWithFormat:format argumentArray:@[]]; }
        @catch(NSException *e) { caught=[e.name isEqual:NSInvalidArgumentException]; } CHECK(caught);
    }
    NSPredicate *large=[NSPredicate predicateWithFormat:@"SELF == 0xffffffffffffffff"];
    id maximum=[NSNumber numberWithUnsignedLongLong:~0ULL];
    CHECK([large evaluateWithObject:maximum] &&
        [[NSPredicate predicateWithFormat:large.predicateFormat argumentArray:@[]] evaluateWithObject:maximum]);
    CHECK([[NSPredicate predicateWithFormat:@"SELF == -0x8000000000000000"] evaluateWithObject:@(-9223372036854775807LL-1)]);
}
static void parseFormats(NSString *path) {
    NSArray *formats=[NSPropertyListSerialization propertyListWithData:[NSData dataWithContentsOfFile:path]
        options:0 format:NULL error:NULL];
    CHECK([formats isKindOfClass:NSArray.class] && formats.count);
    for(NSString *format in formats) {
        @try { CHECK([NSPredicate predicateWithFormat:format argumentArray:@[]]); }
        @catch(NSException *e) { fprintf(stderr,"predicate corpus failure: %s: %s\n",format.UTF8String,e.reason.UTF8String);@throw; }
    }
    printf("predicate-formats:%lu\n",(unsigned long)formats.count);
}
int main(int argc,const char **argv) {
    @autoreleasepool {
        indexedHexPredicates();
        if(argc>1)parseFormats([NSString stringWithUTF8String:argv[1]]);
        NSArray *rows = @[
            @{@"city" : @"Málaga",
              @"seats" : @6,
              @"prices" : @[ @2, @8 ]},
            @{@"city" : @"Oslo",
              @"seats" : @3,
              @"prices" : @[ @1, @4 ]},
            @{@"city" : @"Quito",
              @"seats" : @8,
              @"prices" : @[]}
        ];
        NSPredicate *p = [NSPredicate
            predicateWithFormat:
                @"(%K BEGINSWITH[cd] %@ OR city MATCHES %@) AND seats BETWEEN {4, $limit}", @"city",
                @"MALA", @"Q.i.*"];
        NSPredicate *bound = [p predicateWithSubstitutionVariables:@{@"limit" : @7}];
        CHECK([[rows filteredArrayUsingPredicate:bound] isEqual:@[ rows[0] ]]);
        CHECK([bound.predicateFormat containsString:@"MALA"] &&
              ![bound.predicateFormat containsString:@"%K"]);
        NSPredicate *q =
            [NSPredicate predicateWithFormat:@"ANY prices >= %ld AND NONE prices < 0", (long)5];
        CHECK([[rows filteredArrayUsingPredicate:q] isEqual:@[ rows[0] ]]);
        NSPredicate *all =
            [NSPredicate predicateWithFormat:@"ALL prices < %d AND NOT city LIKE[c] %@", 5, @"Q*"];
        CHECK([[rows filteredArrayUsingPredicate:all] isEqual:@[ rows[1] ]]);
        NSPredicate *literal = [NSPredicate
            predicateWithFormat:@"city == %@ OR seats IN %@", @"' OR TRUEPREDICATE", @[ @8 ]];
        CHECK([[rows filteredArrayUsingPredicate:literal] isEqual:@[ rows[2] ]]);
        __block int evaluated = 0;
        NSPredicate *block = [NSPredicate predicateWithBlock:^BOOL(id obj, NSDictionary *vars) {
          evaluated++;
          return [vars[@"on"] boolValue];
        }];
        NSCompoundPredicate * or
            = [NSCompoundPredicate
                orPredicateWithSubpredicates:@[ [NSPredicate predicateWithValue:YES], block ]];
        CHECK([or evaluateWithObject:rows] && evaluated == 0);
        NSMutableSet *set = [NSMutableSet setWithArray:rows];
        [set filterUsingPredicate:all];
        CHECK(set.count == 1 && [set containsObject:rows[1]]);
        @try {
            [NSPredicate predicateWithFormat:@"city == (" argumentArray:@[]];
            CHECK(0);
        } @catch (NSException *e) {
            CHECK([e.name isEqual:NSInvalidArgumentException]);
        }
    }
    puts("foundation-predicate:typed substitutions Unicode comparisons quantifiers regex "
         "short-circuit");
    return 0;
}
