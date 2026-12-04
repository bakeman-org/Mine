/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import "MineTextEditing.h"
#import "MineGlyphInfo.h"
#import <AppKit/NSTypesetter.h>
#include <algorithm>
#include <cmath>
#include <vector>

@interface NSLayoutManager ()
- (void)mineAttachStorage:(NSTextStorage *)storage;
- (void)mineInvalidateLayout;
@end
@interface NSTextContainer ()
- (void)mineAttachManager:(NSLayoutManager *)manager;
@end
@implementation NSTextStorage {
    NSMutableArray *_managers;
}
- (NSArray *)layoutManagers {
    return _managers ? [[_managers copy] autorelease] : @[];
}
- (void)addLayoutManager:(NSLayoutManager *)manager {
    if (!manager || manager.textStorage == self)
        return;
    [manager retain];
    [manager.textStorage removeLayoutManager:manager];
    if (!_managers)
        _managers = [NSMutableArray new];
    [_managers addObject:manager];
    [manager mineAttachStorage:self];
    [manager release];
}
- (void)removeLayoutManager:(NSLayoutManager *)manager {
    if (manager.textStorage != self)
        return;
    [manager mineAttachStorage:nil];
    [_managers removeObjectIdenticalTo:manager];
}
- (void)mineDidEdit {
    for (NSLayoutManager *manager in _managers)
        [manager mineInvalidateLayout];
}
- (void)dealloc {
    for (NSLayoutManager *manager in _managers)
        [manager mineAttachStorage:nil];
    [_managers release];
    [super dealloc];
}
@end
@implementation NSTextContainer {
    __weak NSLayoutManager *_manager;
    __weak NSTextView *_textView;
    NSInteger _lineBreakMode;
}
- (NSInteger)lineBreakMode { return _lineBreakMode; }
- (void)setLineBreakMode:(NSInteger)mode { _lineBreakMode = mode; }
- (instancetype)init {
    return [self initWithContainerSize:NSMakeSize(1e7, 1e7)];
}
- (instancetype)initWithContainerSize:(NSSize)size {
    if ((self = [super init])) {
        _containerSize = size;
        _lineFragmentPadding = 5;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    CGFloat width=[coder containsValueForKey:@"NSWidth"] ? [coder decodeDoubleForKey:@"NSWidth"] : 1e7;
    if ((self=[self initWithContainerSize:NSMakeSize(width,1e7)])) {
        NSUInteger flags=[coder decodeIntegerForKey:@"NSTCFlags"];
        _widthTracksTextView=(flags&1)!=0;
        _heightTracksTextView=(flags&2)!=0;
        _textView=[coder decodeObjectForKey:@"NSTextView"];
        NSLayoutManager *manager=[coder decodeObjectForKey:@"NSLayoutManager"];
        if (manager) [manager addTextContainer:self];
    }
    return self;
}
- (NSTextView *)textView { return _textView; }
- (void)setTextView:(NSTextView *)view { _textView=view; [view mineTextLayoutChanged]; }
- (void)setWidthTracksTextView:(BOOL)value {
    if (_widthTracksTextView==value)return;
    _widthTracksTextView=value;[_manager mineInvalidateLayout];[_textView mineTextLayoutChanged];
}
- (void)setHeightTracksTextView:(BOOL)value {
    if (_heightTracksTextView==value)return;
    _heightTracksTextView=value;[_manager mineInvalidateLayout];[_textView mineTextLayoutChanged];
}
- (NSLayoutManager *)layoutManager {
    return _manager;
}
- (void)mineAttachManager:(NSLayoutManager *)manager {
    _manager = manager;
}
- (void)setContainerSize:(NSSize)value {
    _containerSize = value;
    [_manager mineInvalidateLayout];
}
- (void)setLineFragmentPadding:(CGFloat)value {
    _lineFragmentPadding = value;
    [_manager mineInvalidateLayout];
}
- (void)setMaximumNumberOfLines:(NSUInteger)value {
    _maximumNumberOfLines = value;
    [_manager mineInvalidateLayout];
}
@end

namespace {
struct Cluster {
    NSRange characters, glyphs;
    double width, height;
    uint8_t breakAfter;
    bool space;
};
struct Line {
    NSRange glyphs;
    NSRect rect;
};
bool newline(unichar c) {
    return c == '\r' || c == '\n' || c == 0x85 || c == 0x2028 || c == 0x2029;
}
// HarfBuzz returns positions in visual order. TextKit range queries use logical
// indices. Keep all glyphs in each shaping cluster together when wrapping.
NSUInteger buildClusters(NSTextStorage *storage, std::vector<Cluster> &out) {
    NSUInteger length = storage.length;
    if (!length)
        return 0;
    if (length > INT32_MAX)
        mineRaise(NSRangeException, @"Text exceeds the shaping engine limit");
    std::vector<unichar> text(length);
    NSString *string = storage.string;
    [string getCharacters:text.data()];
    std::vector<uint8_t> breaks(length + 1);
    mineTextBreaks(text.data(), (int32_t)length, breaks.data());
    NSUInteger glyphIndex = 0;
    for (NSUInteger i = 0; i < length;) {
        NSRange run;
        NSDictionary *attributes = [storage attributesAtIndex:i effectiveRange:&run];
        NSFont *font = attributes[NSFontAttributeName] ?: [NSFont systemFontOfSize:0];
        double height = ceil(font.ascender - font.descender + font.leading);
        if (newline(text[i])) {
            NSUInteger n = text[i] == '\r' && i + 1 < length && text[i + 1] == '\n' ? 2 : 1;
            out.push_back({{i, n}, {glyphIndex++, 1}, 0, height, 2, false});
            i += n;
            continue;
        }
        NSTextAttachment *attachment = text[i] == NSAttachmentCharacter ? attributes[NSAttachmentAttributeName] : nil;
        if ([attachment isKindOfClass:NSTextAttachment.class]) {
            id<NSTextAttachmentCell> cell = attachment.attachmentCell;
            NSSize size = cell.cellSize;
            NSPoint offset = cell.cellBaselineOffset;
            CGFloat padding = attachment.lineLayoutPadding;
            if (!std::isfinite(padding) || padding < 0) padding = 0;
            double attachmentHeight = std::max(size.height+offset.y,0.) + std::max(-offset.y,0.);
            out.push_back({{i,1},{glyphIndex++,1},size.width+2*padding,ceil(attachmentHeight),breaks[i+1],false});
            ++i;
            continue;
        }
        NSUInteger stop = i + 1;
        while (stop < NSMaxRange(run) && !newline(text[stop]) &&
               (text[stop] != NSAttachmentCharacter || !attributes[NSAttachmentAttributeName]))
            ++stop;
        struct mine_glyph replacement;
        NSUInteger replaced;
        if (mineGlyphInfoAt(attributes,&font,string,NSMakeRange(i,stop-i),&replacement,&replaced)) {
            NSAffineTransformStruct transform = font.mineTextTransform;
            double advance = std::abs(replacement.xAdvance)*std::hypot(transform.m11,transform.m12);
            double glyphHeight = ceil(font.ascender - font.descender + font.leading);
            out.push_back({{i,replaced},{glyphIndex++,1},advance,glyphHeight,breaks[i+replaced],false});
            i += replaced;
            continue;
        }
        uint32_t count = (uint32_t)(stop - i);
        // Most control-sized runs fit on the stack. The shaping ABI returns
        // the full count even when the supplied output buffer is smaller.
        enum { inlineCapacity = 64 };
        mine_glyph inlineGlyphs[inlineCapacity];
        mine_glyph *glyphs = inlineGlyphs;
        uint64_t face = font.mineFace;
        int n = mine_font_shape(face, text.data() + i, count, glyphs, inlineCapacity, nullptr);
        if (n <= 0)
            mineRaise(NSInternalInconsistencyException, @"Could not shape text run");
        std::vector<mine_glyph> overflow;
        if (n > inlineCapacity) {
            overflow.resize(n);
            glyphs = overflow.data();
            if (mine_font_shape(face, text.data() + i, count, glyphs, n, nullptr) != n)
                mineRaise(NSInternalInconsistencyException, @"Inconsistent glyph count");
        }
        std::stable_sort(glyphs, glyphs + n,
                         [](auto &a, auto &b) { return a.cluster < b.cluster; });
        NSAffineTransformStruct transform = font.mineTextTransform;
        double scale = std::hypot(transform.m11,transform.m12);
        for (int g = 0; g < n;) {
            int next = g;
            double width = 0;
            while (next < n && glyphs[next].cluster == glyphs[g].cluster)
                width += glyphs[next++].xAdvance;
            NSUInteger first = i + glyphs[g].cluster,
                       end = next < n ? i + glyphs[next].cluster : stop;
            out.push_back({{first, end - first},
                           {glyphIndex, (NSUInteger)(next - g)},
                           std::abs(width)*scale,
                           height,
                           breaks[end],
                           text[first] == ' '});
            glyphIndex += next - g;
            g = next;
        }
        i = stop;
    }
    return glyphIndex;
}
size_t lineEnd(const std::vector<Cluster> &clusters, size_t first, double available) {
    double width = 0;
    size_t opportunity = first;
    for (size_t i = first; i < clusters.size(); ++i) {
        const auto &c = clusters[i];
        if (i > first && !c.space && c.width > 0 && width + c.width > available)
            return opportunity > first ? opportunity : i;
        width += c.width;
        if (c.breakAfter == 2)
            return i + 1;
        if (c.breakAfter)
            opportunity = i + 1;
    }
    return clusters.size();
}
} // namespace
@implementation NSLayoutManager {
    __weak NSTextStorage *_storage;
    NSMutableArray *_containers;
    std::vector<Cluster> _clusters;
    std::vector<Line> _lines;
    std::vector<NSRange> _containerRanges;
    NSUInteger _glyphCount;
    BOOL _valid;
    NSInteger _typesetterBehavior;
}
- (NSInteger)typesetterBehavior { return _typesetterBehavior; }
- (void)setTypesetterBehavior:(NSInteger)behavior { _typesetterBehavior = behavior; }
- (void)ensureLayoutForTextContainer:(NSTextContainer *)container { (void)container; }
- (void)ensureLayoutForBoundingRect:(NSRect)rect inTextContainer:(NSTextContainer *)container {
    (void)rect; (void)container;
}
- (void)ensureLayoutForCharacterRange:(NSRange)range { (void)range; }
- (void)ensureLayoutForGlyphRange:(NSRange)range { (void)range; }
- (CGFloat)defaultLineHeightForFont:(NSFont *)font
{
    return font.pointSize * 1.2;
}
- (NSTypesetter *)typesetter
{
    return [NSTypesetter sharedSystemTypesetter];
}
- (CGFloat)defaultBaselineOffsetForFont:(NSFont *)font
{
    return font.ascender;
}
- (void)setHyphenationFactor:(float)factor
{
    (void)factor;
}
- (NSRect)usedRectForTextContainer:(NSTextContainer *)container
{
    [self mineLayout];
    NSUInteger index = [_containers indexOfObjectIdenticalTo:container];
    if (index == NSNotFound || index >= _containerRanges.size()) return NSZeroRect;
    NSRange range = _containerRanges[index];
    NSRect rect = NSZeroRect;
    for (const Line &line : _lines)
        if (NSIntersectionRange(line.glyphs, range).length)
            rect = NSUnionRect(rect, line.rect);
    return rect;
}
- (NSRect)extraLineFragmentRect
{
    return NSZeroRect;
}
- (NSUInteger)glyphIndexForCharacterAtIndex:(NSUInteger)index
{
    return index;
}
- (instancetype)init {
    if ((self = [super init]))
        _containers = [NSMutableArray new];
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[self init])) {
        NSTextStorage *storage=[coder decodeObjectForKey:@"NSTextStorage"];
        if (storage) [storage addLayoutManager:self];
        for (NSTextContainer *container in [coder decodeObjectForKey:@"NSTextContainers"])
            [self addTextContainer:container];
    }
    return self;
}
- (NSTextStorage *)textStorage {
    return _storage;
}
- (void)mineAttachStorage:(NSTextStorage *)storage {
    _storage = storage;
    _valid = NO;
}
- (NSArray *)textContainers {
    return [[_containers copy] autorelease];
}
- (void)addTextContainer:(NSTextContainer *)container {
    if (!container || container.layoutManager == self)
        return;
    [container retain];
    NSLayoutManager *previous = container.layoutManager;
    if (previous)
        [previous removeTextContainerAtIndex:[previous.textContainers
                                                 indexOfObjectIdenticalTo:container]];
    [_containers addObject:container];
    [container mineAttachManager:self];
    [container release];
    _valid = NO;
}
- (void)removeTextContainerAtIndex:(NSUInteger)i {
    [_containers[i] mineAttachManager:nil];
    [_containers removeObjectAtIndex:i];
    _valid = NO;
}
- (void)mineInvalidateLayout {
    _valid = NO;
    for (NSTextContainer *container in _containers)
        [container.textView mineTextLayoutChanged];
}
- (void)mineLayout {
    if (_valid)
        return;
    _clusters.clear();
    _lines.clear();
    _containerRanges.clear();
    _glyphCount = buildClusters(_storage, _clusters);
    size_t first = 0;
    NSUInteger glyph = 0;
    for (NSTextContainer *container in _containers) {
        NSUInteger from = glyph, count = 0;
        NSSize size = container.containerSize;
        double y = 0, width = size.width > 0 ? size.width : 1e7;
        while (first < _clusters.size() &&
               (!container.maximumNumberOfLines || count < container.maximumNumberOfLines)) {
            size_t end = lineEnd(_clusters, first, width - 2 * container.lineFragmentPadding);
            double h = 0;
            for (size_t i = first; i < end; ++i)
                h = std::max(h, _clusters[i].height);
            if (size.height > 0 && y + h > size.height)
                break;
            NSUInteger next = NSMaxRange(_clusters[end - 1].glyphs);
            _lines.push_back({{glyph, next - glyph}, NSMakeRect(0, y, width, h)});
            y += h;
            first = end;
            glyph = next;
            ++count;
        }
        _containerRanges.push_back({from, glyph - from});
    }
    _valid = YES;
}
- (NSUInteger)numberOfGlyphs {
    [self mineLayout];
    return _glyphCount;
}
- (NSRange)glyphRangeForTextContainer:(NSTextContainer *)container {
    [self mineLayout];
    NSUInteger i = [_containers indexOfObjectIdenticalTo:container];
    return i == NSNotFound ? NSMakeRange(NSNotFound, 0) : _containerRanges[i];
}
- (NSRect)lineFragmentRectForGlyphAtIndex:(NSUInteger)index effectiveRange:(NSRangePointer)range {
    [self mineLayout];
    auto it =
        std::lower_bound(_lines.begin(), _lines.end(), index,
                         [](const Line &l, NSUInteger i) { return NSMaxRange(l.glyphs) <= i; });
    if (it == _lines.end())
        mineRaise(NSRangeException, @"Glyph is outside the laid-out text");
    if (range)
        *range = it->glyphs;
    return it->rect;
}
- (NSRange)characterRangeForGlyphRange:(NSRange)r actualGlyphRange:(NSRangePointer)actual {
    [self mineLayout];
    mineCheckRange(r, _glyphCount);
    auto find = [&](NSUInteger i) {
        return std::lower_bound(
            _clusters.begin(), _clusters.end(), i,
            [](const Cluster &c, NSUInteger g) { return NSMaxRange(c.glyphs) <= g; });
    };
    auto first = find(r.location);
    if (!r.length) {
        if (actual)
            *actual = r;
        return NSMakeRange(first == _clusters.end() ? _storage.length : first->characters.location,
                           0);
    }
    auto last = find(NSMaxRange(r) - 1);
    if (actual)
        *actual = NSUnionRange(first->glyphs, last->glyphs);
    return NSUnionRange(first->characters, last->characters);
}
- (void)dealloc {
    for (NSTextContainer *container in _containers)
        [container mineAttachManager:nil];
    [_containers release];
    [super dealloc];
}
@end
