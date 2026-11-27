/* SPDX-License-Identifier: MIT */
#import "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <string.h>
static void vectors(const char *path) {
    FILE *f = fopen(path, "r");
    CHECK(f);
    char line[8192];
    int cases = 0;
    while (fgets(line, sizeof(line), f)) {
        char *comment = strchr(line, '#');
        if (comment)
            *comment = 0;
        unichar units[512];
        NSUInteger ends[512], n = 0, count = 0;
        for (char *next = line; *next;) {
            while (*next == ' ' || *next == '\t' || *next == '\r' || *next == '\n')
                next++;
            if (!*next)
                break;
            char *token = next;
            while (*next && *next != ' ' && *next != '\t' && *next != '\r' && *next != '\n')
                next++;
            if (*next)
                *next++ = 0;
            if (!strcmp(token, "÷")) {
                CHECK(count < 512);
                ends[count++] = n;
                continue;
            }
            if (!strcmp(token, "×"))
                continue;
            char *end;
            unsigned long cp = strtoul(token, &end, 16);
            CHECK(!*end && cp <= 0x10ffff && n + 2 <= 512);
            if (cp > 0xffff) {
                cp -= 0x10000;
                units[n++] = 0xd800 + (cp >> 10);
                units[n++] = 0xdc00 + (cp & 1023);
            } else
                units[n++] = cp;
        }
        if (!count)
            continue;
        CHECK(ends[0] == 0 && ends[count - 1] == n);
        cases++;
        @autoreleasepool {
            NSString *s = [NSString stringWithCharacters:units length:n];
            for (NSUInteger j = 1; j < count; j++)
                for (NSUInteger i = ends[j - 1]; i < ends[j]; i++) {
                    NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:i];
                    if (r.location != ends[j - 1] || NSMaxRange(r) != ends[j])
                        fprintf(stderr, "case %d offset %lu expected %lu..%lu, got %lu..%lu\n",
                                cases, i, ends[j - 1], ends[j], r.location, NSMaxRange(r));
                    CHECK(r.location == ends[j - 1] && NSMaxRange(r) == ends[j]);
                }
        }
    }
    CHECK(!ferror(f) && fclose(f) == 0 && cases == 1093);
}
int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc == 2) {
            vectors(argv[1]);
            puts("foundation-graphemes:1093 Unicode 16 conformance vectors");
            return 0;
        }
        NSString *s = @"z🧑‍🔬🇳🇵e\u0301";
        NSRange emoji = [s rangeOfComposedCharacterSequenceAtIndex:4];
        CHECK(emoji.location == 1 && emoji.length == 5);
        NSRange flag = [s rangeOfComposedCharacterSequencesForRange:NSMakeRange(7, 0)];
        CHECK(flag.location == 6 && flag.length == 4 &&
              [s rangeOfComposedCharacterSequenceAtIndex:11].length == 2);
    }
    puts("foundation-graphemes:emoji ZWJ flags combining marks UTF16 boundaries");
    return 0;
}
