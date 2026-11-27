/* SPDX-License-Identifier: MIT -- original RTF text/style interchange subset. */
#import <AppKit/AppKit.h>
#import <AppKit/NSAttributedString.h>
#import "MineFontDescriptor.h"
#include <limits.h>
#include <math.h>
#include <stdint.h>
#include <string.h>

@interface NSFont (MineAttributeRepairFont)
- (CTFontRef)mineCoreTextFont;
@end

NSString *const NSRTFTextDocumentType = @"NSRTF";
NSString *const NSDocumentTypeDocumentOption = @"DocumentType";
static id documentFailure(NSError **error, BOOL unsupported, NSString *reason) {
    if (error)
        *error = [NSError errorWithDomain:NSCocoaErrorDomain
                                     code:unsupported ? 3328 : 259
                                 userInfo:@{NSLocalizedDescriptionKey : reason}];
    return nil;
}
static void validRange(NSAttributedString *s, NSRange r) {
    if (r.location > s.length || r.length > s.length - r.location)
        [[NSException exceptionWithName:NSRangeException
                                 reason:@"Attributed document range exceeds text"
                               userInfo:nil] raise];
}
static NSString *escapedHTML(NSString *s) {
    s = [s stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
    s = [s stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
    s = [s stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
    return [s stringByReplacingOccurrencesOfString:@"\r" withString:@"&#13;"];
}
static void rtfCharacters(NSMutableString *out, NSString *s) {
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '\\' || c == '{' || c == '}')
            [out appendFormat:@"\\%C", c];
        else if (c == '\n')
            [out appendString:@"\\par\n"];
        else if (c == 0x2028)
            [out appendString:@"\\line "];
        else if (c == '\t')
            [out appendString:@"\\tab "];
        else if (c >= 32 && c < 127)
            [out appendFormat:@"%C", c];
        else
            [out appendFormat:@"\\u%d?", (int)(int16_t)c];
    }
}
typedef struct {
    int mode, uc, font, halfSize, color, alignment;
    BOOL skip, star, bold, italic, underline;
} RTFState;
enum { RTFBody, RTFFonts, RTFColors };
static unichar cp1252(unsigned c) {
    static const unichar high[] = {0x20ac, 0x81,   0x201a, 0x192,  0x201e, 0x2026, 0x2020, 0x2021,
                                   0x2c6,  0x2030, 0x160,  0x2039, 0x152,  0x8d,   0x17d,  0x8f,
                                   0x90,   0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
                                   0x2dc,  0x2122, 0x161,  0x203a, 0x153,  0x9d,   0x17e,  0x178};
    return c >= 128 && c < 160 ? high[c - 128] : (unichar)c;
}
static NSDictionary *rtfAttributes(RTFState s, NSDictionary *fonts, NSArray *colors) {
    NSString *name = fonts[@(s.font)] ?: @"Times";
    NSFont *font =
        [NSFont fontWithName:name size:s.halfSize / 2.] ?: [NSFont userFontOfSize:s.halfSize / 2.];
    NSFontTraitMask traits = (s.bold ? NSBoldFontMask : 0) | (s.italic ? NSItalicFontMask : 0);
    if (traits)
        font = [NSFontManager.sharedFontManager convertFont:font toHaveTrait:traits];
    NSMutableDictionary *a = [NSMutableDictionary dictionaryWithObject:font
                                                                forKey:NSFontAttributeName];
    if (s.underline)
        a[NSUnderlineStyleAttributeName] = @1;
    if (s.color >= 0 && (NSUInteger)s.color < colors.count && colors[s.color] != NSNull.null)
        a[NSForegroundColorAttributeName] = colors[s.color];
    NSMutableParagraphStyle *p = [[NSParagraphStyle.defaultParagraphStyle mutableCopy] autorelease];
    p.alignment = s.alignment;
    a[NSParagraphStyleAttributeName] = [[p copy] autorelease];
    return a;
}
static BOOL wordIn(NSString *word, NSString *list) {
    return [[list componentsSeparatedByString:@" "] containsObject:word];
}
static BOOL sameStyle(RTFState a, RTFState b) {
    return a.font == b.font && a.halfSize == b.halfSize && a.color == b.color &&
           a.alignment == b.alignment && a.bold == b.bold && a.italic == b.italic &&
           a.underline == b.underline;
}
static void flushText(NSMutableAttributedString *text, NSMutableString *piece,
                      NSDictionary *attributes) {
    if (piece.length) {
        [text appendAttributedString:[[[NSAttributedString alloc] initWithString:piece
                                                                      attributes:attributes]
                                         autorelease]];
        [piece setString:@""];
    }
}
static void appendCharacter(NSMutableAttributedString *text, NSMutableString *piece,
                            NSDictionary **attributes, RTFState *prior, BOOL *have, RTFState s,
                            NSDictionary *fonts, NSArray *colors, unichar c) {
    if (!*have || !sameStyle(*prior, s)) {
        flushText(text, piece, *attributes);
        *attributes = rtfAttributes(s, fonts, colors);
        *prior = s;
        *have = YES;
    }
    [piece appendString:[NSString stringWithCharacters:&c length:1]];
}
static NSAttributedString *readRTF(NSData *data, NSError **error) {
    const unsigned char *b = data.bytes;
    NSUInteger n = data.length, i = 0, depth = 0;
    int fallback = 0, red = 0, green = 0, blue = 0, defaultFont = 0;
    BOOL haveColor = NO, sawHeader = NO, closed = NO;
    RTFState stack[512], s = {.uc = 1, .halfSize = 24, .alignment = NSTextAlignmentNatural};
    NSMutableDictionary *fonts = [NSMutableDictionary dictionary];
    NSMutableArray *colors = [NSMutableArray array];
    NSMutableString *fontName = [NSMutableString string];
    NSMutableAttributedString *text =
        [[[NSMutableAttributedString alloc] initWithString:@""] autorelease];
    NSMutableString *piece = [NSMutableString string];
    NSDictionary *attributes = nil;
    RTFState prior = {0};
    BOOL haveStyle = NO;
#define BAD(reason) return documentFailure(error, NO, reason)
#define UNSUP(reason) return documentFailure(error, YES, reason)
    if (n < 7 || memcmp(b, "{\\rtf1", 6))
        BAD(@"Missing RTF version 1 header");
    while (i < n) {
        unsigned c = b[i++];
        unichar character = 0;
        BOOL emit = NO;
        if (c == '{') {
            if (closed || depth == 512)
                BAD(@"RTF group nesting is invalid");
            stack[depth++] = s;
            s.star = NO;
            fallback = 0;
            continue;
        }
        if (c == '}') {
            if (!depth)
                BAD(@"Unbalanced RTF closing group");
            s = stack[--depth];
            fallback = 0;
            if (!depth)
                closed = YES;
            continue;
        }
        if (c == '\r' || c == '\n')
            continue;
        if (!depth) {
            if (c == ' ' || c == '\t')
                continue;
            BAD(@"RTF data outside the root group");
        }
        if (c == '\\') {
            if (i == n)
                BAD(@"Truncated RTF escape");
            c = b[i++];
            if (c == '\\' || c == '{' || c == '}') {
                character = c;
                emit = YES;
            } else if (c == '\'') {
                if (i + 2 > n)
                    BAD(@"Truncated RTF hexadecimal escape");
                unsigned value = 0;
                for (int k = 0; k < 2; k++) {
                    unsigned h = b[i++];
                    if (h >= '0' && h <= '9')
                        value = value * 16 + h - '0';
                    else if (h >= 'a' && h <= 'f')
                        value = value * 16 + h - 'a' + 10;
                    else if (h >= 'A' && h <= 'F')
                        value = value * 16 + h - 'A' + 10;
                    else
                        BAD(@"Invalid RTF hexadecimal escape");
                }
                character = cp1252(value);
                emit = YES;
            } else if (c == '*') {
                if (fallback) {
                    fallback--;
                    continue;
                }
                s.star = YES;
                continue;
            } else if (c == '~' || c == '_' || c == '-') {
                character = c == '~' ? 0xa0 : c == '_' ? 0x2011 : 0xad;
                emit = YES;
            } else if ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')) {
                NSUInteger start = i - 1;
                while (i < n && ((b[i] >= 'a' && b[i] <= 'z') || (b[i] >= 'A' && b[i] <= 'Z')))
                    i++;
                NSString *w = [[[NSString alloc] initWithBytes:b + start
                                                        length:i - start
                                                      encoding:NSASCIIStringEncoding] autorelease];
                BOOL negative = i < n && b[i] == '-', has = NO;
                if (negative)
                    i++;
                int64_t value = 0;
                while (i < n && b[i] >= '0' && b[i] <= '9') {
                    has = YES;
                    if (value > INT_MAX / 10)
                        BAD(@"RTF parameter overflows");
                    value = value * 10 + b[i++] - '0';
                    if (value > INT_MAX)
                        BAD(@"RTF parameter overflows");
                }
                if (negative && !has)
                    BAD(@"Invalid signed RTF parameter");
                if (negative)
                    value = -value;
                if (i < n && b[i] == ' ')
                    i++;
                if ([w isEqual:@"bin"]) {
                    if (!has || value < 0 || (uint64_t)value > n - i)
                        BAD(@"Truncated RTF binary payload");
                    if (fallback) {
                        fallback--;
                        i += (NSUInteger)value;
                        continue;
                    }
                    if (!s.skip)
                        UNSUP(@"RTF binary objects are unsupported");
                    i += (NSUInteger)value;
                    continue;
                }
                if (s.skip)
                    continue;
                if (fallback) {
                    fallback--;
                    continue;
                }
                if (s.star) {
                    s.skip = YES;
                    s.star = NO;
                    continue;
                }
                if ([w isEqual:@"rtf"]) {
                    if (depth != 1 || sawHeader || !has || value != 1)
                        BAD(@"Invalid RTF version");
                    sawHeader = YES;
                } else if ([w isEqual:@"fonttbl"])
                    s.mode = RTFFonts;
                else if ([w isEqual:@"colortbl"])
                    s.mode = RTFColors;
                else if (wordIn(w, @"info stylesheet generator xmlnstbl"))
                    s.skip = YES;
                else if ([w isEqual:@"ansi"]) {
                } else if ([w isEqual:@"ansicpg"]) {
                    if (!has)
                        BAD(@"Missing RTF byte encoding");
                    if (value != 1252)
                        UNSUP(@"Only Windows-1252 RTF byte encoding is supported");
                } else if ([w isEqual:@"uc"]) {
                    if (!has || value < 0 || value > 32767)
                        BAD(@"Invalid RTF Unicode fallback count");
                    s.uc = value;
                } else if ([w isEqual:@"u"]) {
                    if (!has || value < INT16_MIN || value > UINT16_MAX)
                        BAD(@"Invalid RTF Unicode unit");
                    character = (unichar)value;
                    emit = YES;
                    fallback = 0;
                } else if ([w isEqual:@"f"]) {
                    if (!has || value < 0)
                        BAD(@"Invalid RTF font index");
                    s.font = value;
                    if (s.mode == RTFFonts)
                        [fontName setString:@""];
                } else if ([w isEqual:@"deff"]) {
                    if (!has || value < 0)
                        BAD(@"Invalid RTF default font");
                    defaultFont = s.font = value;
                } else if ([w isEqual:@"fs"]) {
                    if (!has || value <= 0 || value > 32767)
                        BAD(@"Invalid RTF font size");
                    s.halfSize = value;
                } else if ([w isEqual:@"cf"]) {
                    if (!has || value < 0 || (NSUInteger)value >= colors.count)
                        BAD(@"RTF color index is outside its table");
                    s.color = value;
                } else if ([w isEqual:@"b"])
                    s.bold = !has || value != 0;
                else if ([w isEqual:@"i"])
                    s.italic = !has || value != 0;
                else if ([w isEqual:@"ul"])
                    s.underline = !has || value != 0;
                else if ([w isEqual:@"ulnone"])
                    s.underline = NO;
                else if ([w isEqual:@"plain"]) {
                    s.bold = s.italic = s.underline = NO;
                    s.font = defaultFont;
                    s.halfSize = 24;
                    s.color = 0;
                } else if ([w isEqual:@"pard"])
                    s.alignment = NSTextAlignmentNatural;
                else if ([w isEqual:@"ql"])
                    s.alignment = NSTextAlignmentLeft;
                else if ([w isEqual:@"qr"])
                    s.alignment = NSTextAlignmentRight;
                else if ([w isEqual:@"qc"])
                    s.alignment = NSTextAlignmentCenter;
                else if ([w isEqual:@"qj"])
                    s.alignment = NSTextAlignmentJustified;
                else if ([w isEqual:@"par"] || [w isEqual:@"line"] || [w isEqual:@"tab"]) {
                    character = [w isEqual:@"par"] ? '\n' : [w isEqual:@"line"] ? 0x2028 : '\t';
                    emit = YES;
                } else if (wordIn(w, @"emdash endash bullet lquote rquote ldblquote rdblquote")) {
                    NSArray *names = @[
                        @"emdash", @"endash", @"bullet", @"lquote", @"rquote", @"ldblquote",
                        @"rdblquote"
                    ];
                    unichar chars[] = {0x2014, 0x2013, 0x2022, 0x2018, 0x2019, 0x201c, 0x201d};
                    character = chars[[names indexOfObject:w]];
                    emit = YES;
                } else if ([w isEqual:@"red"] || [w isEqual:@"green"] || [w isEqual:@"blue"]) {
                    if (s.mode != RTFColors || !has || value < 0 || value > 255)
                        BAD(@"Invalid RTF color component");
                    if ([w isEqual:@"red"])
                        red = value;
                    else if ([w isEqual:@"green"])
                        green = value;
                    else
                        blue = value;
                    haveColor = YES;
                } else if ([w isEqual:@"fcharset"]) {
                    if (value != 0 && value != 1)
                        UNSUP(@"RTF font character set is unsupported");
                } else if (wordIn(
                               w,
                               @"fnil froman fswiss fmodern fscript fdecor ftech fbidi fprq cpg")) {
                    if ([w isEqual:@"cpg"] && value != 1252)
                        UNSUP(@"RTF font code page is unsupported");
                } else if (wordIn(
                               w,
                               @"cocoartf cocoasubrtf cocoaplatform viewkind viewscale fet deflang "
                               @"deflangfe lang langfe adeflang widctlpar nowidctlpar")) {
                } else
                    UNSUP(([NSString stringWithFormat:@"Unsupported RTF control: %@", w]));
                if (emit && [w isEqual:@"u"]) {
                    if (!s.skip && s.mode == RTFBody)
                        appendCharacter(text, piece, &attributes, &prior, &haveStyle, s, fonts,
                                        colors, character);
                    else if (s.mode == RTFFonts)
                        [fontName appendFormat:@"%C", character];
                    fallback = s.uc;
                    continue;
                }
                if (!emit)
                    continue;
            } else {
                if (fallback) {
                    fallback--;
                    continue;
                }
                BAD(@"Unsupported RTF control symbol");
            }
        } else {
            character = cp1252(c);
            emit = YES;
        }
        if (!emit || s.skip)
            continue;
        if (fallback) {
            fallback--;
            continue;
        }
        if (s.mode == RTFFonts) {
            if (character == ';') {
                fonts[@(s.font)] = [fontName
                    stringByTrimmingCharactersInSet:NSCharacterSet
                                                        .whitespaceAndNewlineCharacterSet];
                [fontName setString:@""];
            } else
                [fontName appendFormat:@"%C", character];
        } else if (s.mode == RTFColors) {
            if (character != ';')
                BAD(@"Unexpected RTF color table text");
            [colors addObject:haveColor ? (id)[NSColor colorWithSRGBRed:red / 255.
                                                                  green:green / 255.
                                                                   blue:blue / 255.
                                                                  alpha:1]
                                        : NSNull.null];
            red = green = blue = 0;
            haveColor = NO;
        } else
            appendCharacter(text, piece, &attributes, &prior, &haveStyle, s, fonts, colors,
                            character);
    }
    if (depth || !closed || !sawHeader)
        BAD(@"Unterminated RTF document");
    flushText(text, piece, attributes);
    return text;
#undef BAD
#undef UNSUP
}

/* Reject data that this writer cannot represent, rather than emit false fidelity. */
static BOOL writableAttributes(NSDictionary *a, NSError **error) {
    for (NSString *key in a)
        if (![@[
                NSFontAttributeName, NSForegroundColorAttributeName, NSUnderlineStyleAttributeName,
                NSParagraphStyleAttributeName
            ] containsObject:key]) {
            documentFailure(
                error, YES,
                [NSString stringWithFormat:@"Unsupported rich-text attribute: %@", key]);
            return NO;
        }
    if ((a[NSFontAttributeName] && ![a[NSFontAttributeName] isKindOfClass:NSFont.class]) ||
        (a[NSForegroundColorAttributeName] &&
         ![a[NSForegroundColorAttributeName] isKindOfClass:NSColor.class]) ||
        (a[NSParagraphStyleAttributeName] &&
         ![a[NSParagraphStyleAttributeName] isKindOfClass:NSParagraphStyle.class]) ||
        (a[NSUnderlineStyleAttributeName] &&
         ![a[NSUnderlineStyleAttributeName] isKindOfClass:NSNumber.class])) {
        documentFailure(error, YES, @"Invalid rich-text attribute value type");
        return NO;
    }
    NSColor *color = a[NSForegroundColorAttributeName];
    if (color && (!isfinite(color.alphaComponent) || fabs(color.alphaComponent - 1) > 1e-9 ||
                  !isfinite(color.redComponent) || !isfinite(color.greenComponent) ||
                  !isfinite(color.blueComponent) || color.redComponent < 0 ||
                  color.redComponent > 1 || color.greenComponent < 0 || color.greenComponent > 1 ||
                  color.blueComponent < 0 || color.blueComponent > 1)) {
        documentFailure(error, YES, @"RTF/HTML subset requires opaque normalized text colors");
        return NO;
    }
    NSParagraphStyle *p = a[NSParagraphStyleAttributeName],
                     *defaults = NSParagraphStyle.defaultParagraphStyle;
    if (p &&
        (p.lineBreakMode != defaults.lineBreakMode ||
         p.allowsDefaultTighteningForTruncation != defaults.allowsDefaultTighteningForTruncation ||
         (p.tabStops != defaults.tabStops && ![p.tabStops isEqual:defaults.tabStops]))) {
        documentFailure(error, YES, @"Paragraph layout is outside the text interchange subset");
        return NO;
    }
    NSInteger underline = [a[NSUnderlineStyleAttributeName] integerValue];
    if (underline != 0 && underline != 1) {
        documentFailure(error, YES, @"Only single underline is supported");
        return NO;
    }
    return YES;
}
static NSData *writeDocument(NSAttributedString *text, NSRange range, BOOL html, NSError **error) {
    validRange(text, range);
    NSMutableArray *runs = [NSMutableArray array], *fonts = [NSMutableArray array],
                   *colors = [NSMutableArray array];
    for (NSUInteger i = range.location; i < NSMaxRange(range);) {
        NSRange run;
        NSDictionary *a = [text attributesAtIndex:i effectiveRange:&run];
        NSUInteger end = NSMaxRange(run) < NSMaxRange(range) ? NSMaxRange(run) : NSMaxRange(range);
        if (!writableAttributes(a, error))
            return nil;
        NSParagraphStyle *paragraph = a[NSParagraphStyleAttributeName];
        if (html && paragraph && paragraph.alignment != NSTextAlignmentNatural &&
            paragraph.alignment != NSTextAlignmentLeft)
            return documentFailure(
                error, YES, @"HTML paragraph alignment requires block layout outside this subset");
        if (html)
            for (NSUInteger k = i; k < end; k++) {
                unichar ch = [text.string characterAtIndex:k];
                if (ch < 32 && ch != '\t' && ch != '\n' && ch != '\r')
                    return documentFailure(error, YES,
                                           @"Control character is not representable in HTML text");
            }
        NSFont *font = a[NSFontAttributeName] ?: [NSFont userFontOfSize:12];
        if (!isfinite(font.pointSize) || font.pointSize <= 0 || font.pointSize > 16383 ||
            (!html && fabs(font.pointSize * 2 - round(font.pointSize * 2)) > 1e-6))
            return documentFailure(error, YES,
                                   @"RTF font size must be representable in half points");
        NSString *name = font.fontName;
        if ([name rangeOfString:@";"].location != NSNotFound)
            return documentFailure(error, YES, @"RTF font name contains a table delimiter");
        if (![fonts containsObject:name])
            [fonts addObject:name];
        NSColor *color = a[NSForegroundColorAttributeName];
        NSString *rgb = nil;
        if (color) {
            rgb = [NSString stringWithFormat:@"%d,%d,%d", (int)lround(color.redComponent * 255),
                                             (int)lround(color.greenComponent * 255),
                                             (int)lround(color.blueComponent * 255)];
            if (![colors containsObject:rgb])
                [colors addObject:rgb];
        }
        [runs addObject:@{
            @"attributes" : a,
            @"font" : font,
            @"text" : [text.string substringWithRange:NSMakeRange(i, end - i)],
            @"rgb" : rgb ?: @""
        }];
        i = end;
    }
    NSMutableString *out = [NSMutableString string];
    if (html)
        [out appendString:@"<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body>"];
    else {
        [out appendString:@"{\\rtf1\\ansi\\ansicpg1252\\uc1{\\fonttbl"];
        for (NSUInteger i = 0; i < fonts.count; i++) {
            [out appendFormat:@"{\\f%lu\\fnil ", (unsigned long)i];
            rtfCharacters(out, fonts[i]);
            [out appendString:@";}"];
        }
        [out appendString:@"}{\\colortbl;"];
        for (NSString *rgb in colors) {
            NSArray *v = [rgb componentsSeparatedByString:@","];
            [out appendFormat:@"\\red%@\\green%@\\blue%@;", v[0], v[1], v[2]];
        }
        [out appendString:@"}\n"];
    }
    for (NSDictionary *run in runs) {
        NSDictionary *a = run[@"attributes"];
        NSFont *font = run[@"font"];
        NSFontTraitMask traits = [NSFontManager.sharedFontManager traitsOfFont:font];
        BOOL bold = traits & NSBoldFontMask, italic = traits & NSItalicFontMask,
             under = [a[NSUnderlineStyleAttributeName] integerValue] != 0;
        NSTextAlignment align = a[NSParagraphStyleAttributeName]
                                    ? [a[NSParagraphStyleAttributeName] alignment]
                                    : NSTextAlignmentNatural;
        NSString *alignment = align == NSTextAlignmentRight       ? @"right"
                              : align == NSTextAlignmentCenter    ? @"center"
                              : align == NSTextAlignmentJustified ? @"justify"
                                                                  : @"left";
        if (html) {
            [out
                appendFormat:@"<span "
                             @"style=\"white-space:pre-wrap;font-family:&quot;%@&quot;;font-size:%."
                             @"9gpx;font-weight:%@;font-style:%@;text-decoration:%@;text-align:%@;",
                             escapedHTML(font.fontName), (double)font.pointSize,
                             bold ? @"bold" : @"normal", italic ? @"italic" : @"normal",
                             under ? @"underline" : @"none", alignment];
            if ([run[@"rgb"] length]) {
                NSArray *v = [run[@"rgb"] componentsSeparatedByString:@","];
                [out appendFormat:@"color:#%02x%02x%02x;", [v[0] intValue], [v[1] intValue],
                                  [v[2] intValue]];
            }
            [out appendFormat:@"\">%@</span>", escapedHTML(run[@"text"])];
        } else {
            [out appendFormat:@"{\\f%lu\\fs%ld\\b%d\\i%d\\ul%d\\cf%lu\\%@ ",
                              (unsigned long)[fonts indexOfObject:font.fontName],
                              (long)lround(font.pointSize * 2), bold, italic, under,
                              (unsigned long)([run[@"rgb"] length]
                                                  ? [colors indexOfObject:run[@"rgb"]] + 1
                                                  : 0),
                              align == NSTextAlignmentRight       ? @"qr"
                              : align == NSTextAlignmentCenter    ? @"qc"
                              : align == NSTextAlignmentJustified ? @"qj"
                                                                  : @"ql"];
            rtfCharacters(out, run[@"text"]);
            [out appendString:@"}"];
        }
    }
    [out appendString:html ? @"</body></html>" : @"}"];
    NSData *result = [out dataUsingEncoding:NSUTF8StringEncoding];
    return result ?: documentFailure(error, YES, @"Document text cannot be encoded as UTF-8");
}
@implementation NSAttributedString (NSRichTextDocuments)
- (instancetype)initWithData:(NSData *)data
                     options:(NSDictionary *)options
          documentAttributes:(NSDictionary **)attributes
                       error:(NSError **)error {
    if (attributes)
        *attributes = nil;
    if (error)
        *error = nil;
    NSString *type = options[NSDocumentTypeDocumentOption];
    if (!type && data.length >= 6 && !memcmp(data.bytes, "{\\rtf1", 6))
        type = NSRTFTextDocumentType;
    if (!type || [type isEqual:NSPlainTextDocumentType]) {
        NSStringEncoding encoding=[options[NSCharacterEncodingDocumentOption] unsignedIntegerValue];
        NSData *input=data;
        if (!encoding) {
            const unsigned char *bytes=data.bytes;
            encoding=data.length>=2 && ((bytes[0]==0xff && bytes[1]==0xfe) ||
                (bytes[0]==0xfe && bytes[1]==0xff)) ? NSUnicodeStringEncoding : NSUTF8StringEncoding;
            if(data.length>=3 && bytes[0]==0xef && bytes[1]==0xbb && bytes[2]==0xbf)
                input=[data subdataWithRange:NSMakeRange(3,data.length-3)];
        }
        NSString *text=[[[NSString alloc]initWithData:input encoding:encoding]autorelease];
        if(!text) { [self release]; return documentFailure(error,NO,@"Cannot decode plain-text document in the requested encoding"); }
        self=[self initWithString:text];
        if(attributes)*attributes=@{NSDocumentTypeDocumentAttribute:NSPlainTextDocumentType,
            NSCharacterEncodingDocumentOption:@(encoding)};
        return self;
    }
    if ([type isEqual:NSHTMLTextDocumentType]) {
        self = [self initWithHTML:data options:options documentAttributes:attributes];
        if (!self)
            documentFailure(error, NO, @"Cannot decode HTML document");
        return self;
    }
    if (![type isEqual:NSRTFTextDocumentType]) {
        [self release];
        return documentFailure(error, YES, @"Unsupported or unspecified rich-text document type");
    }
    NSAttributedString *parsed = readRTF(data, error);
    if (!parsed) {
        [self release];
        return nil;
    }
    self = [self initWithAttributedString:parsed];
    if (attributes)
        *attributes = @{NSDocumentTypeDocumentAttribute : NSRTFTextDocumentType};
    return self;
}
- (instancetype)initWithRTF:(NSData *)data documentAttributes:(NSDictionary **)attributes {
    return [self initWithData:data
                      options:@{NSDocumentTypeDocumentOption : NSRTFTextDocumentType}
           documentAttributes:attributes
                        error:NULL];
}
- (NSData *)dataFromRange:(NSRange)range
       documentAttributes:(NSDictionary *)attributes
                    error:(NSError **)error {
    if (error)
        *error = nil;
    validRange(self, range);
    id type = attributes[NSDocumentTypeDocumentAttribute];
    if ([type isEqual:NSPlainTextDocumentType]) {
        NSStringEncoding encoding=[attributes[NSCharacterEncodingDocumentOption] unsignedIntegerValue] ?: NSUTF8StringEncoding;
        NSData *result=[[[self attributedSubstringFromRange:range] string]dataUsingEncoding:encoding];
        return result ?: documentFailure(error,YES,@"Document text cannot be encoded in the requested encoding");
    }
    if (![type isEqual:NSRTFTextDocumentType] && ![type isEqual:NSHTMLTextDocumentType])
        return documentFailure(error, YES, @"Unsupported rich-text output type");
    return writeDocument(self, range, [type isEqual:NSHTMLTextDocumentType], error);
}
- (NSData *)RTFFromRange:(NSRange)range documentAttributes:(NSDictionary *)attributes {
    (void)attributes;
    return writeDocument(self, range, NO, NULL);
}
@end

@implementation NSMutableAttributedString (NSAttributeFixing)
- (void)fixAttributesInRange:(NSRange)range {
    validRange(self, range);
    [self beginEditing];
    @try {
        [self fixFontAttributeInRange:range];
        [self fixParagraphStyleAttributeInRange:range];
        [self fixAttachmentAttributeInRange:range];
    } @finally {
        [self endEditing];
    }
}
- (void)fixFontAttributeInRange:(NSRange)range {
    validRange(self, range);
    NSString *text = self.string;
    for (NSUInteger index = range.location, end = NSMaxRange(range); index < end;) {
        NSRange run;
        NSFont *font = [self attribute:NSFontAttributeName atIndex:index effectiveRange:&run];
        NSUInteger stop = NSMaxRange(run) < end ? NSMaxRange(run) : end;
        if (![font isKindOfClass:NSFont.class]) {
            font = [NSFont fontWithName:@"Helvetica" size:12] ?: [NSFont userFontOfSize:12];
            [self addAttribute:NSFontAttributeName value:font range:NSMakeRange(index, stop-index)];
        }
        CTFontRef base = [font mineCoreTextFont];
        // Most runs need no repair. A single coverage check avoids shaping
        // every character of already valid Latin text on repeated fixes.
        NSUInteger count = stop-index;
        UniChar *units = malloc(count*sizeof(*units));
        CGGlyph *glyphs = malloc(count*sizeof(*glyphs));
        if (!units || !glyphs) {
            free(units); free(glyphs);
            [[NSException exceptionWithName:NSMallocException reason:@"Cannot inspect font coverage" userInfo:nil] raise];
        }
        [text getCharacters:units range:NSMakeRange(index,count)];
        BOOL covered = CTFontGetGlyphsForCharacters(base,units,glyphs,count);
        free(units); free(glyphs);
        if (!covered) {
            for (NSUInteger position = index; position < stop;) {
                NSRange cluster = [text rangeOfComposedCharacterSequenceAtIndex:position];
                NSRange affected = NSIntersectionRange(cluster,NSMakeRange(index,stop-index));
                NSString *piece = [text substringWithRange:cluster];
                CTFontRef selected = CTFontCreateForString(base,(CFStringRef)piece,CFRangeMake(0,piece.length));
                if (selected && selected != base) {
                    CTFontDescriptorRef descriptor = CTFontCopyFontDescriptor(selected);
                    NSFontDescriptor *replacementDescriptor = [[[NSFontDescriptor alloc] mineInitWithCoreTextDescriptor:descriptor] autorelease];
                    if (descriptor) CFRelease(descriptor);
                    // Preserve the caller's font transform while changing
                    // only the face that actually supplies this cluster.
                    NSAffineTransform *matrix = font.fontDescriptor.matrix;
                    if (matrix) replacementDescriptor = [replacementDescriptor fontDescriptorWithMatrix:matrix];
                    NSFont *replacement = [NSFont fontWithDescriptor:replacementDescriptor size:font.pointSize];
                    if (replacement) [self addAttribute:NSFontAttributeName value:replacement range:affected];
                }
                if (selected) CFRelease(selected);
                position = NSMaxRange(cluster);
            }
        }
        index = stop;
    }
}
- (void)fixParagraphStyleAttributeInRange:(NSRange)range {
    validRange(self, range);
    if (!range.length) return;
    NSString *text = self.string;
    NSUInteger count = text.length, start = range.location, requestedEnd = NSMaxRange(range);
    // U+2028 separates lines inside a paragraph. CRLF is one delimiter,
    // including when the requested range begins at the LF code unit.
    while (start) {
        unichar previous = [text characterAtIndex:start-1];
        if (previous == '\n' || previous == 0x2029) break;
        if (previous == '\r' && !(start<count && [text characterAtIndex:start]=='\n')) break;
        --start;
    }
    while (start < requestedEnd) {
        NSUInteger end = start;
        while (end<count) {
            unichar c = [text characterAtIndex:end++];
            if (c=='\r') { if (end<count && [text characterAtIndex:end]=='\n') ++end; break; }
            if (c=='\n' || c==0x2029) break;
        }
        id style = [self attribute:NSParagraphStyleAttributeName atIndex:start effectiveRange:NULL];
        if (style && ![style isKindOfClass:NSParagraphStyle.class]) style = NSParagraphStyle.defaultParagraphStyle;
        for (NSUInteger position=start;position<end;) {
            NSRange run;
            id current = [self attribute:NSParagraphStyleAttributeName atIndex:position effectiveRange:&run];
            NSUInteger stop = NSMaxRange(run) < end ? NSMaxRange(run) : end;
            if (current != style && ![current isEqual:style]) {
                NSRange affected = NSMakeRange(position,stop-position);
                if (style) [self addAttribute:NSParagraphStyleAttributeName value:style range:affected];
                else [self removeAttribute:NSParagraphStyleAttributeName range:affected];
            }
            position=stop;
        }
        start=end;
    }
}
- (void)fixAttachmentAttributeInRange:(NSRange)range {
    validRange(self, range);
    NSString *text=self.string;
    for (NSUInteger position=range.location,end=NSMaxRange(range);position<end;) {
        NSRange run;
        id attachment=[self attribute:NSAttachmentAttributeName atIndex:position effectiveRange:&run];
        NSUInteger stop=NSMaxRange(run)<end ? NSMaxRange(run) : end;
        if (attachment) {
            while (position<stop) {
                if ([text characterAtIndex:position]==NSAttachmentCharacter) { ++position; continue; }
                NSUInteger first=position++;
                while (position<stop && [text characterAtIndex:position]!=NSAttachmentCharacter) ++position;
                [self removeAttribute:NSAttachmentAttributeName range:NSMakeRange(first,position-first)];
            }
        }
        position=stop;
    }
}
@end
