/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#include <Block.h>
#import <Foundation/NSCharacterSet.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSComparisonPredicate.h>
#import <objc/message.h>
#include <string.h>
#include <string>
#include <string_view>
#include <errno.h>
namespace {
using View = std::string_view;
enum class Op {
    literal,
    path,
    variable,
    aggregate,
    index,
    truth,
    conjunction,
    disjunction,
    negate,
    compare
};
enum class Quantifier { one, any, all, none };
enum class Token {
    end,
    word,
    literal,
    argument,
    path,
    relation,
    open,
    close,
    brace,
    endBrace,
    comma,
    flags
};
NSString *str(View s) {
    return [[[NSString alloc] initWithBytes:s.data() length:s.size()
                                   encoding:NSUTF8StringEncoding] autorelease];
}
[[noreturn]] void bad(NSString *reason) {
    mineRaise(NSInvalidArgumentException, reason);
}
bool isDigit(char c) {
    return c >= '0' && c <= '9';
}
bool wordByte(unsigned char c) {
    return c >= 128 || (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || isDigit(c) || c == '_' ||
           c == '.' || c == '$' || c == '@';
}
id unnull(id obj) {
    return obj == NSNull.null ? nil : obj;
}
bool collection(id v) {
    return [v isKindOfClass:NSArray.class] || [v isKindOfClass:NSSet.class] ||
           [v isKindOfClass:NSDictionary.class];
}
bool same(id a, id b, NSUInteger flags) {
    a = unnull(a);
    b = unnull(b);
    if (a == b)
        return true;
    if ([a isKindOfClass:NSString.class] && [b isKindOfClass:NSString.class])
        return [(NSString *)a compare:b options:(NSStringCompareOptions)flags] == NSOrderedSame;
    return [a isEqual:b];
}
NSComparisonResult order(id a, id b, NSUInteger flags) {
    if ([a isKindOfClass:NSString.class] && [b isKindOfClass:NSString.class])
        return [(NSString *)a compare:b options:(NSStringCompareOptions)flags];
    if (![a respondsToSelector:@selector(compare:)])
        bad(@"Predicate operands cannot be ordered");
    return ((NSComparisonResult (*)(id, SEL, id))objc_msgSend)(a, @selector(compare:), b);
}
NSString *stripMarks(NSString *s) {
    return [[s.decomposedStringWithCanonicalMapping
        componentsSeparatedByCharactersInSet:NSCharacterSet.nonBaseCharacterSet]
        componentsJoinedByString:@""];
}
bool pattern(NSString *s, NSString *expression, NSUInteger flags, bool wildcard) {
    if (flags & NSDiacriticInsensitiveSearch) {
        s = stripMarks(s);
        expression = stripMarks(expression);
    }
    NSMutableString *regex = [NSMutableString stringWithString:@"\\A(?:"];
    if (wildcard) {
        for (NSUInteger i = 0; i < expression.length; i++) {
            unichar c = [expression characterAtIndex:i];
            if (c == '*')
                [regex appendString:@"(?s:.*)"];
            else if (c == '?')
                [regex appendString:@"(?s:.)"];
            else {
                if (c < 128 && strchr("[](){}.^$|+-\\", c))
                    [regex appendString:@"\\"];
                [regex appendString:[expression substringWithRange:NSMakeRange(i, 1)]];
            }
        }
    } else
        [regex appendString:expression];
    [regex appendString:@")\\z"];
    return [s rangeOfString:regex
                    options:(NSStringCompareOptions)(NSRegularExpressionSearch |
                                                     (flags & NSCaseInsensitiveSearch))]
               .location != NSNotFound;
}
bool contains(id values, id value, NSUInteger flags) {
    if ([values isKindOfClass:NSString.class] && [value isKindOfClass:NSString.class])
        return ![(NSString *)value length] ||
               [(NSString *)values rangeOfString:value options:(NSStringCompareOptions)flags].location != NSNotFound;
    if (collection(values))
        for (id member in values)
            if (same(member, value, flags))
                return true;
    return false;
}
bool compare(id a, id b, NSString *op, NSUInteger flags) {
    if ([op isEqual:@"="] || [op isEqual:@"=="])
        return same(a, b, flags);
    if ([op isEqual:@"!="] || [op isEqual:@"<>"])
        return !same(a, b, flags);
    if ([op isEqual:@"IN"])
        return contains(b, a, flags);
    if ([op isEqual:@"CONTAINS"])
        return contains(a, b, flags);
    a = unnull(a);
    b = unnull(b);
    if (!a || !b)
        return false;
    if ([op isEqual:@"BETWEEN"]) {
        if (![b isKindOfClass:NSArray.class] || [b count] != 2)
            bad(@"BETWEEN expects two limits");
        return order(a, [b objectAtIndex:0], flags) != NSOrderedAscending &&
               order(a, [b objectAtIndex:1], flags) != NSOrderedDescending;
    }
    if ([op isEqual:@"BEGINSWITH"] || [op isEqual:@"ENDSWITH"] || [op isEqual:@"LIKE"] ||
        [op isEqual:@"MATCHES"]) {
        if (![a isKindOfClass:NSString.class] || ![b isKindOfClass:NSString.class])
            return false;
        if ([op isEqual:@"LIKE"] || [op isEqual:@"MATCHES"])
            return pattern(a, b, flags, [op isEqual:@"LIKE"]);
        return ![b length] ||
               [(NSString *)a rangeOfString:b
                                    options:(NSStringCompareOptions)(
                                        flags | NSAnchoredSearch |
                                        ([op isEqual:@"ENDSWITH"] ? NSBackwardsSearch : 0))]
                       .location != NSNotFound;
    }
    auto result = order(a, b, flags);
    if ([op isEqual:@"<"])
        return result < 0;
    if ([op isEqual:@">"])
        return result > 0;
    if ([op isEqual:@"<="] || [op isEqual:@"=<"])
        return result <= 0;
    return result >= 0;
}
} // namespace
@interface MinePredicateNode : NSObject {
  @public
    Op op;
    Quantifier quantifier;
    NSUInteger flags;
    id value;
    NSArray *children;
}
+ (instancetype)node:(Op)op value:(id)v children:(NSArray *)nodes;
- (id)eval:(id)object bindings:(NSDictionary *)bindings;
- (NSString *)formatWithBindings:(NSDictionary *)bindings;
@end
@implementation MinePredicateNode
+ (instancetype)node:(Op)kind value:(id)v children:(NSArray *)nodes {
    MinePredicateNode *n = [[[self alloc] init] autorelease];
    n->op = kind;
    n->value = [v retain];
    n->children = [nodes copy];
    return n;
}
- (id)eval:(id)obj bindings:(NSDictionary *)vars {
    switch (op) {
    case Op::literal:
        return unnull(value);
    case Op::path: {
        if (![value caseInsensitiveCompare:@"SELF"])
            return obj;
        NSString *path = [value hasPrefix:@"SELF."] || [value hasPrefix:@"self."]
                             ? [value substringFromIndex:5]
                             : value;
        return [obj valueForKeyPath:path];
    }
    case Op::variable: {
        NSRange dot = [value rangeOfString:@"." options:NSLiteralSearch];
        NSString *key = dot.location == NSNotFound ? value : [value substringToIndex:dot.location];
        id v = [vars objectForKey:key];
        return dot.location == NSNotFound
                   ? unnull(v)
                   : [v valueForKeyPath:[value substringFromIndex:dot.location + 1]];
    }
    case Op::aggregate: {
        NSMutableArray *a = [NSMutableArray array];
        for (MinePredicateNode *n in children)
            [a addObject:[n eval:obj bindings:vars] ?: [NSNull null]];
        return a;
    }
    case Op::index: {
        id array = unnull([children[0] eval:obj bindings:vars]);
        if (!array) return nil;
        if (![array isKindOfClass:NSArray.class]) bad(@"Predicate index requires an array");
        return [array objectAtIndex:[value unsignedIntegerValue]];
    }
    case Op::truth: {
        id v = [children[0] eval:obj bindings:vars];
        return @((BOOL)([v respondsToSelector:@selector(boolValue)] ? [v boolValue] : v != nil));
    }
    case Op::negate:
        return @((BOOL) ![[children[0] eval:obj bindings:vars] boolValue]);
    case Op::conjunction:
    case Op::disjunction: {
        BOOL andOp = op == Op::conjunction;
        for (MinePredicateNode *node in children)
            if ([[node eval:obj bindings:vars] boolValue] != andOp)
                return @((BOOL)!andOp);
        return @(andOp);
    }
    case Op::compare: {
        id lhs = [children[0] eval:obj bindings:vars], rhs = [children[1] eval:obj bindings:vars];
        if (quantifier == Quantifier::one)
            return @((BOOL)compare(lhs, rhs, value, flags));
        if (lhs && !collection(lhs))
            bad(@"Predicate quantifier requires a collection");
        for (id member in lhs) {
            bool matched = compare(member, rhs, value, flags);
            if (quantifier == Quantifier::all && !matched)
                return @NO;
            if (quantifier != Quantifier::all && matched)
                return @((BOOL)(quantifier == Quantifier::any));
        }
        return @((BOOL)(quantifier != Quantifier::any));
    }
    }
}
- (void)dealloc {
    [children release];
    [value release];
    [super dealloc];
}
- (NSString *)formatWithBindings:(NSDictionary *)vars {
    if (op == Op::literal || (op == Op::variable && vars[value])) {
        id v = op == Op::literal ? value : vars[value];
        if (!v || v == NSNull.null)
            return @"nil";
        if ([v isKindOfClass:NSString.class]) {
            NSString *escaped = [[v stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"]
                stringByReplacingOccurrencesOfString:@"'"
                                          withString:@"\\'"];
            return [NSString stringWithFormat:@"'%@'", escaped];
        }
        return [v description];
    }
    if (op == Op::path)
        return value;
    if (op == Op::variable)
        return [@"$" stringByAppendingString:value];
    NSMutableArray *parts = [NSMutableArray array];
    for (MinePredicateNode *n in children)
        [parts addObject:[n formatWithBindings:vars]];
    if (op == Op::truth)
        return parts.firstObject;
    if (op == Op::aggregate)
        return [NSString stringWithFormat:@"{%@}", [parts componentsJoinedByString:@", "]];
    if (op == Op::index)
        return [NSString stringWithFormat:@"(%@)[%@]", parts[0], value];
    if (op == Op::negate)
        return [NSString stringWithFormat:@"NOT (%@)", parts.firstObject];
    if (op == Op::conjunction || op == Op::disjunction)
        return [NSString
            stringWithFormat:@"(%@)",
                             [parts componentsJoinedByString:op == Op::conjunction ? @" AND "
                                                                                   : @" OR "]];
    NSString *prefix = quantifier == Quantifier::any    ? @"ANY "
                       : quantifier == Quantifier::all  ? @"ALL "
                       : quantifier == Quantifier::none ? @"NONE "
                                                        : @"";
    NSString *options =
        flags ? (flags == (NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch) ? @"[cd]"
                 : flags & NSCaseInsensitiveSearch                                 ? @"[c]"
                                                                                   : @"[d]")
              : @"";
    return [NSString stringWithFormat:@"%@%@ %@%@ %@", prefix, parts[0], value, options, parts[1]];
}
@end
@interface NSExpression (MinePredicateNode)
+ (instancetype)mineExpressionWithType:(NSExpressionType)type node:(MinePredicateNode *)node;
- (MinePredicateNode *)mineNode;
@end
static NSExpression *expressionForNode(MinePredicateNode *node);

@implementation NSExpression {
    MinePredicateNode *_node;
}
+ (instancetype)mineExpressionWithType:(NSExpressionType)type node:(MinePredicateNode *)node {
    NSExpression *result=[[[self alloc] init] autorelease];
    result->_expressionType=type;
    result->_node=[node retain];
    return result;
}
+ (instancetype)expressionForConstantValue:(id)value {
    return [self mineExpressionWithType:NSConstantValueExpressionType
        node:[MinePredicateNode node:Op::literal value:value children:nil]];
}
+ (instancetype)expressionForEvaluatedObject {
    return [self mineExpressionWithType:NSEvaluatedObjectExpressionType
        node:[MinePredicateNode node:Op::path value:@"SELF" children:nil]];
}
+ (instancetype)expressionForVariable:(NSString *)name {
    if (!name.length) bad(@"An expression requires a variable name");
    return [self mineExpressionWithType:NSVariableExpressionType
        node:[MinePredicateNode node:Op::variable value:[[name copy] autorelease] children:nil]];
}
+ (instancetype)expressionForKeyPath:(NSString *)path {
    if (!path.length) bad(@"An expression requires a key path");
    return [self mineExpressionWithType:NSKeyPathExpressionType
        node:[MinePredicateNode node:Op::path value:[[path copy] autorelease] children:nil]];
}
+ (instancetype)expressionForAggregate:(NSArray<NSExpression *> *)expressions {
    NSMutableArray *nodes=[NSMutableArray arrayWithCapacity:expressions.count];
    for (NSExpression *expression in expressions) {
        if (![expression isKindOfClass:NSExpression.class] || !expression.mineNode)
            bad(@"An aggregate requires expressions");
        [nodes addObject:expression.mineNode];
    }
    return [self mineExpressionWithType:NSAggregateExpressionType
        node:[MinePredicateNode node:Op::aggregate value:nil children:nodes]];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSUInteger type=[coder decodeIntegerForKey:@"NSExpressionType"];
    id value=[coder decodeObjectForKey:@"NSExpressionValue"];
    MinePredicateNode *node=nil;
    if (type==NSConstantValueExpressionType) node=[MinePredicateNode node:Op::literal value:value children:nil];
    else if (type==NSEvaluatedObjectExpressionType) node=[MinePredicateNode node:Op::path value:@"SELF" children:nil];
    else if (type==NSVariableExpressionType && [value isKindOfClass:NSString.class])
        node=[MinePredicateNode node:Op::variable value:value children:nil];
    else if (type==NSKeyPathExpressionType && [value isKindOfClass:NSString.class])
        node=[MinePredicateNode node:Op::path value:value children:nil];
    else if (type==NSAggregateExpressionType && [value isKindOfClass:NSArray.class]) {
        NSMutableArray *nodes=[NSMutableArray arrayWithCapacity:[value count]];
        for (NSExpression *child in value) {
            if (![child isKindOfClass:NSExpression.class] || !child.mineNode) { [self release];return nil; }
            [nodes addObject:child.mineNode];
        }
        node=[MinePredicateNode node:Op::aggregate value:nil children:nodes];
    }
    else if (type==4 && [value isKindOfClass:NSDictionary.class]) {
        NSExpression *operand=value[@"MineIndexOperand"];
        NSNumber *index=value[@"MineIndex"];
        if ([operand isKindOfClass:NSExpression.class] && operand.mineNode &&
            [index isKindOfClass:NSNumber.class])
            node=[MinePredicateNode node:Op::index value:index children:@[operand.mineNode]];
    }
    if (!node) { [self release];return nil; }
    if ((self=[super init])) { _expressionType=type;_node=[node retain]; }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeInteger:_expressionType forKey:@"NSExpressionType"];
    id value=_node->op==Op::index ? @{@"MineIndexOperand":expressionForNode(_node->children[0]),
                                    @"MineIndex":_node->value} :
        _expressionType==NSAggregateExpressionType ? self.collection : _node->value;
    [coder encodeObject:value
                 forKey:@"NSExpressionValue"];
}
- (MinePredicateNode *)mineNode { return _node; }
- (id)constantValue { return _node && _expressionType==NSConstantValueExpressionType ? unnull(_node->value) : nil; }
- (NSString *)keyPath { return _expressionType==NSKeyPathExpressionType ? _node->value : nil; }
- (NSString *)variable { return _expressionType==NSVariableExpressionType ? _node->value : nil; }
- (id)collection {
    if (_expressionType!=NSAggregateExpressionType) return nil;
    NSMutableArray *expressions=[NSMutableArray arrayWithCapacity:_node->children.count];
    for (MinePredicateNode *child in _node->children)
        [expressions addObject:expressionForNode(child)];
    return [[expressions copy] autorelease];
}
- (id)expressionValueWithObject:(id)object context:(NSMutableDictionary *)context {
    return [_node eval:object bindings:context];
}
- (NSString *)description { return [_node formatWithBindings:nil]; }
- (id)copyWithZone:(NSZone *)zone { (void)zone;return [self retain]; }
- (void)dealloc { [_node release];[super dealloc]; }
@end

static NSString *comparisonOperator(NSPredicateOperatorType type) {
    static NSString *const operators[]={@"<",@"<=",@">",@">=",@"==",@"!=",@"MATCHES",@"LIKE",@"BEGINSWITH",@"ENDSWITH",@"IN"};
    if (type<sizeof(operators)/sizeof(*operators)) return operators[type];
    if (type==NSContainsPredicateOperatorType) return @"CONTAINS";
    if (type==NSBetweenPredicateOperatorType) return @"BETWEEN";
    return nil;
}
static NSExpression *expressionForNode(MinePredicateNode *node) {
    NSExpressionType type;
    switch (node->op) {
    case Op::literal: type=NSConstantValueExpressionType;break;
    case Op::variable: type=NSVariableExpressionType;break;
    case Op::aggregate: type=NSAggregateExpressionType;break;
    // Array indexing is a function expression; the public SDK currently
    // declares only the older expression constructors, so keep its ABI value.
    case Op::index: type=4;break;
    case Op::path:
        type=[node->value caseInsensitiveCompare:@"SELF"]==NSOrderedSame ? NSEvaluatedObjectExpressionType : NSKeyPathExpressionType;
        break;
    default: return nil;
    }
    return [NSExpression mineExpressionWithType:type node:node];
}

@interface NSComparisonPredicate (MinePredicateParser)
- (instancetype)mineInitWithNode:(MinePredicateNode *)node;
@end
namespace {
using Node = MinePredicateNode *;
using Argument = id (^)(NSString *);
class Parser {
    View input;
    size_t pos = 0;
    Token kind;
    id value = nil;
    Argument argument;
    unsigned depth = 0;
    void next() {
        while (pos < input.size() && (unsigned char)input[pos] <= 32)
            pos++;
        if (pos == input.size()) {
            kind = Token::end;
            value = nil;
            return;
        }
        size_t start = pos;
        char c = input[pos++];
        value = nil;
        switch (c) {
        case '(':
            kind = Token::open;
            return;
        case ')':
            kind = Token::close;
            return;
        case '{':
            kind = Token::brace;
            return;
        case '}':
            kind = Token::endBrace;
            return;
        case ',':
            kind = Token::comma;
            return;
        case '[': {
            auto end = input.find(']', pos);
            if (end == View::npos)
                bad(@"Unclosed predicate option");
            value = str(input.substr(pos, end - pos)).lowercaseString;
            pos = end + 1;
            kind = Token::flags;
            return;
        }
        case '%': {
            if (pos == input.size())
                bad(@"Missing predicate substitution");
            size_t b = pos;
            while (pos < input.size() && strchr("hlz", input[pos]))
                pos++;
            if (pos >= input.size() || !strchr("@Kdiufg", input[pos]))
                bad(@"Invalid predicate substitution");
            char spec = input[pos++];
            value = argument(str(input.substr(b, pos - b))) ?: NSNull.null;
            if (spec == 'K' && ![value isKindOfClass:NSString.class])
                bad(@"%K expects a key path");
            kind = spec == 'K' ? Token::path : Token::argument;
            return;
        }
        case '"':
        case '\'': {
            std::string out;
            while (pos < input.size()) {
                char b = input[pos++];
                if (b == c) {
                    if (pos < input.size() && input[pos] == c) {
                        out += c;
                        pos++;
                        continue;
                    }
                    value = str(out);
                    kind = Token::literal;
                    return;
                }
                if (b == '\\' && pos < input.size())
                    b = input[pos++];
                out += b;
            }
            bad(@"Unterminated predicate string");
        }
        case '!':
        case '<':
        case '>':
        case '=': {
            if (pos < input.size() && (input[pos] == '=' || (c == '<' && input[pos] == '>') ||
                                       (c == '=' && (input[pos] == '<' || input[pos] == '>'))))
                pos++;
            value = str(input.substr(start, pos - start));
            if ([value isEqual:@"!"]) {
                value = @"NOT";
                kind = Token::word;
            } else
                kind = Token::relation;
            return;
        }
        case '&':
        case '|': {
            if (pos >= input.size() || input[pos++] != c)
                bad(@"Invalid predicate connective");
            value = c == '&' ? @"AND" : @"OR";
            kind = Token::word;
            return;
        }
        default:
            break;
        }
        if (isDigit(c) || ((c == '-' || c == '+') && pos < input.size() && isDigit(input[pos])) ||
            (c == '.' && pos < input.size() && isDigit(input[pos]))) {
            const size_t digits = start + (c == '-' || c == '+');
            if (input[digits] == '0' && digits + 1 < input.size() &&
                (input[digits + 1] == 'x' || input[digits + 1] == 'X')) {
                pos = digits + 2;
                const size_t first = pos;
                while (pos < input.size() && (isDigit(input[pos]) ||
                    (input[pos] >= 'a' && input[pos] <= 'f') ||
                    (input[pos] >= 'A' && input[pos] <= 'F'))) ++pos;
                if (pos == first || (pos < input.size() && wordByte(input[pos])))
                    bad(@"Invalid hexadecimal predicate number");
                NSString *number = str(input.substr(digits, pos - digits));
                char *end = nullptr;
                errno = 0;
                unsigned long long magnitude = strtoull(number.UTF8String, &end, 16);
                if (errno == ERANGE || !end || *end ||
                    (c == '-' && magnitude > (UINT64_C(1) << 63)))
                    bad(@"Hexadecimal predicate number is out of range");
                value = c == '-' ? @((long long)(magnitude == (UINT64_C(1) << 63)
                    ? INT64_MIN : -(long long)magnitude)) :
                    magnitude <= INT64_MAX ? @((long long)magnitude) : @(magnitude);
                kind = Token::literal;
                return;
            }
            while (pos < input.size() && (isDigit(input[pos]) || strchr("eE.+-", input[pos])))
                pos++;
            NSString *n = str(input.substr(start, pos - start));
            const char *bytes = n.UTF8String;
            char *end = nullptr;
            if (strpbrk(bytes, ".eE")) {
                double x = strtod(bytes, &end);
                value = @(x);
            } else {
                errno = 0;
                if (*bytes == '-') value = @(strtoll(bytes, &end, 10));
                else {
                    unsigned long long x = strtoull(bytes, &end, 10);
                    value = x <= INT64_MAX ? @((long long)x) : @(x);
                }
                if (errno == ERANGE) bad(@"Predicate integer is out of range");
            }
            if (!end || *end)
                bad(@"Invalid predicate number");
            kind = Token::literal;
            return;
        }
        if (!wordByte(c))
            bad(@"Unexpected predicate character");
        while (pos < input.size() && wordByte(input[pos]))
            pos++;
        kind = Token::word;
        value = str(input.substr(start, pos - start));
    }
    bool word(NSString *s) const {
        return kind == Token::word && [(NSString *)value caseInsensitiveCompare:s] == NSOrderedSame;
    }
    Node postfix(Node result) {
        unsigned indices = 0;
        while (kind == Token::flags) {
            if (++indices > 256) bad(@"Predicate indexing is too deep");
            const char *bytes = [(NSString *)value UTF8String];
            if (!bytes || !*bytes) bad(@"Missing predicate array index");
            for (const char *p = bytes; *p; ++p)
                if (!isDigit(*p)) bad(@"Predicate array index must be a nonnegative integer");
            char *end = nullptr;
            errno = 0;
            unsigned long long index = strtoull(bytes, &end, 10);
            if (errno == ERANGE || !end || *end) bad(@"Predicate array index is out of range");
            result = [MinePredicateNode node:Op::index value:@(index) children:@[result]];
            next();
        }
        return result;
    }
    Node operand() {
        Node result = nil;
        if (kind == Token::open) {
            if (++depth > 256) bad(@"Predicate nesting is too deep");
            next();
            result = operand();
            if (kind != Token::close) bad(@"Missing expression parenthesis");
            --depth;
        } else if (kind == Token::brace) {
            if (++depth > 256)
                bad(@"Predicate nesting is too deep");
            next();
            NSMutableArray *args = [NSMutableArray array];
            if (kind != Token::endBrace) {
                for (;;) {
                    [args addObject:operand()];
                    if (kind != Token::comma)
                        break;
                    next();
                }
            }
            if (kind != Token::endBrace)
                bad(@"Malformed predicate aggregate");
            depth--;
            result = [MinePredicateNode node:Op::aggregate value:nil children:args];
        } else if (kind == Token::literal || kind == Token::argument)
            result = [MinePredicateNode node:Op::literal value:value children:nil];
        else if (kind == Token::path)
            result = [MinePredicateNode node:Op::path value:value children:nil];
        else if (kind == Token::word) {
            if (word(@"YES") || word(@"TRUE") || word(@"TRUEPREDICATE"))
                result = [MinePredicateNode node:Op::literal value:@YES children:nil];
            else if (word(@"NO") || word(@"FALSE") || word(@"FALSEPREDICATE"))
                result = [MinePredicateNode node:Op::literal value:@NO children:nil];
            else if (word(@"NIL") || word(@"NULL"))
                result = [MinePredicateNode node:Op::literal value:nil children:nil];
            else if ([(NSString *)value hasPrefix:@"$"])
                result = [MinePredicateNode node:Op::variable
                                           value:[value substringFromIndex:1]
                                        children:nil];
            else
                result = [MinePredicateNode node:Op::path value:value children:nil];
        } else
            bad(@"Missing predicate operand");
        next();
        return postfix(result);
    }
    bool comparisonToken() const {
        return kind == Token::relation || word(@"IN") || word(@"BETWEEN") || word(@"MATCHES") ||
            word(@"LIKE") || word(@"BEGINSWITH") || word(@"ENDSWITH") || word(@"CONTAINS");
    }
    Node comparison(Node lhs, Quantifier q) {
        if (comparisonToken()) {
            NSString *op = [value uppercaseString];
            next();
            NSUInteger flags = 0;
            if (kind == Token::flags) {
                for (NSUInteger i = 0; i < [value length]; i++) {
                    switch ([value characterAtIndex:i]) {
                    case 'c': flags |= NSCaseInsensitiveSearch;break;
                    case 'd': flags |= NSDiacriticInsensitiveSearch;break;
                    case 'n': break;
                    default: bad(@"Unknown predicate comparison option");
                    }
                }
                next();
            }
            Node rhs = operand();
            Node result = [MinePredicateNode node:Op::compare value:op children:@[lhs,rhs]];
            result->flags = flags;
            result->quantifier = q;
            return result;
        }
        if (q != Quantifier::one) bad(@"Quantifier requires a comparison");
        return [MinePredicateNode node:Op::truth value:nil children:@[lhs]];
    }
    Node primary() {
        if (++depth > 256)
            bad(@"Predicate nesting is too deep");
        Node result;
        if (word(@"NOT")) {
            next();
            result = [MinePredicateNode node:Op::negate value:nil children:@[ primary() ]];
        } else if (kind == Token::open) {
            next();
            result = disjunction();
            if (kind != Token::close)
                bad(@"Missing predicate parenthesis");
            next();
            if (kind == Token::flags || comparisonToken()) {
                // A parenthesized value remains a value when followed by an
                // index or comparison, rather than becoming its truth value.
                if (result->op == Op::truth) result = result->children[0];
                result = comparison(postfix(result), Quantifier::one);
            }
        } else {
            Quantifier q = Quantifier::one;
            if (word(@"ANY") || word(@"SOME"))
                q = Quantifier::any;
            else if (word(@"ALL"))
                q = Quantifier::all;
            else if (word(@"NONE"))
                q = Quantifier::none;
            if (q != Quantifier::one)
                next();
            Node lhs = operand();
            result = comparison(lhs, q);
        }
        depth--;
        return result;
    }
    Node conjunction() {
        Node first = primary();
        if (!word(@"AND"))
            return first;
        NSMutableArray *parts = [NSMutableArray arrayWithObject:first];
        do {
            next();
            [parts addObject:primary()];
        } while (word(@"AND"));
        return [MinePredicateNode node:Op::conjunction value:nil children:parts];
    }
    Node disjunction() {
        Node first = conjunction();
        if (!word(@"OR"))
            return first;
        NSMutableArray *parts = [NSMutableArray arrayWithObject:first];
        do {
            next();
            [parts addObject:conjunction()];
        } while (word(@"OR"));
        return [MinePredicateNode node:Op::disjunction value:nil children:parts];
    }

  public:
    Parser(NSString *s, Argument arg)
        : input(s.UTF8String ?: "", [s lengthOfBytesUsingEncoding:NSUTF8StringEncoding]),
          argument(arg) {
        if (!s)
            bad(@"Missing predicate format");
        next();
    }
    Node parse() {
        Node n = disjunction();
        if (kind != Token::end)
            bad(@"Unexpected text following predicate");
        return n;
    }
};
} // namespace
@implementation NSPredicate {
    MinePredicateNode *_node;
    BOOL (^_block)(id, NSDictionary *);
    NSString *_format;
    NSDictionary *_bindings;
}
+ (instancetype)predicateWithValue:(BOOL)b {
    NSPredicate *p = [[[self alloc] init] autorelease];
    p->_node = [[MinePredicateNode node:Op::literal value:@(b) children:nil] retain];
    p->_format = [(b ? @"TRUEPREDICATE" : @"FALSEPREDICATE") copy];
    return p;
}
+ (NSPredicate *)predicateWithBlock:(BOOL (^)(id, NSDictionary<NSString *, id> *))b {
    if (!b)
        bad(@"Missing predicate block");
    NSPredicate *p = [[[self alloc] init] autorelease];
    p->_block = Block_copy(b);
    p->_format = [@"BLOCKPREDICATE" copy];
    return p;
}
+ (NSPredicate *)minePredicateWithNode:(MinePredicateNode *)root format:(NSString *)format {
    if (self==NSPredicate.class && root->op==Op::compare && root->quantifier!=Quantifier::none)
        return [[[NSComparisonPredicate alloc] mineInitWithNode:root] autorelease];
    if (self==NSPredicate.class && (root->op==Op::conjunction || root->op==Op::disjunction || root->op==Op::negate)) {
        NSMutableArray *children=[NSMutableArray arrayWithCapacity:root->children.count];
        for (MinePredicateNode *child in root->children)
            [children addObject:[self minePredicateWithNode:child format:[child formatWithBindings:nil]]];
        NSCompoundPredicateType type=root->op==Op::conjunction ? NSAndPredicateType :
            root->op==Op::disjunction ? NSOrPredicateType : NSNotPredicateType;
        return [[[NSCompoundPredicate alloc] initWithType:type subpredicates:children] autorelease];
    }
    NSPredicate *p = [[[self alloc] init] autorelease];
    p->_node = [root retain];
    p->_format = [format copy];
    return p;
}
+ (NSPredicate *)mineFormat:(NSString *)s argument:(Argument)arg {
    return [self minePredicateWithNode:Parser(s,arg).parse() format:s];
}
+ (NSPredicate *)predicateWithFormat:(NSString *)s argumentArray:(NSArray *)args {
    __block NSUInteger i = 0;
    return [self mineFormat:s
                   argument:^id(NSString *spec) {
                     if (i >= args.count)
                         bad(@"Too few predicate arguments");
                     return args[i++];
                   }];
}
- (instancetype)initWithFormat:(NSString *)format arguments:(va_list)arguments {
    @try { return [[[self class] predicateWithFormat:format arguments:arguments] retain]; }
    @finally { [self release]; }
}
+ (NSPredicate *)predicateWithFormat:(NSString *)s arguments:(va_list)args {
    va_list copy;
    va_copy(copy, args);
    va_list *cursor = &copy;
    @try {
        return [self mineFormat:s
                       argument:^id(NSString *spec) {
                         const char *f = spec.UTF8String;
                         if (*f == '@' || *f == 'K')
                             return va_arg(*cursor, id);
                         char c = f[strlen(f) - 1];
                         if (c == 'f' || c == 'g')
                             return @(va_arg(*cursor, double));
                         bool wide = *f == 'l' || *f == 'z';
                         if (c == 'u') {
                             if (!strncmp(f, "ll", 2))
                                 return @(va_arg(*cursor, unsigned long long));
                             if (wide)
                                 return @(va_arg(*cursor, unsigned long));
                             return @(va_arg(*cursor, unsigned));
                         }
                         if (!strncmp(f, "ll", 2))
                             return @(va_arg(*cursor, long long));
                         if (wide)
                             return @(va_arg(*cursor, long));
                         return @(va_arg(*cursor, int));
                       }];
    } @finally {
        va_end(copy);
    }
}
+ (NSPredicate *)predicateWithFormat:(NSString *)s, ... {
    va_list args;
    va_start(args, s);
    @try {
        return [self predicateWithFormat:s arguments:args];
    } @finally {
        va_end(args);
    }
}
- (NSString *)predicateFormat {
    return _node && _node->op != Op::literal ? [_node formatWithBindings:_bindings] : _format;
}
- (NSString *)description {
    return self.predicateFormat;
}
- (BOOL)evaluateWithObject:(id)o {
    return [self evaluateWithObject:o substitutionVariables:nil];
}
- (BOOL)evaluateWithObject:(id)o substitutionVariables:(NSDictionary *)vars {
    NSDictionary *bindings = _bindings;
    if (vars.count && _bindings.count) {
        NSMutableDictionary *m = [NSMutableDictionary dictionaryWithDictionary:_bindings];
        [m addEntriesFromDictionary:vars];
        bindings = m;
    } else if (vars)
        bindings = vars;
    return _block ? _block(o, bindings) : [[_node eval:o bindings:bindings] boolValue];
}
- (NSPredicate *)predicateWithSubstitutionVariables:(NSDictionary *)vars {
    NSPredicate *p = [[[NSPredicate alloc] init] autorelease];
    p->_node = [_node retain];
    if (_block)
        p->_block = Block_copy(_block);
    p->_format = [_format copy];
    NSMutableDictionary *merged = [NSMutableDictionary dictionaryWithDictionary:_bindings ?: @{}];
    if (vars)
        [merged addEntriesFromDictionary:vars];
    p->_bindings = [merged copy];
    return p;
}
- (id)copyWithZone:(NSZone *)zone {
    return [self retain];
}
- (void)dealloc {
    [_node release];
    [_format release];
    [_bindings release];
    if (_block)
        Block_release(_block);
    [super dealloc];
}
@end
@implementation NSComparisonPredicate {
    MinePredicateNode *_comparison;
    NSDictionary *_comparisonBindings;
}
+ (NSPredicate *)predicateWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right
                                     modifier:(NSComparisonPredicateModifier)modifier
                                         type:(NSPredicateOperatorType)type options:(NSComparisonPredicateOptions)options {
    return [[[self alloc] initWithLeftExpression:left rightExpression:right modifier:modifier
                                           type:type options:options] autorelease];
}
+ (NSPredicate *)predicateWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right
                               customSelector:(SEL)selector {
    return [[[self alloc] initWithLeftExpression:left rightExpression:right customSelector:selector] autorelease];
}
- (instancetype)initWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right
                               modifier:(NSComparisonPredicateModifier)modifier
                                   type:(NSPredicateOperatorType)type options:(NSComparisonPredicateOptions)options {
    NSString *operation=comparisonOperator(type);
    if (!left.mineNode || !right.mineNode || !operation || modifier>NSAnyPredicateModifier) {
        [self release];bad(@"Invalid comparison predicate");
    }
    if ((self=[super init])) {
        _leftExpression=[left retain];_rightExpression=[right retain];
        _comparisonPredicateModifier=modifier;_predicateOperatorType=type;_options=options;
        _comparison=[[MinePredicateNode node:Op::compare value:operation
                                    children:@[left.mineNode,right.mineNode]] retain];
        _comparison->quantifier=modifier==NSAllPredicateModifier ? Quantifier::all :
            modifier==NSAnyPredicateModifier ? Quantifier::any : Quantifier::one;
        _comparison->flags=(options&NSCaseInsensitivePredicateOption ? NSCaseInsensitiveSearch : 0) |
            (options&NSDiacriticInsensitivePredicateOption ? NSDiacriticInsensitiveSearch : 0);
    }
    return self;
}
- (instancetype)initWithLeftExpression:(NSExpression *)left rightExpression:(NSExpression *)right
                         customSelector:(SEL)selector {
    if (!left.mineNode || !right.mineNode || !selector || !sel_getName(selector) ||
        !strchr(sel_getName(selector),':') || strchr(strchr(sel_getName(selector),':')+1,':')) {
        [self release];bad(@"Invalid custom comparison predicate");
    }
    if ((self=[super init])) {
        _leftExpression=[left retain];_rightExpression=[right retain];
        _predicateOperatorType=NSCustomSelectorPredicateOperatorType;_customSelector=selector;
    }
    return self;
}
- (instancetype)mineInitWithNode:(MinePredicateNode *)node {
    NSPredicateOperatorType type=NSEqualToPredicateOperatorType;
    NSString *operation=node->value;
    if ([operation isEqual:@"<>"]) operation=@"!=";
    else if ([operation isEqual:@"=<"]) operation=@"<=";
    else if ([operation isEqual:@"=>"]) operation=@">=";
    for (NSPredicateOperatorType i=0;i<=NSBetweenPredicateOperatorType;++i) {
        if ([operation isEqual:comparisonOperator(i)]) { type=i;break; }
    }
    NSComparisonPredicateModifier modifier=node->quantifier==Quantifier::all ? NSAllPredicateModifier :
        node->quantifier==Quantifier::any ? NSAnyPredicateModifier : NSDirectPredicateModifier;
    NSComparisonPredicateOptions options=(node->flags&NSCaseInsensitiveSearch ? NSCaseInsensitivePredicateOption : 0) |
        (node->flags&NSDiacriticInsensitiveSearch ? NSDiacriticInsensitivePredicateOption : 0);
    return [self initWithLeftExpression:expressionForNode(node->children[0])
                        rightExpression:expressionForNode(node->children[1]) modifier:modifier type:type options:options];
}
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary *)variables {
    NSDictionary *context=variables ?: _comparisonBindings;
    if (variables.count && _comparisonBindings.count) {
        NSMutableDictionary *merged=[NSMutableDictionary dictionaryWithDictionary:_comparisonBindings];
        [merged addEntriesFromDictionary:variables];context=merged;
    }
    if (_comparison) return [[_comparison eval:object bindings:context] boolValue];
    id left=[_leftExpression.mineNode eval:object bindings:context];
    id right=[_rightExpression.mineNode eval:object bindings:context];
    return left ? ((BOOL (*)(id,SEL,id))objc_msgSend)(left,_customSelector,right) : NO;
}
- (NSPredicate *)predicateWithSubstitutionVariables:(NSDictionary *)variables {
    NSComparisonPredicate *copy=_comparison ? [[NSComparisonPredicate alloc]
        initWithLeftExpression:_leftExpression rightExpression:_rightExpression modifier:_comparisonPredicateModifier
        type:_predicateOperatorType options:_options] : [[NSComparisonPredicate alloc]
        initWithLeftExpression:_leftExpression rightExpression:_rightExpression customSelector:_customSelector];
    NSMutableDictionary *context=[NSMutableDictionary dictionaryWithDictionary:_comparisonBindings ?: @{}];
    if (variables) [context addEntriesFromDictionary:variables];
    copy->_comparisonBindings=[context copy];
    return [copy autorelease];
}
- (NSString *)predicateFormat {
    if (_comparison) return [_comparison formatWithBindings:_comparisonBindings];
    return [NSString stringWithFormat:@"%@ %@ %@",_leftExpression,NSStringFromSelector(_customSelector),_rightExpression];
}
- (void)dealloc {
    [_leftExpression release];[_rightExpression release];[_comparison release];[_comparisonBindings release];[super dealloc];
}
@end
@implementation NSCompoundPredicate
- (instancetype)initWithType:(NSUInteger)t subpredicates:(NSArray *)p {
    if (t > NSOrPredicateType || (t == NSNotPredicateType && p.count != 1)) {
        [self release];
        bad(@"Invalid compound predicate");
    }
    if ((self = [super init])) {
        _compoundPredicateType = t;
        _subpredicates = [p copy];
    }
    return self;
}
+ (instancetype)andPredicateWithSubpredicates:(NSArray *)a {
    return [[[self alloc] initWithType:NSAndPredicateType subpredicates:a] autorelease];
}
+ (instancetype)orPredicateWithSubpredicates:(NSArray *)a {
    return [[[self alloc] initWithType:NSOrPredicateType subpredicates:a] autorelease];
}
+ (instancetype)notPredicateWithSubpredicate:(NSPredicate *)p {
    return [[[self alloc] initWithType:NSNotPredicateType subpredicates:@[ p ]] autorelease];
}
- (BOOL)evaluateWithObject:(id)o substitutionVariables:(NSDictionary *)vars {
    if (_compoundPredicateType == NSNotPredicateType)
        return ![[_subpredicates firstObject] evaluateWithObject:o substitutionVariables:vars];
    BOOL andOp = _compoundPredicateType == NSAndPredicateType;
    for (NSPredicate *p in _subpredicates)
        if ([p evaluateWithObject:o substitutionVariables:vars] != andOp)
            return !andOp;
    return andOp;
}
- (NSPredicate *)predicateWithSubstitutionVariables:(NSDictionary *)vars {
    NSMutableArray *a = [NSMutableArray array];
    for (NSPredicate *p in _subpredicates)
        [a addObject:[p predicateWithSubstitutionVariables:vars]];
    return [[[NSCompoundPredicate alloc] initWithType:_compoundPredicateType
                                        subpredicates:a] autorelease];
}
- (NSString *)predicateFormat {
    NSMutableArray *a = [NSMutableArray array];
    for (NSPredicate *p in _subpredicates)
        [a addObject:[NSString stringWithFormat:@"(%@)", p.predicateFormat]];
    if (_compoundPredicateType == NSNotPredicateType)
        return [@"NOT " stringByAppendingString:a.firstObject];
    return [a
        componentsJoinedByString:_compoundPredicateType == NSAndPredicateType ? @" AND " : @" OR "];
}
- (void)dealloc {
    [_subpredicates release];
    [super dealloc];
}
@end
@implementation NSArray (NSPredicateFiltering)
- (NSArray *)filteredArrayUsingPredicate:(NSPredicate *)p {
    NSMutableArray *a = [NSMutableArray array];
    for (id o in self)
        if ([p evaluateWithObject:o])
            [a addObject:o];
    return [[a copy] autorelease];
}
@end
@implementation NSMutableArray (NSPredicateFiltering)
- (void)filterUsingPredicate:(NSPredicate *)p {
    [self setArray:[self filteredArrayUsingPredicate:p]];
}
@end
@implementation NSSet (NSPredicateFiltering)
- (NSSet *)filteredSetUsingPredicate:(NSPredicate *)p {
    return [NSSet setWithArray:[self.allObjects filteredArrayUsingPredicate:p]];
}
@end
@implementation NSMutableSet (NSPredicateFiltering)
- (void)filterUsingPredicate:(NSPredicate *)p {
    [self setSet:[self filteredSetUsingPredicate:p]];
}
@end
