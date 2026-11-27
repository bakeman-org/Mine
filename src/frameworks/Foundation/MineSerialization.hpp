// SPDX-License-Identifier: MIT
#pragma once
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#include <cmath>
#include <errno.h>
#include <stdio.h>
#include <string.h>
#include <string>
#include <unordered_set>
#include <vector>
#include <xlocale.h>

@interface NSNumber (MineSerializationType)
- (BOOL)mineIsBoolean;
@end
namespace mine::serialization {
struct Failure {
    const char *reason;
};
[[noreturn]] inline void fail(const char *reason) {
    throw Failure{reason};
}
inline void report(NSError **error, const Failure &f, NSInteger code) {
    if (error)
        *error =
            [NSError errorWithDomain:NSCocoaErrorDomain
                                code:code
                            userInfo:@{
                                NSLocalizedDescriptionKey : [NSString stringWithUTF8String:f.reason]
                            }];
}
inline std::u16string units(NSString *s) {
    std::u16string u(s.length, 0);
    if (!u.empty())
        [s getCharacters:reinterpret_cast<unichar *>(u.data())];
    return u;
}
inline NSString *string(std::u16string_view u) {
    return
        [NSString stringWithCharacters:reinterpret_cast<const unichar *>(u.data()) length:u.size()];
}
inline void scalar(std::u16string &u, uint32_t cp) {
    if (cp > 0x10ffff || (cp >= 0xd800 && cp <= 0xdfff))
        fail("Invalid Unicode scalar");
    if (cp < 0x10000)
        u.push_back(cp);
    else {
        cp -= 0x10000;
        u.push_back(0xd800 + (cp >> 10));
        u.push_back(0xdc00 + (cp & 1023));
    }
}
inline NSString *decoded(NSData *data) {
    auto *p = static_cast<const uint8_t *>(data.bytes);
    size_t n = data.length;
    NSStringEncoding enc = NSUTF8StringEncoding;
    if (n >= 4) {
        bool be = (!p[0] && !p[1] && !p[2]) || (!p[0] && !p[1] && p[2] == 0xfe && p[3] == 0xff);
        bool le = (!p[1] && !p[2] && !p[3]) || (p[0] == 0xff && p[1] == 0xfe && !p[2] && !p[3]);
        if (be || le) {
            if (n % 4)
                fail("Incomplete UTF-32 input");
            std::u16string text;
            for (size_t i = 0; i < n; i += 4) {
                uint32_t c = 0;
                for (int j = 0; j < 4; j++)
                    c = c * 256 + p[i + (be ? j : 3 - j)];
                if (i || c != 0xfeff)
                    scalar(text, c);
            }
            return string(text);
        }
    }
    if (n >= 3 && p[0] == 0xef && p[1] == 0xbb && p[2] == 0xbf) {
        p += 3;
        n -= 3;
    } else if (n >= 2 && ((p[0] == 0xff && p[1] == 0xfe) || (p[0] == 0xfe && p[1] == 0xff))) {
        enc = p[0] == 0xff ? NSUTF16LittleEndianStringEncoding : NSUTF16BigEndianStringEncoding;
        p += 2;
        n -= 2;
    } else if (n >= 2 && !p[0])
        enc = NSUTF16BigEndianStringEncoding;
    else if (n >= 2 && !p[1])
        enc = NSUTF16LittleEndianStringEncoding;
    NSString *s = [[[NSString alloc] initWithBytes:p length:n encoding:enc] autorelease];
    if (!s)
        fail("Invalid encoded text");
    return s;
}
inline NSArray *arrayResult(NSMutableArray *a, bool mutableContainers) {
    return mutableContainers ? a : [[a copy] autorelease];
}
inline NSDictionary *dictResult(NSMutableDictionary *d, bool m) {
    return m ? d : [[d copy] autorelease];
}
inline NSString *leaf(NSString *s, bool m) {
    return m ? [[s mutableCopy] autorelease] : s;
}
inline bool decimalDigit(char16_t c) {
    return c >= '0' && c <= '9';
}
inline int hex(char16_t c) {
    if (decimalDigit(c))
        return c - '0';
    if (c >= 'a' && c <= 'f')
        return c - 'a' + 10;
    if (c >= 'A' && c <= 'F')
        return c - 'A' + 10;
    return -1;
}
inline locale_t numericLocale() {
    static locale_t value = newlocale(LC_NUMERIC_MASK, "C", nullptr);
    return value;
}
inline NSNumber *number(const std::string &s, bool floating) {
    char *end = nullptr;
    if (!floating) {
        errno = 0;
        if (!s.empty() && s[0] == '-') {
            auto n = strtoll(s.c_str(), &end, 10);
            if (!errno && end != s.c_str() && !*end)
                return @(n);
        } else {
            auto n = strtoull(s.c_str(), &end, 10);
            if (!errno && end != s.c_str() && !*end)
                return n <= INT64_MAX ? @((long long)n) : @(n);
        }
    }
    double d = strtod_l(s.c_str(), &end, numericLocale());
    if (end == s.c_str() || *end || !std::isfinite(d))
        fail("Invalid number");
    return @(d);
}
inline std::string numericText(NSNumber *n, bool floating) {
    char buf[96];
    if (floating)
        snprintf_l(buf, sizeof(buf), numericLocale(), "%.17g", n.doubleValue);
    else if (strchr("CSILQ", n.objCType[0]))
        snprintf(buf, sizeof(buf), "%llu", n.unsignedLongLongValue);
    else
        snprintf(buf, sizeof(buf), "%lld", n.longLongValue);
    return buf;
}
class OnPath {
    std::unordered_set<id> &seen;
    id object;

  public:
    OnPath(std::unordered_set<id> &s, id o) : seen(s), object(o) {
        if (seen.size() >= 512 || !seen.insert(o).second)
            fail("Cyclic or excessively nested container");
    }
    ~OnPath() {
        seen.erase(object);
    }
};
} // namespace mine::serialization
