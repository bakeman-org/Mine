/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#import "MineLayoutPrivate.h"
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <string>
#include <vector>

namespace {
struct Predicate {
    NSInteger relation = NSLayoutRelationEqual;
    std::string value;
    float priority = 1000;
};
class VisualFormat {
    std::string text;
    size_t at = 0;
    NSDictionary *metrics, *views;
    NSMutableArray *constraints;
    std::vector<id> sequence;
    bool vertical = false, rtl = false;
    NSUInteger options;
    [[noreturn]] void bad() const {
        mineRaise(NSInvalidArgumentException,
                  @"Malformed visual layout format or unknown metric/view");
    }
    void space() {
        while (at < text.size() && std::isspace((unsigned char)text[at]))
            ++at;
    }
    char peek() {
        space();
        return at < text.size() ? text[at] : 0;
    }
    bool take(char expected) {
        if (peek() != expected)
            return false;
        ++at;
        return true;
    }
    void need(char c) {
        if (!take(c))
            bad();
    }
    std::string token(const char *ends) {
        space();
        size_t start = at;
        while (at < text.size() && !strchr(ends, text[at]) &&
               !std::isspace((unsigned char)text[at]))
            ++at;
        if (start == at)
            bad();
        return text.substr(start, at - start);
    }
    static NSString *key(const std::string &s) {
        return [NSString stringWithUTF8String:s.c_str()];
    }
    double number(const std::string &s) const {
        id metric = metrics[key(s)];
        if (metric)
            return [metric doubleValue];
        char *end = nullptr;
        double n = std::strtod(s.c_str(), &end);
        if (end == s.c_str() || *end || !std::isfinite(n))
            bad();
        return n;
    }
    Predicate predicate(const char *terminators) {
        Predicate p;
        space();
        if (!text.compare(at, 2, "=="))
            at += 2;
        else if (!text.compare(at, 2, ">=")) {
            p.relation = 1;
            at += 2;
        } else if (!text.compare(at, 2, "<=")) {
            p.relation = -1;
            at += 2;
        }
        std::string ends = std::string(terminators) + "@";
        p.value = token(ends.c_str());
        if (take('@'))
            p.priority = (float)number(token(terminators));
        return p;
    }
    void emit(id first, NSInteger a, NSInteger relation, id second, NSInteger b,
              double constant, float priority) {
        NSLayoutConstraint *c = [NSLayoutConstraint constraintWithItem:first
                                                             attribute:a
                                                             relatedBy:relation
                                                                toItem:second
                                                             attribute:b
                                                            multiplier:1
                                                              constant:constant];
        c.priority = priority;
        [constraints addObject:c];
    }
    id view() {
        need('[');
        std::string name = token("(]");
        id v = views[key(name)];
        if (!mine_layout_valid_item(v))
            bad();
        sequence.push_back(v);
        if (take('(')) {
            do {
                Predicate pred = predicate(",)");
                id related = views[key(pred.value)];
                if (related && !mine_layout_valid_item(related))
                    bad();
                int dim = vertical ? NSLayoutAttributeHeight : NSLayoutAttributeWidth;
                emit(v, dim, pred.relation, related, related ? dim : 0,
                     related ? 0 : number(pred.value), pred.priority);
            } while (take(','));
            need(')');
        }
        need(']');
        return v;
    }

  public:
    VisualFormat(NSString *format, NSUInteger opts, NSDictionary *values, NSDictionary *objects)
        : text(format.UTF8String ?: ""), metrics(values), views(objects),
          constraints([NSMutableArray array]), options(opts) {}
    NSArray *parse() {
        space();
        if (!text.compare(at, 2, "V:")) {
            vertical = true;
            at += 2;
        } else if (!text.compare(at, 2, "H:"))
            at += 2;
        rtl = !vertical && (options & (3 << 16)) == NSLayoutFormatDirectionRightToLeft;
        NSInteger leading = vertical ? NSLayoutAttributeTop
                            : rtl    ? NSLayoutAttributeRight
                                     : NSLayoutAttributeLeft;
        NSInteger trailing = vertical ? NSLayoutAttributeBottom
                             : rtl    ? NSLayoutAttributeLeft
                                      : NSLayoutAttributeRight;
        bool edge = take('|');
        id previous = edge ? nil : view();
        while (peek()) {
            Predicate spacing;
            double gap = 0;
            if (take('-')) {
                if (peek() == '[' || peek() == '|')
                    gap = 8;
                else {
                    if (take('(')) {
                        spacing = predicate(")");
                        need(')');
                    } else
                        spacing = predicate("-");
                    gap = number(spacing.value);
                    need('-');
                }
            }
            id current = nil;
            bool finalEdge = take('|');
            if (!finalEdge)
                current = view();
            if (edge && finalEdge)
                bad();
            id first = finalEdge ? mine_layout_parent_item(previous) : current,
                   second = edge ? mine_layout_parent_item(current) : previous;
            if (!first || !second)
                bad();
            NSInteger relation = rtl ? -spacing.relation : spacing.relation;
            emit(first, finalEdge ? trailing : leading, relation, second, edge ? leading : trailing,
                 rtl ? -gap : gap, spacing.priority);
            edge = false;
            previous = current;
            if (finalEdge) {
                if (peek())
                    bad();
                break;
            }
        }
        if (sequence.empty())
            bad();
        for (int attr = NSLayoutAttributeLeft; attr <= NSLayoutAttributeFirstBaseline; attr++)
            if (options & (1UL << attr)) {
                for (size_t i = 1; i < sequence.size(); i++)
                    emit(sequence[i], attr, 0, sequence.front(), attr, 0, 1000);
            }
        return [[constraints copy] autorelease];
    }
};
} // namespace
@implementation NSLayoutConstraint (MineVisualFormat)
+ (NSArray *)constraintsWithVisualFormat:(NSString *)format
                                 options:(NSUInteger)opts
                                 metrics:(NSDictionary *)metrics
                                   views:(NSDictionary *)views {
    return VisualFormat(format, opts, metrics, views).parse();
}
@end
