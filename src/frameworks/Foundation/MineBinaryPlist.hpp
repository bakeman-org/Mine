// SPDX-License-Identifier: MIT
#pragma once
#import "MinePlist.h"
#import "MineSerialization.hpp"
#include <cstring>
#include <unordered_map>

namespace mine::serialization {
class BinaryReader {
    const uint8_t *bytes;
    size_t size, table;
    uint8_t offsetBytes, refBytes;
    uint64_t root;
    std::vector<uint64_t> offsets;
    std::vector<id> memo;
    std::vector<bool> active;
    NSUInteger options;
    uint64_t uintAt(uint64_t p, unsigned width, uint64_t limit) const {
        if (!width || width > 8 || p > limit || width > limit - p)
            fail("Invalid binary plist integer or offset");
        uint64_t value = 0;
        for (unsigned i = 0; i < width; i++)
            value = (value << 8) | bytes[p + i];
        return value;
    }
    uint64_t count(uint8_t nibble, uint64_t &p) const {
        if (nibble != 15)
            return nibble;
        if (p >= table || bytes[p] >> 4 != 1 || (bytes[p] & 15) > 3)
            fail("Invalid extended object length");
        unsigned width = 1u << (bytes[p++] & 15);
        auto n = uintAt(p, width, table);
        p += width;
        return n;
    }
    id decode(uint64_t index, unsigned depth) {
        if (index >= memo.size() || depth > 512 || active[index])
            fail("Invalid or cyclic binary plist reference");
        if (memo[index])
            return memo[index];
        active[index] = true;
        uint64_t pos = offsets[index];
        uint8_t marker = bytes[pos++], kind = marker >> 4, nibble = marker & 15;
        id value = nil;
        switch (kind) {
        case 0:
            if (nibble == 8)
                value = @NO;
            else if (nibble == 9)
                value = @YES;
            else
                fail("Invalid property-list atom");
            break;
        case 1: {
            if (nibble > 4)
                fail("Integer exceeds 128 bits");
            unsigned width = 1u << nibble;
            if (width <= 8) {
                uint64_t n = uintAt(pos, width, table);
                value = width == 8 ? @((int64_t)n) : @(n);
            } else {
                uint64_t high = uintAt(pos, 8, table), low = uintAt(pos + 8, 8, table);
                if (!high)
                    value = @(low);
                else if (high == UINT64_MAX && (int64_t)low < 0)
                    value = @((int64_t)low);
                else
                    fail("Integer exceeds supported precision");
            }
            break;
        }
        case 2:
        case 3: {
            if (kind == 2 && nibble == 2) {
                uint32_t bits = (uint32_t)uintAt(pos, 4, table);
                float v;
                memcpy(&v, &bits, 4);
                value = @(v);
            } else if (nibble == 3) {
                uint64_t bits = uintAt(pos, 8, table);
                double v;
                memcpy(&v, &bits, 8);
                value =
                    kind == 3 ? (id)[NSDate dateWithTimeIntervalSinceReferenceDate:v] : (id) @(v);
            } else
                fail("Invalid real or date encoding");
            break;
        }
        case 4:
        case 5:
        case 6:
        case 7: {
            uint64_t n = count(nibble, pos);
            unsigned unit = kind == 6 ? 2 : 1;
            if (pos > table || n > (table - pos) / unit)
                fail("Truncated binary plist payload");
            if (kind == 4) {
                NSData *d = [NSData dataWithBytes:bytes + pos length:n];
                value = options == 2 ? [[d mutableCopy] autorelease] : d;
            } else {
                NSStringEncoding enc = kind == 6   ? NSUTF16BigEndianStringEncoding
                                       : kind == 7 ? NSUTF8StringEncoding
                                                   : NSASCIIStringEncoding;
                NSString *s =
                    [[[NSString alloc] initWithBytes:bytes + pos length:n * unit encoding:enc]
                        autorelease];
                if (!s)
                    fail("Invalid binary plist string");
                value = leaf(s, options == 2);
            }
            break;
        }
        case 8:
            value = [MinePlistUID uid:uintAt(pos, nibble + 1, table)];
            break;
        case 10:
        case 13: {
            uint64_t n = count(nibble, pos), stride = refBytes * (kind == 13 ? 2 : 1);
            if (pos > table || n > (table - pos) / stride)
                fail("Truncated container references");
            if (kind == 10) {
                auto *list = [NSMutableArray arrayWithCapacity:n];
                for (uint64_t i = 0; i < n; i++)
                    [list addObject:decode(uintAt(pos + i * refBytes, refBytes, table), depth + 1)];
                value = arrayResult(list, options);
            } else {
                auto *dict = [NSMutableDictionary dictionaryWithCapacity:n];
                for (uint64_t i = 0; i < n; i++) {
                    id key = decode(uintAt(pos + i * refBytes, refBytes, table), depth + 1);
                    if (![key isKindOfClass:NSString.class])
                        fail("Property-list keys must be strings");
                    dict[key] =
                        decode(uintAt(pos + (n + i) * refBytes, refBytes, table), depth + 1);
                }
                value = dictResult(dict, options);
            }
            break;
        }
        default:
            fail("Unknown binary property-list marker");
        }
        active[index] = false;
        memo[index] = value;
        return value;
    }

  public:
    BinaryReader(NSData *data, NSUInteger opts)
        : bytes((const uint8_t *)data.bytes), size(data.length), options(opts) {
        if (size < 40 || memcmp(bytes, "bplist00", 8))
            fail("Invalid binary property-list header");
        size_t trailer = size - 32;
        offsetBytes = bytes[trailer + 6];
        refBytes = bytes[trailer + 7];
        uint64_t n = uintAt(trailer + 8, 8, size);
        root = uintAt(trailer + 16, 8, size);
        table = uintAt(trailer + 24, 8, size);
        if (!n || root >= n || !offsetBytes || offsetBytes > 8 || !refBytes || refBytes > 8 ||
            table < 8 || table > trailer || n > (trailer - table) / offsetBytes)
            fail("Invalid binary property-list trailer");
        offsets.reserve(n);
        memo.resize(n);
        active.resize(n);
        for (uint64_t i = 0; i < n; i++) {
            uint64_t here = uintAt(table + i * offsetBytes, offsetBytes, trailer);
            if (here < 8 || here >= table)
                fail("Object offset falls outside its table");
            offsets.push_back(here);
        }
    }
    id read() {
        return decode(root, 0);
    }
};
class BinaryWriter {
    struct Object {
        id value;
        std::vector<size_t> refs;
    };
    std::vector<Object> nodes;
    std::unordered_map<id, size_t> ids;
    std::unordered_set<id> path;
    std::vector<uint8_t> bytes;
    static unsigned width(uint64_t n) {
        return n <= 255 ? 1 : n <= 65535 ? 2 : n <= UINT32_MAX ? 4 : 8;
    }
    static uint8_t power(unsigned n) {
        return n == 1 ? 0 : n == 2 ? 1 : n == 4 ? 2 : 3;
    }
    void big(uint64_t n, unsigned w) {
        for (unsigned i = w; i; i--)
            bytes.push_back(uint8_t(n >> (8 * (i - 1))));
    }
    void header(uint8_t type, size_t n) {
        if (n < 15)
            bytes.push_back(type | n);
        else {
            bytes.push_back(type | 15);
            auto w = width(n);
            bytes.push_back(16 | power(w));
            big(n, w);
        }
    }
    size_t collect(id o) {
        if (!o || path.count(o))
            fail("Cyclic property list");
        auto existing = ids.find(o);
        if (existing != ids.end())
            return existing->second;
        OnPath guard(path, o);
        size_t i = nodes.size();
        ids.emplace(o, i);
        nodes.push_back({o, {}});
        std::vector<size_t> refs;
        if ([o isKindOfClass:NSDictionary.class]) {
            NSArray *keys = [o allKeys];
            for (id key in keys)
                if (![key isKindOfClass:NSString.class])
                    fail("Property-list keys must be strings");
            keys = [keys sortedArrayUsingSelector:@selector(compare:)];
            for (id k in keys)
                refs.push_back(collect(k));
            for (id k in keys)
                refs.push_back(collect([o objectForKey:k]));
        } else if ([o isKindOfClass:NSArray.class])
            for (id child in o)
                refs.push_back(collect(child));
        nodes[i].refs = std::move(refs);
        return i;
    }
    void record(const Object &n, unsigned refWidth) {
        id o = n.value;
        if ([o isKindOfClass:NSString.class]) {
            auto u = units(o);
            bool ascii = true;
            for (auto c : u)
                if (c > 127) {
                    ascii = false;
                    break;
                }
            header(ascii ? 0x50 : 0x60, u.size());
            for (auto c : u)
                big(c, ascii ? 1 : 2);
        } else if ([o isKindOfClass:NSData.class]) {
            NSData *d = o;
            header(0x40, d.length);
            if (d.length) {
                auto p = (const uint8_t *)d.bytes;
                bytes.insert(bytes.end(), p, p + d.length);
            }
        } else if ([o isKindOfClass:NSNumber.class]) {
            NSNumber *num = o;
            char type = num.objCType[0];
            if ([num mineIsBoolean])
                bytes.push_back(num.boolValue ? 9 : 8);
            else if (type == 'f' || type == 'd') {
                double v = num.doubleValue;
                uint64_t bits;
                memcpy(&bits, &v, 8);
                bytes.push_back(0x23);
                big(bits, 8);
            } else {
                uint64_t v = num.unsignedLongLongValue;
                bool unsignedType = strchr("CSILQ", type);
                if (unsignedType && v > INT64_MAX) {
                    bytes.push_back(0x14);
                    big(0, 8);
                    big(v, 8);
                } else {
                    unsigned w = width(v);
                    bytes.push_back(16 | power(w));
                    big(v, w);
                }
            }
        } else if ([o isKindOfClass:NSDate.class]) {
            double v = [(NSDate *)o timeIntervalSinceReferenceDate];
            uint64_t bits;
            memcpy(&bits, &v, 8);
            bytes.push_back(0x33);
            big(bits, 8);
        } else if ([o isKindOfClass:MinePlistUID.class]) {
            uint64_t uid = [(MinePlistUID *)o value];
            unsigned w = width(uid);
            bytes.push_back(0x80 | (w - 1));
            big(uid, w);
        } else if ([o isKindOfClass:NSArray.class] || [o isKindOfClass:NSDictionary.class]) {
            header([o isKindOfClass:NSArray.class] ? 0xa0 : 0xd0, [o count]);
            for (auto ref : n.refs)
                big(ref, refWidth);
        } else {
            fail("Unsupported property-list object");
        }
    }

  public:
    NSData *write(id root) {
        collect(root);
        const char *magic = "bplist00";
        bytes.assign(magic, magic + 8);
        std::vector<uint64_t> offsets;
        unsigned refWidth = width(nodes.size() - 1);
        for (auto &n : nodes) {
            offsets.push_back(bytes.size());
            record(n, refWidth);
        }
        size_t table = bytes.size();
        unsigned offsetWidth = width(table);
        for (auto o : offsets)
            big(o, offsetWidth);
        big(0, 6);
        bytes.push_back(offsetWidth);
        bytes.push_back(refWidth);
        big(nodes.size(), 8);
        big(0, 8);
        big(table, 8);
        return [NSData dataWithBytes:bytes.data() length:bytes.size()];
    }
};
} // namespace mine::serialization
