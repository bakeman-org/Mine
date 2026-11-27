/* SPDX-License-Identifier: MIT */
#import "MineSerialization.hpp"
#import <Foundation/NSJSONSerialization.h>
#import <Foundation/NSStream.h>
namespace {
using namespace mine::serialization;
class Reader {
    std::u16string text;
    size_t cursor = 0;
    NSUInteger options;
    char16_t peek() const {
        return cursor < text.size() ? text[cursor] : 0;
    }
    bool take(char16_t c) {
        if (cursor < text.size() && peek() == c) {
            cursor++;
            return true;
        }
        return false;
    }
    void space() {
        while (peek() == ' ' || peek() == '\n' || peek() == '\r' || peek() == '\t')
            cursor++;
    }
    void require(char16_t c) {
        if (!take(c))
            fail("Unexpected JSON token");
    }
    bool keyword(std::u16string_view word) {
        if (text.compare(cursor, word.size(), word))
            return false;
        cursor += word.size();
        return true;
    }
    uint16_t four() {
        uint16_t n = 0;
        for (int i = 0; i < 4; i++) {
            if (cursor >= text.size())
                fail("Truncated Unicode escape");
            int d = hex(text[cursor++]);
            if (d < 0)
                fail("Invalid Unicode escape");
            n = n * 16 + d;
        }
        return n;
    }
    NSString *quoted() {
        require('"');
        std::u16string out;
        while (cursor < text.size()) {
            char16_t c = text[cursor++];
            if (c == '"')
                return leaf(string(out), options & NSJSONReadingMutableLeaves);
            if (c < 0x20)
                fail("Unescaped control character in string");
            if (c == '\\') {
                if (cursor == text.size())
                    fail("Truncated string escape");
                c = text[cursor++];
                switch (c) {
                case '"':
                case '\\':
                case '/':
                    break;
                case 'n':
                    c = '\n';
                    break;
                case 'r':
                    c = '\r';
                    break;
                case 't':
                    c = '\t';
                    break;
                case 'b':
                    c = 8;
                    break;
                case 'f':
                    c = 12;
                    break;
                case 'u':
                    c = four();
                    if (c >= 0xd800 && c <= 0xdbff) {
                        require('\\');
                        require('u');
                        auto trail = four();
                        if (trail < 0xdc00 || trail > 0xdfff)
                            fail("Unpaired UTF-16 surrogate");
                        out.push_back(c);
                        out.push_back(trail);
                        continue;
                    }
                    if (c >= 0xdc00 && c <= 0xdfff)
                        fail("Unpaired UTF-16 surrogate");
                    break;
                default:
                    fail("Unknown string escape");
                }
            } else if (c >= 0xd800 && c <= 0xdbff) {
                if (peek() < 0xdc00 || peek() > 0xdfff)
                    fail("Unpaired UTF-16 surrogate");
                out.push_back(c);
                c = text[cursor++];
            } else if (c >= 0xdc00 && c <= 0xdfff)
                fail("Unpaired UTF-16 surrogate");
            out.push_back(c);
        }
        fail("Unterminated string");
    }
    NSNumber *numeric() {
        size_t begin = cursor;
        take('-');
        if (!take('0')) {
            if (peek() < '1' || peek() > '9')
                fail("Expected number");
            while (decimalDigit(peek()))
                cursor++;
        }
        bool floating = false;
        if (take('.')) {
            floating = true;
            if (!decimalDigit(peek()))
                fail("Missing fractional digits");
            while (decimalDigit(peek()))
                cursor++;
        }
        if (peek() == 'e' || peek() == 'E') {
            cursor++;
            floating = true;
            if (peek() == '+' || peek() == '-')
                cursor++;
            if (!decimalDigit(peek()))
                fail("Missing exponent digits");
            while (decimalDigit(peek()))
                cursor++;
        }
        return number(std::string(text.begin() + begin, text.begin() + cursor), floating);
    }
    id value(unsigned depth) {
        if (depth > 512)
            fail("JSON nesting limit exceeded");
        space();
        if (peek() == '"')
            return quoted();
        if (take('{')) {
            auto *d = [NSMutableDictionary dictionary];
            space();
            if (!take('}')) {
                do {
                    space();
                    NSString *key = quoted();
                    space();
                    require(':');
                    d[key] = value(depth + 1);
                    space();
                } while (take(','));
                require('}');
            }
            return dictResult(d, options & NSJSONReadingMutableContainers);
        }
        if (take('[')) {
            auto *a = [NSMutableArray array];
            space();
            if (!take(']')) {
                do {
                    [a addObject:value(depth + 1)];
                    space();
                } while (take(','));
                require(']');
            }
            return arrayResult(a, options & NSJSONReadingMutableContainers);
        }
        if (keyword(u"true"))
            return @YES;
        if (keyword(u"false"))
            return @NO;
        if (keyword(u"null"))
            return NSNull.null;
        return numeric();
    }

  public:
    Reader(NSData *d, NSUInteger opts) : text(units(decoded(d))), options(opts) {}
    id read() {
        id root = value(0);
        space();
        if (cursor != text.size())
            fail("Extra content after JSON value");
        if (!(options & NSJSONReadingFragmentsAllowed) && ![root isKindOfClass:NSArray.class] &&
            ![root isKindOfClass:NSDictionary.class])
            fail("Expected a JSON array or object at the top level");
        return root;
    }
};
class Writer {
    std::u16string out;
    std::unordered_set<id> seen;
    NSUInteger options;
    void ascii(const std::string &s) {
        out.append(s.begin(), s.end());
    }
    void quoted(NSString *s) {
        out.push_back('"');
        auto text = units(s);
        for (size_t i = 0; i < text.size(); i++) {
            char16_t c = text[i];
            switch (c) {
            case '"':
                out += u"\\\"";
                continue;
            case '\\':
                out += u"\\\\";
                continue;
            case '/':
                if (!(options & NSJSONWritingWithoutEscapingSlashes))
                    out.push_back('\\');
                break;
            case '\n':
                out += u"\\n";
                continue;
            case '\r':
                out += u"\\r";
                continue;
            case '\t':
                out += u"\\t";
                continue;
            case 8:
                out += u"\\b";
                continue;
            case 12:
                out += u"\\f";
                continue;
            }
            if (c < 32) {
                char s[8];
                snprintf(s, sizeof(s), "\\u%04x", c);
                ascii(s);
                continue;
            }
            if (c >= 0xd800 && c <= 0xdbff) {
                if (i + 1 == text.size() || text[i + 1] < 0xdc00 || text[i + 1] > 0xdfff)
                    fail("Unpaired string surrogate");
                out.push_back(c);
                c = text[++i];
            } else if (c >= 0xdc00 && c <= 0xdfff)
                fail("Unpaired string surrogate");
            out.push_back(c);
        }
        out.push_back('"');
    }
    void newline(size_t depth) {
        if (options & NSJSONWritingPrettyPrinted) {
            out += '\n';
            out.append(depth * 2, ' ');
        }
    }
    void value(id o, size_t depth) {
        if (!o)
            fail("Invalid nil JSON value");
        if ([o isKindOfClass:NSString.class]) {
            quoted(o);
            return;
        }
        if (o == NSNull.null) {
            out += u"null";
            return;
        }
        if ([o isKindOfClass:NSNumber.class]) {
            NSNumber *n = o;
            if ([n mineIsBoolean]) {
                out += n.boolValue ? u"true" : u"false";
                return;
            }
            bool fp = n.objCType[0] == 'd' || n.objCType[0] == 'f';
            if (fp && !std::isfinite(n.doubleValue))
                fail("JSON cannot represent infinity or NaN");
            if ([n isKindOfClass:NSDecimalNumber.class]) {
                ascii(n.stringValue.UTF8String);
                return;
            }
            ascii(numericText(n, fp));
            return;
        }
        bool dict = [o isKindOfClass:NSDictionary.class];
        if (!dict && ![o isKindOfClass:NSArray.class])
            fail("Unsupported JSON value");
        OnPath guard(seen, o);
        out.push_back(dict ? '{' : '[');
        NSArray *items = dict ? [(NSDictionary *)o allKeys] : (NSArray *)o;
        if (dict) {
            for (id key in items)
                if (![key isKindOfClass:NSString.class])
                    fail("JSON keys must be strings");
            if (options & NSJSONWritingSortedKeys)
                items = [items sortedArrayUsingSelector:@selector(compare:)];
        }
        bool first = true;
        for (id item in items) {
            if (!first)
                out.push_back(',');
            newline(depth + 1);
            first = false;
            if (dict) {
                quoted(item);
                out += (options & NSJSONWritingPrettyPrinted) ? u": " : u":";
                value([(NSDictionary *)o objectForKey:item], depth + 1);
            } else
                value(item, depth + 1);
        }
        if (!first)
            newline(depth);
        out.push_back(dict ? '}' : ']');
    }

  public:
    explicit Writer(NSUInteger opts) : options(opts) {}
    NSData *write(id root) {
        if (!(options & NSJSONWritingFragmentsAllowed) &&
            ![root isKindOfClass:NSDictionary.class] && ![root isKindOfClass:NSArray.class])
            fail("Expected a top-level array or object");
        value(root, 0);
        return [string(out) dataUsingEncoding:NSUTF8StringEncoding];
    }
};
} // namespace
@implementation NSJSONSerialization
+ (NSInteger)writeJSONObject:(id)object
                    toStream:(NSOutputStream *)stream
                     options:(NSUInteger)opts
                       error:(NSError **)error {
    if (!stream)
        mineRaise(NSInvalidArgumentException, @"Missing JSON output stream");
    NSData *data = [self dataWithJSONObject:object options:opts error:error];
    if (!data)
        return 0;
    NSUInteger count = 0;
    while (count < data.length) {
        NSInteger n = [stream write:(const uint8_t *)data.bytes + count
                          maxLength:data.length - count];
        if (n <= 0 || (NSUInteger)n > data.length - count) {
            if (error)
                *error = stream.streamError
                             ?: [NSError errorWithDomain:NSCocoaErrorDomain code:512 userInfo:nil];
            return 0;
        }
        count += (NSUInteger)n;
    }
    return count;
}
+ (id)JSONObjectWithStream:(NSInputStream *)stream
                   options:(NSUInteger)opts
                     error:(NSError **)error {
    if (!stream)
        mineRaise(NSInvalidArgumentException, @"Missing JSON input stream");
    NSMutableData *data = [NSMutableData data];
    uint8_t chunk[8192];
    for (;;) {
        NSInteger n = [stream read:chunk maxLength:sizeof(chunk)];
        if (!n)
            break;
        if (n < 0 || (NSUInteger)n > sizeof(chunk)) {
            if (error)
                *error = stream.streamError
                             ?: [NSError errorWithDomain:NSCocoaErrorDomain code:256 userInfo:nil];
            return nil;
        }
        [data appendBytes:chunk length:(NSUInteger)n];
    }
    return [self JSONObjectWithData:data options:opts error:error];
}
+ (BOOL)isValidJSONObject:(id)o {
    try {
        Writer(0).write(o);
        return YES;
    } catch (const Failure &) {
        return NO;
    }
}
+ (id)JSONObjectWithData:(NSData *)data options:(NSUInteger)opts error:(NSError **)error {
    if (!data)
        mineRaise(NSInvalidArgumentException, @"Missing JSON data");
    try {
        return Reader(data, opts).read();
    } catch (const Failure &e) {
        report(error, e, 3840);
        return nil;
    }
}
+ (NSData *)dataWithJSONObject:(id)o options:(NSUInteger)opts error:(NSError **)error {
    try {
        return Writer(opts).write(o);
    } catch (const Failure &e) {
        report(error, e, 3840);
        return nil;
    }
}
@end
