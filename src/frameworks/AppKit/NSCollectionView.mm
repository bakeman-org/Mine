/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <objc/runtime.h>
#include <algorithm>
#include <cmath>
#include <vector>

NSString *const NSCollectionElementKindSectionHeader = @"NSCollectionElementKindSectionHeader";
NSString *const NSCollectionElementKindSectionFooter = @"NSCollectionElementKindSectionFooter";

@implementation NSIndexPath (NSCollectionViewItems)
+ (instancetype)indexPathForItem:(NSInteger)item inSection:(NSInteger)section {
    if (item<0 || section<0) return nil;
    NSUInteger values[] = {(NSUInteger)section,(NSUInteger)item};
    return [self indexPathWithIndexes:values length:2];
}
- (NSInteger)item { return self.length >= 2 ? [self indexAtPosition:1] : NSNotFound; }
- (NSInteger)section { return self.length ? [self indexAtPosition:0] : NSNotFound; }
@end

@implementation NSCollectionViewLayoutAttributes
+ (instancetype)layoutAttributesForItemWithIndexPath:(NSIndexPath *)path {
    NSCollectionViewLayoutAttributes *result = [[[self alloc] init] autorelease];
    result.indexPath = path;
    return result;
}
+ (instancetype)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind withIndexPath:(NSIndexPath *)path {
    NSCollectionViewLayoutAttributes *result = [self layoutAttributesForItemWithIndexPath:path];
    result->_representedElementKind = [kind copy]; result->_representedElementCategory = NSCollectionElementCategorySupplementaryView;
    return result;
}
- (instancetype)init { if ((self=[super init])) _alpha=1; return self; }
- (NSSize)size { return _frame.size; }
- (void)setSize:(NSSize)size { NSPoint center=self.center; _frame.size=size; self.center=center; }
- (NSPoint)center { return NSMakePoint(NSMidX(_frame),NSMidY(_frame)); }
- (void)setCenter:(NSPoint)point { _frame.origin=NSMakePoint(point.x-_frame.size.width/2,point.y-_frame.size.height/2); }
- (id)copyWithZone:(NSZone *)zone {
    NSCollectionViewLayoutAttributes *copy = [[[self class] alloc] init];
    copy->_frame=_frame; copy->_alpha=_alpha; copy->_hidden=_hidden; copy->_zIndex=_zIndex;
    copy.indexPath=_indexPath; copy->_representedElementCategory=_representedElementCategory;
    copy->_representedElementKind=[_representedElementKind copy];
    return copy;
}
- (void)dealloc { [_indexPath release]; [_representedElementKind release]; [super dealloc]; }
@end

@interface NSCollectionView (MineCollectionLayout)
- (NSSize)mineViewportSize;
- (void)mineInvalidateCollectionLayout;
@end
@interface NSCollectionViewLayout ()
- (void)mineSetCollectionView:(NSCollectionView *)view;
@end
@implementation NSCollectionViewLayout {
    __weak NSCollectionView *_collection;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (NSCollectionView *)collectionView { return _collection; }
- (void)mineSetCollectionView:(NSCollectionView *)view { _collection=view; }
- (void)prepareLayout {}
- (void)invalidateLayout { [_collection mineInvalidateCollectionLayout]; }
- (NSSize)collectionViewContentSize { return _collection.bounds.size; }
- (NSArray *)layoutAttributesForElementsInRect:(NSRect)rect { return @[]; }
- (NSCollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path { return nil; }
- (NSCollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path { return nil; }
- (BOOL)shouldInvalidateLayoutForBoundsChange:(NSRect)bounds { return !NSEqualSizes(_collection.bounds.size,bounds.size); }
@end

namespace {
struct FlowBand {
    CGFloat start,end;
    NSUInteger first,count;
};
struct FlowSection { CGFloat start,end; NSUInteger header,footer; };
CGFloat extent(CGFloat value, CGFloat fallback=0) {
    return std::isfinite(value) && value >= 0 ? value : fallback;
}
NSRect flowRect(bool horizontal, CGFloat cross, CGFloat main, CGFloat crossSize, CGFloat mainSize) {
    return horizontal ? NSMakeRect(main,cross,mainSize,crossSize) : NSMakeRect(cross,main,crossSize,mainSize);
}
}
@implementation NSCollectionViewFlowLayout {
    NSArray *_attributes;
    NSDictionary *_byPath, *_supplementary;
    std::vector<FlowBand> _bands;
    std::vector<FlowSection> _sections;
    NSSize _contentSize;
}
- (instancetype)init {
    if ((self=[super init])) { _itemSize=NSMakeSize(50,50); _minimumLineSpacing=_minimumInteritemSpacing=10; }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        if ([coder containsValueForKey:@"NSItemSize"]) _itemSize=[coder decodeSizeForKey:@"NSItemSize"];
        if ([coder containsValueForKey:@"NSEstimatedItemSize"]) _estimatedItemSize=[coder decodeSizeForKey:@"NSEstimatedItemSize"];
        _headerReferenceSize=[coder decodeSizeForKey:@"NSHeaderReferenceSize"];
        _footerReferenceSize=[coder decodeSizeForKey:@"NSFooterReferenceSize"];
        if ([coder containsValueForKey:@"NSMinimumLineSpacing"]) _minimumLineSpacing=[coder decodeDoubleForKey:@"NSMinimumLineSpacing"];
        if ([coder containsValueForKey:@"NSMinimumInteritemSpacing"]) _minimumInteritemSpacing=[coder decodeDoubleForKey:@"NSMinimumInteritemSpacing"];
        _sectionInset=NSEdgeInsetsMake([coder decodeDoubleForKey:@"NSSectionInsetTop"], [coder decodeDoubleForKey:@"NSSectionInsetLeft"],
            [coder decodeDoubleForKey:@"NSSectionInsetBottom"], [coder decodeDoubleForKey:@"NSSectionInsetRight"]);
        _scrollDirection=(NSCollectionViewScrollDirection)[coder decodeIntegerForKey:@"NSScrollDirection"];
        _sectionHeadersPinToVisibleBounds=[coder decodeBoolForKey:@"NSSectionHeadersPinToVisibleBounds"];
        _sectionFootersPinToVisibleBounds=[coder decodeBoolForKey:@"NSSectionFootersPinToVisibleBounds"];
    }
    return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [super encodeWithCoder:coder];
    [coder encodeSize:_itemSize forKey:@"NSItemSize"];
    [coder encodeSize:_estimatedItemSize forKey:@"NSEstimatedItemSize"];
    [coder encodeSize:_headerReferenceSize forKey:@"NSHeaderReferenceSize"];
    [coder encodeSize:_footerReferenceSize forKey:@"NSFooterReferenceSize"];
    [coder encodeDouble:_minimumLineSpacing forKey:@"NSMinimumLineSpacing"];
    [coder encodeDouble:_minimumInteritemSpacing forKey:@"NSMinimumInteritemSpacing"];
    [coder encodeDouble:_sectionInset.top forKey:@"NSSectionInsetTop"];
    [coder encodeDouble:_sectionInset.left forKey:@"NSSectionInsetLeft"];
    [coder encodeDouble:_sectionInset.bottom forKey:@"NSSectionInsetBottom"];
    [coder encodeDouble:_sectionInset.right forKey:@"NSSectionInsetRight"];
    [coder encodeInteger:_scrollDirection forKey:@"NSScrollDirection"];
    [coder encodeBool:_sectionHeadersPinToVisibleBounds forKey:@"NSSectionHeadersPinToVisibleBounds"];
    [coder encodeBool:_sectionFootersPinToVisibleBounds forKey:@"NSSectionFootersPinToVisibleBounds"];
}
#define FLOW_SET(type, name, ivar) - (void)set##name:(type)value { ivar=value; [self invalidateLayout]; }
FLOW_SET(NSSize,ItemSize,_itemSize)
FLOW_SET(NSSize,EstimatedItemSize,_estimatedItemSize)
FLOW_SET(NSSize,HeaderReferenceSize,_headerReferenceSize)
FLOW_SET(NSSize,FooterReferenceSize,_footerReferenceSize)
FLOW_SET(CGFloat,MinimumLineSpacing,_minimumLineSpacing)
FLOW_SET(CGFloat,MinimumInteritemSpacing,_minimumInteritemSpacing)
FLOW_SET(NSEdgeInsets,SectionInset,_sectionInset)
FLOW_SET(NSCollectionViewScrollDirection,ScrollDirection,_scrollDirection)
FLOW_SET(BOOL,SectionHeadersPinToVisibleBounds,_sectionHeadersPinToVisibleBounds)
FLOW_SET(BOOL,SectionFootersPinToVisibleBounds,_sectionFootersPinToVisibleBounds)
#undef FLOW_SET
- (void)prepareLayout {
    NSCollectionView *view = self.collectionView;
    id<NSCollectionViewDelegateFlowLayout> delegate = (id)view.delegate;
    NSSize viewport = [view mineViewportSize];
    bool horizontal = _scrollDirection==NSCollectionViewScrollDirectionHorizontal;
    CGFloat available = std::max<CGFloat>(1,horizontal ? viewport.height : viewport.width);
    CGFloat main=0, largestCross=available;
    NSMutableArray *attributes = [NSMutableArray array];
    NSMutableDictionary *items = [NSMutableDictionary dictionary], *supplementary = [NSMutableDictionary dictionary];
    _bands.clear();
    _sections.clear();
    for (NSInteger section=0;section<view.numberOfSections;++section) {
        CGFloat sectionStart=main;
        NSEdgeInsets insets = [delegate respondsToSelector:@selector(collectionView:layout:insetForSectionAtIndex:)] ?
            [delegate collectionView:view layout:self insetForSectionAtIndex:section] : _sectionInset;
        CGFloat crossStart=extent(horizontal ? insets.top : insets.left), crossEnd=extent(horizontal ? insets.bottom : insets.right);
        CGFloat mainStart=extent(horizontal ? insets.left : insets.top), mainEnd=extent(horizontal ? insets.right : insets.bottom);
        CGFloat between = [delegate respondsToSelector:@selector(collectionView:layout:minimumInteritemSpacingForSectionAtIndex:)] ?
            [delegate collectionView:view layout:self minimumInteritemSpacingForSectionAtIndex:section] : _minimumInteritemSpacing;
        CGFloat line = [delegate respondsToSelector:@selector(collectionView:layout:minimumLineSpacingForSectionAtIndex:)] ?
            [delegate collectionView:view layout:self minimumLineSpacingForSectionAtIndex:section] : _minimumLineSpacing;
        between=extent(between); line=extent(line);
        NSIndexPath *sectionPath = [NSIndexPath indexPathForItem:0 inSection:section];
        NSSize header = [delegate respondsToSelector:@selector(collectionView:layout:referenceSizeForHeaderInSection:)] ?
            [delegate collectionView:view layout:self referenceSizeForHeaderInSection:section] : _headerReferenceSize;
        NSSize footer = [delegate respondsToSelector:@selector(collectionView:layout:referenceSizeForFooterInSection:)] ?
            [delegate collectionView:view layout:self referenceSizeForFooterInSection:section] : _footerReferenceSize;
        auto addSupplementary = [&](NSString *kind,NSSize size) -> NSUInteger {
            CGFloat depth=extent(horizontal?size.width:size.height);
            if (!depth) return NSNotFound;
            NSCollectionViewLayoutAttributes *entry=[NSCollectionViewLayoutAttributes layoutAttributesForSupplementaryViewOfKind:kind withIndexPath:sectionPath];
            entry.frame=flowRect(horizontal,0,main,available,depth);
            entry.zIndex=1;
            NSUInteger index=attributes.count;
            _bands.push_back({main,main+depth,index,1});
            [attributes addObject:entry]; supplementary[@[kind,sectionPath]]=entry;
            main += depth;
            return index;
        };
        NSUInteger headerIndex=addSupplementary(NSCollectionElementKindSectionHeader,header);
        main += mainStart;
        CGFloat cross=crossStart, depth=0;
        NSUInteger first=attributes.count;
        NSInteger count=[view numberOfItemsInSection:section];
        for (NSInteger item=0;item<count;++item) {
            NSIndexPath *path=[NSIndexPath indexPathForItem:item inSection:section];
            NSSize defaultSize = _estimatedItemSize.width>0 && _estimatedItemSize.height>0 ? _estimatedItemSize : _itemSize;
            NSSize size = [delegate respondsToSelector:@selector(collectionView:layout:sizeForItemAtIndexPath:)] ?
                [delegate collectionView:view layout:self sizeForItemAtIndexPath:path] : defaultSize;
            CGFloat c=extent(horizontal?size.height:size.width,1), d=extent(horizontal?size.width:size.height,1);
            if (cross>crossStart && cross+c+crossEnd>available+.001) {
                _bands.push_back({main,main+depth,first,attributes.count-first});
                main+=depth+line; cross=crossStart; depth=0; first=attributes.count;
            }
            NSCollectionViewLayoutAttributes *entry=[NSCollectionViewLayoutAttributes layoutAttributesForItemWithIndexPath:path];
            entry.frame=flowRect(horizontal,cross,main,c,d);
            [attributes addObject:entry]; items[path]=entry;
            largestCross=std::max(largestCross,cross+c+crossEnd);
            cross+=c+between; depth=std::max(depth,d);
        }
        if (attributes.count>first) { _bands.push_back({main,main+depth,first,attributes.count-first}); main+=depth; }
        main+=mainEnd;
        NSUInteger footerIndex=addSupplementary(NSCollectionElementKindSectionFooter,footer);
        _sections.push_back({sectionStart,main,headerIndex,footerIndex});
    }
    [_attributes release]; _attributes=[attributes copy];
    [_byPath release]; _byPath=[items copy];
    [_supplementary release]; _supplementary=[supplementary copy];
    _contentSize=horizontal ? NSMakeSize(main,largestCross) : NSMakeSize(largestCross,main);
}
- (NSSize)collectionViewContentSize { return _contentSize; }
- (NSArray *)layoutAttributesForElementsInRect:(NSRect)rect {
    BOOL horizontal=_scrollDirection==NSCollectionViewScrollDirectionHorizontal;
    CGFloat start=horizontal?NSMinX(rect):NSMinY(rect),end=horizontal?NSMaxX(rect):NSMaxY(rect);
    auto band = std::lower_bound(_bands.begin(),_bands.end(),start,[](const FlowBand &item,CGFloat point){return item.end<=point;});
    NSMutableArray *result=[NSMutableArray array];
    for (;band!=_bands.end() && band->start<end;++band)
        for (NSUInteger i=band->first;i<band->first+band->count;++i) {
            NSCollectionViewLayoutAttributes *entry=_attributes[i];
            if (entry.representedElementCategory==NSCollectionElementCategorySupplementaryView &&
                ((_sectionHeadersPinToVisibleBounds && [entry.representedElementKind isEqual:NSCollectionElementKindSectionHeader]) ||
                 (_sectionFootersPinToVisibleBounds && [entry.representedElementKind isEqual:NSCollectionElementKindSectionFooter]))) continue;
            if (NSIntersectsRect(entry.frame,rect)) [result addObject:entry];
        }
    if (_sectionHeadersPinToVisibleBounds || _sectionFootersPinToVisibleBounds) {
        NSRect visible=self.collectionView.visibleRect;
        CGFloat visibleStart=horizontal?NSMinX(visible):NSMinY(visible), visibleEnd=horizontal?NSMaxX(visible):NSMaxY(visible);
        auto section = std::lower_bound(_sections.begin(),_sections.end(),start,[](const FlowSection &item,CGFloat point){return item.end<=point;});
        for (;section!=_sections.end() && section->start<end;++section) {
            auto pin = [&](NSUInteger index,BOOL header) {
                if (index==NSNotFound) return;
                NSCollectionViewLayoutAttributes *entry=[[_attributes[index] copy] autorelease];
                NSRect frame=entry.frame;
                CGFloat depth=horizontal?frame.size.width:frame.size.height;
                CGFloat main=std::clamp(header ? visibleStart : visibleEnd-depth,section->start,std::max(section->start,section->end-depth));
                if (horizontal) frame.origin.x=main; else frame.origin.y=main;
                if (NSIntersectsRect(frame,rect)) { entry.frame=frame; [result addObject:entry]; }
            };
            if (_sectionHeadersPinToVisibleBounds) pin(section->header,YES);
            if (_sectionFootersPinToVisibleBounds) pin(section->footer,NO);
        }
    }
    return result;
}
- (NSCollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path { return _byPath[path]; }
- (NSCollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
    return kind && path ? _supplementary[@[kind,path]] : nil;
}
- (BOOL)shouldInvalidateLayoutForBoundsChange:(NSRect)bounds {
    return [super shouldInvalidateLayoutForBoundsChange:bounds];
}
- (void)dealloc { [_attributes release]; [_byPath release]; [_supplementary release]; [super dealloc]; }
@end

@interface NSCollectionViewItem ()
- (void)mineSetCollection:(NSCollectionView *)collection;
@end
@implementation NSCollectionViewItem {
    __weak NSCollectionView *_collection;
}
- (NSCollectionView *)collectionView { return _collection; }
- (void)mineSetCollection:(NSCollectionView *)collection { _collection=collection; }
- (void)setSelected:(BOOL)value { _selected=!!value; if (self.isViewLoaded) self.view.needsDisplay=YES; }
- (void)setHighlightState:(NSCollectionViewItemHighlightState)value { _highlightState=value; if (self.isViewLoaded) self.view.needsDisplay=YES; }
- (void)prepareForReuse { self.selected=NO; self.highlightState=NSCollectionViewItemHighlightNone; }
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        self.imageView=[coder decodeObjectForKey:@"NSImageView"]; self.textField=[coder decodeObjectForKey:@"NSTextField"];
        self.identifier=[coder decodeObjectForKey:@"NSIdentifier"];
    }
    return self;
}
- (void)dealloc { [_imageView release]; [_textField release]; [_identifier release]; [super dealloc]; }
@end

@interface MineCollectionCellView : NSView
@property(nonatomic,assign) NSCollectionViewItem *item;
@end
@implementation MineCollectionCellView
- (void)drawRect:(NSRect)rect {
    if (_item.selected) { [NSColor.selectedControlColor setFill]; NSRectFill(self.bounds); }
}
@end
@interface MineCollectionItem : NSCollectionViewItem
@end
@implementation MineCollectionItem
- (void)loadView {
    MineCollectionCellView *view=[[[MineCollectionCellView alloc] initWithFrame:NSMakeRect(0,0,50,50)] autorelease];
    view.item=self;
    self.textField=[NSTextField labelWithString:@""];
    self.textField.frame=NSInsetRect(view.bounds,3,3);
    self.textField.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
    [view addSubview:self.textField]; self.view=view;
}
- (void)setRepresentedObject:(id)object { [super setRepresentedObject:object]; (void)self.view; self.textField.stringValue=[object description] ?: @""; }
@end

// Recent Interface Builder archives store the layout inside this object.
@interface _NSCollectionViewCore : NSObject
@property(readonly, retain) NSCollectionViewLayout *layout;
@end
@implementation _NSCollectionViewCore
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super init])) _layout=[[coder decodeObjectForKey:@"UICollectionLayout"] retain];
    return self;
}
- (void)dealloc { [_layout release]; [super dealloc]; }
@end
@implementation NSCollectionView {
    __weak id<NSCollectionViewDataSource> _dataSource;
    __weak id<NSCollectionViewDelegate> _delegate;
    NSCollectionViewLayout *_layout;
    NSMutableDictionary *_items,*_supplementaryViews,*_classes,*_nibs,*_pools;
    NSSet *_selectionIndexPaths;
    NSArray *_content;
    NSSize _viewport;
    BOOL _layoutInvalid, _layingOut, _updatesPending;
    NSUInteger _batch;
}
- (instancetype)initWithFrame:(NSRect)rect {
    if ((self=[super initWithFrame:rect])) {
        _items=[NSMutableDictionary new]; _supplementaryViews=[NSMutableDictionary new];
        _classes=[NSMutableDictionary new]; _nibs=[NSMutableDictionary new]; _pools=[NSMutableDictionary new];
        _selectionIndexPaths=[NSSet new]; _allowsEmptySelection=YES;
        self.collectionViewLayout=[[[NSCollectionViewFlowLayout alloc] init] autorelease];
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        self.selectable=[coder decodeBoolForKey:@"NSSelectable"];
        self.allowsMultipleSelection=[coder decodeBoolForKey:@"NSAllowsMultipleSelection"];
        self.itemPrototype=[coder decodeObjectForKey:@"NSItemPrototype"];
        self.content=[coder decodeObjectForKey:@"NSContent"];
        self.backgroundColors=[coder decodeObjectForKey:@"NSBackgroundColors"];
        if ([coder containsValueForKey:@"NSAvoidsEmptySelection"])
            self.allowsEmptySelection=![coder decodeBoolForKey:@"NSAvoidsEmptySelection"];
        NSCollectionViewLayout *layout=[coder decodeObjectForKey:@"NSCollectionViewLayout"];
        if (!layout) {
            _NSCollectionViewCore *core=[coder decodeObjectForKey:@"NSCollectionViewCore"];
            if ([core isKindOfClass:_NSCollectionViewCore.class]) layout=core.layout;
        }
        if (layout) self.collectionViewLayout=layout;
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)rect { NSColor *background=_backgroundColors.firstObject; if (background) { [background setFill]; NSRectFill(rect); } }
- (id<NSCollectionViewDataSource>)dataSource { return _dataSource; }
- (void)setDataSource:(id<NSCollectionViewDataSource>)source { if (_dataSource!=source) { _dataSource=source; [self reloadData]; } }
- (id<NSCollectionViewDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSCollectionViewDelegate>)delegate { _delegate=delegate; [self mineInvalidateCollectionLayout]; }
- (NSArray *)content { return _content; }
- (void)setContent:(NSArray *)content { NSArray *copy=[content copy]; [_content release]; _content=copy; [self reloadData]; }
- (NSCollectionViewLayout *)collectionViewLayout { return _layout; }
- (void)setCollectionViewLayout:(NSCollectionViewLayout *)layout {
    if (layout==_layout || ![layout isKindOfClass:NSCollectionViewLayout.class]) return;
    if (layout.collectionView && layout.collectionView!=self) mineRaise(NSInvalidArgumentException,@"Collection layout already belongs to a view");
    [layout retain]; [_layout mineSetCollectionView:nil]; [_layout release]; _layout=layout;
    [_layout mineSetCollectionView:self]; [self mineInvalidateCollectionLayout];
}
- (NSInteger)numberOfSections {
    if ([_dataSource respondsToSelector:@selector(numberOfSectionsInCollectionView:)])
        return std::max<NSInteger>(0,[_dataSource numberOfSectionsInCollectionView:self]);
    return 1;
}
- (NSInteger)numberOfItemsInSection:(NSInteger)section {
    if (section<0 || section>=self.numberOfSections) return 0;
    return _dataSource ? std::max<NSInteger>(0,[_dataSource collectionView:self numberOfItemsInSection:section]) : (NSInteger)_content.count;
}
- (NSSize)mineViewportSize { NSClipView *clip=self.enclosingScrollView.contentView; return clip ? clip.bounds.size : self.bounds.size; }
- (void)mineInvalidateCollectionLayout { _layoutInvalid=YES; self.needsLayout=YES; }
- (BOOL)mineValidPath:(NSIndexPath *)path {
    return [path isKindOfClass:NSIndexPath.class] && path.length==2 && path.section>=0 && path.section<self.numberOfSections &&
        path.item>=0 && path.item<[self numberOfItemsInSection:path.section];
}
- (void)registerClass:(Class)cls forItemWithIdentifier:(NSString *)identifier {
    if (!identifier.length || (cls && ![cls isSubclassOfClass:NSCollectionViewItem.class])) mineRaise(NSInvalidArgumentException,@"Invalid collection item registration");
    [_pools removeObjectForKey:identifier]; [_nibs removeObjectForKey:identifier];
    if (cls) _classes[identifier]=cls; else [_classes removeObjectForKey:identifier];
}
- (void)registerNib:(NSNib *)nib forItemWithIdentifier:(NSString *)identifier {
    if (!identifier.length || (nib && ![nib isKindOfClass:NSNib.class])) mineRaise(NSInvalidArgumentException,@"Invalid collection nib registration");
    [_pools removeObjectForKey:identifier]; [_classes removeObjectForKey:identifier];
    if (nib) _nibs[identifier]=nib; else [_nibs removeObjectForKey:identifier];
}
- (NSCollectionViewItem *)makeItemWithIdentifier:(NSString *)identifier forIndexPath:(NSIndexPath *)path {
    if (!identifier.length) mineRaise(NSInvalidArgumentException,@"Missing collection item identifier");
    NSMutableArray *pool=_pools[identifier];
    NSCollectionViewItem *item=[[[pool lastObject] retain] autorelease];
    if (item) { [pool removeLastObject]; [item prepareForReuse]; }
    else {
        NSNib *nib=_nibs[identifier];
        if (nib) {
            NSArray *objects=nil;
            [nib instantiateWithOwner:self topLevelObjects:&objects];
            for (id object in objects) if ([object isKindOfClass:NSCollectionViewItem.class]) { item=object; break; }
        } else {
            Class cls=_classes[identifier];
            if (cls) item=[[[cls alloc] initWithNibName:nil bundle:nil] autorelease];
        }
    }
    if (!item) mineRaise(NSInvalidArgumentException,@"Collection item class or nib is unavailable");
    item.identifier=identifier;
    [item mineSetCollection:self];
    return item;
}
- (void)mineRecycle:(NSIndexPath *)path {
    NSCollectionViewItem *item=[[_items[path] retain] autorelease];
    if (!item) return;
    [_items removeObjectForKey:path];
    [item.view removeFromSuperview]; [item mineSetCollection:nil];
    if ([_delegate respondsToSelector:@selector(collectionView:didEndDisplayingItem:forRepresentedObjectAtIndexPath:)])
        [_delegate collectionView:self didEndDisplayingItem:item forRepresentedObjectAtIndexPath:path];
    NSString *identifier=item.identifier;
    if (identifier.length && (_classes[identifier] || _nibs[identifier])) {
        NSMutableArray *pool=_pools[identifier];
        if (!pool) { pool=[NSMutableArray array]; _pools[identifier]=pool; }
        if (pool.count<64) [pool addObject:item];
    }
}
- (void)reloadData {
    if (_batch) { _updatesPending=YES; return; }
    for (NSIndexPath *path in _items.allKeys) [self mineRecycle:path];
    for (NSView *view in _supplementaryViews.allValues) [view removeFromSuperview];
    [_supplementaryViews removeAllObjects];
    [self setSelectionIndexPaths:_selectionIndexPaths];
    [self mineInvalidateCollectionLayout];
}
- (void)reloadItemsAtIndexPaths:(NSSet *)paths { for (NSIndexPath *path in paths) [self mineRecycle:path]; [self mineInvalidateCollectionLayout]; }
- (void)insertItemsAtIndexPaths:(NSSet *)paths { [self reloadData]; }
- (void)deleteItemsAtIndexPaths:(NSSet *)paths { [self reloadData]; }
- (void)moveItemAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to { [self reloadData]; }
- (void)performBatchUpdates:(void (^)(void))updates completionHandler:(void (^)(BOOL))completion {
    ++_batch;
    BOOL success=NO;
    @try { if (updates) updates(); success=YES; }
    @finally {
        --_batch;
        if (!_batch && _updatesPending) { _updatesPending=NO; [self reloadData]; }
        if (completion) completion(success);
    }
}
- (void)layout {
    [super layout];
    if (_layingOut) return;
    _layingOut=YES;
    @try {
        NSSize viewport=[self mineViewportSize];
        if (_layoutInvalid || !NSEqualSizes(viewport,_viewport)) {
            _layoutInvalid=NO; _viewport=viewport;
            [_layout prepareLayout];
            if (self.enclosingScrollView.documentView==self) {
                NSSize size=_layout.collectionViewContentSize;
                [self setFrameSize:NSMakeSize(std::max(size.width,viewport.width),std::max(size.height,viewport.height))];
            }
        }
        NSArray *entries=[_layout layoutAttributesForElementsInRect:self.visibleRect];
        NSMutableSet *wanted=[NSMutableSet set], *supplementary=[NSMutableSet set];
        for (NSCollectionViewLayoutAttributes *entry in entries) {
            if (entry.hidden || !entry.indexPath) continue;
            if (entry.representedElementCategory==NSCollectionElementCategoryItem) [wanted addObject:entry.indexPath];
            else if (entry.representedElementKind) [supplementary addObject:@[entry.representedElementKind,entry.indexPath]];
        }
        for (NSIndexPath *path in _items.allKeys) if (![wanted containsObject:path]) [self mineRecycle:path];
        for (NSArray *key in _supplementaryViews.allKeys) if (![supplementary containsObject:key]) {
            [_supplementaryViews[key] removeFromSuperview]; [_supplementaryViews removeObjectForKey:key];
        }
        for (NSCollectionViewLayoutAttributes *entry in entries) {
            NSIndexPath *path=entry.indexPath;
            if (entry.hidden || !path) continue;
            NSView *view=nil;
            if (entry.representedElementCategory==NSCollectionElementCategoryItem) {
                NSCollectionViewItem *item=_items[path];
                if (!item && [self mineValidPath:path]) {
                    if (_dataSource) item=[_dataSource collectionView:self itemForRepresentedObjectAtIndexPath:path];
                    else {
                        Class type=_itemPrototype ? [_itemPrototype class] : MineCollectionItem.class;
                        item=[[[type alloc] initWithNibName:_itemPrototype.nibName bundle:_itemPrototype.nibBundle] autorelease];
                        item.representedObject=_content[path.item];
                    }
                    if (![item isKindOfClass:NSCollectionViewItem.class] || !item.view) continue;
                    [item mineSetCollection:self]; item.selected=[_selectionIndexPaths containsObject:path]; _items[path]=item;
                    if ([_delegate respondsToSelector:@selector(collectionView:willDisplayItem:forRepresentedObjectAtIndexPath:)])
                        [_delegate collectionView:self willDisplayItem:item forRepresentedObjectAtIndexPath:path];
                }
                view=item.view;
            } else if (entry.representedElementKind && [_dataSource respondsToSelector:@selector(collectionView:viewForSupplementaryElementOfKind:atIndexPath:)]) {
                NSArray *key=@[entry.representedElementKind,path];
                view=_supplementaryViews[key];
                if (!view) {
                    view=[_dataSource collectionView:self viewForSupplementaryElementOfKind:entry.representedElementKind atIndexPath:path];
                    if (view) _supplementaryViews[key]=view;
                }
            }
            if (!view) continue;
            view.frame=entry.frame; view.alphaValue=entry.alpha;
            if (view.superview!=self || entry.zIndex>0) [self addSubview:view];
        }
    } @finally { _layingOut=NO; }
}
- (NSArray *)visibleItems { [self layoutSubtreeIfNeeded]; return _items.allValues; }
- (NSSet *)indexPathsForVisibleItems { [self layoutSubtreeIfNeeded]; return [NSSet setWithArray:_items.allKeys]; }
- (NSCollectionViewItem *)itemAtIndexPath:(NSIndexPath *)path { [self layoutSubtreeIfNeeded]; return path ? _items[path] : nil; }
- (NSIndexPath *)indexPathForItem:(NSCollectionViewItem *)item {
    for (NSIndexPath *path in _items) if (_items[path]==item) return path;
    return nil;
}
- (NSIndexPath *)indexPathForItemAtPoint:(NSPoint)point {
    [self layoutSubtreeIfNeeded];
    for (NSCollectionViewLayoutAttributes *entry in [_layout layoutAttributesForElementsInRect:NSMakeRect(point.x,point.y,1,1)])
        if (entry.representedElementCategory==NSCollectionElementCategoryItem && !entry.hidden && NSPointInRect(point,entry.frame)) return entry.indexPath;
    return nil;
}
- (NSSet *)selectionIndexPaths { return _selectionIndexPaths; }
- (void)setSelectionIndexPaths:(NSSet *)paths {
    NSMutableSet *selected=[NSMutableSet set];
    for (NSIndexPath *path in paths) if ([self mineValidPath:path]) [selected addObject:path];
    if (!_allowsMultipleSelection && selected.count>1) selected=[NSMutableSet setWithObject:[selected.allObjects sortedArrayUsingSelector:@selector(compare:)].firstObject];
    if (!selected.count && !_allowsEmptySelection)
        for (NSInteger section=0;section<self.numberOfSections;++section) if ([self numberOfItemsInSection:section]) {
            [selected addObject:[NSIndexPath indexPathForItem:0 inSection:section]]; break;
        }
    NSSet *copy=[selected copy]; [_selectionIndexPaths release]; _selectionIndexPaths=copy;
    for (NSIndexPath *path in _items) [(NSCollectionViewItem *)_items[path] setSelected:[selected containsObject:path]];
}
- (NSIndexSet *)selectionIndexes {
    NSMutableIndexSet *indexes=[NSMutableIndexSet indexSet];
    for (NSIndexPath *path in _selectionIndexPaths) if (!path.section) [indexes addIndex:path.item];
    return [[indexes copy] autorelease];
}
- (void)setSelectionIndexes:(NSIndexSet *)indexes {
    NSMutableSet *paths=[NSMutableSet set];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger item,BOOL *stop){ [paths addObject:[NSIndexPath indexPathForItem:item inSection:0]]; }];
    self.selectionIndexPaths=paths;
}
- (void)selectItemsAtIndexPaths:(NSSet *)paths scrollPosition:(NSCollectionViewScrollPosition)position {
    self.selectionIndexPaths=_allowsMultipleSelection ? [_selectionIndexPaths setByAddingObjectsFromSet:paths] : paths;
    if (position) [self scrollToItemsAtIndexPaths:paths scrollPosition:position];
}
- (void)deselectItemsAtIndexPaths:(NSSet *)paths {
    NSMutableSet *remaining=[[_selectionIndexPaths mutableCopy] autorelease]; [remaining minusSet:paths]; self.selectionIndexPaths=remaining;
}
- (void)mouseDown:(NSEvent *)event {
    if (!_selectable) { [super mouseDown:event]; return; }
    NSIndexPath *path=[self indexPathForItemAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
    BOOL extend=_allowsMultipleSelection && (event.modifierFlags & NSEventModifierFlagCommand);
    NSMutableSet *next=extend ? [[_selectionIndexPaths mutableCopy] autorelease] : [NSMutableSet set];
    if (path) {
        if (extend && [next containsObject:path]) [next removeObject:path]; else [next addObject:path];
    }
    NSMutableSet *add=[[next mutableCopy] autorelease]; [add minusSet:_selectionIndexPaths];
    NSMutableSet *remove=[[_selectionIndexPaths mutableCopy] autorelease]; [remove minusSet:next];
    NSSet *acceptedAdd=add, *acceptedRemove=remove;
    if (add.count && [_delegate respondsToSelector:@selector(collectionView:shouldSelectItemsAtIndexPaths:)])
        acceptedAdd=[_delegate collectionView:self shouldSelectItemsAtIndexPaths:add];
    if (remove.count && [_delegate respondsToSelector:@selector(collectionView:shouldDeselectItemsAtIndexPaths:)])
        acceptedRemove=[_delegate collectionView:self shouldDeselectItemsAtIndexPaths:remove];
    NSMutableSet *desired=[[_selectionIndexPaths mutableCopy] autorelease];
    if (acceptedRemove) [desired minusSet:acceptedRemove];
    if (acceptedAdd) [desired unionSet:acceptedAdd];
    NSSet *old=[[_selectionIndexPaths retain] autorelease]; self.selectionIndexPaths=desired;
    [add setSet:_selectionIndexPaths]; [add minusSet:old];
    [remove setSet:old]; [remove minusSet:_selectionIndexPaths];
    if (remove.count && [_delegate respondsToSelector:@selector(collectionView:didDeselectItemsAtIndexPaths:)])
        [_delegate collectionView:self didDeselectItemsAtIndexPaths:remove];
    if (add.count && [_delegate respondsToSelector:@selector(collectionView:didSelectItemsAtIndexPaths:)])
        [_delegate collectionView:self didSelectItemsAtIndexPaths:add];
}
- (void)scrollToItemsAtIndexPaths:(NSSet *)paths scrollPosition:(NSCollectionViewScrollPosition)position {
    [self layoutSubtreeIfNeeded];
    NSRect combined=NSZeroRect;
    for (NSIndexPath *path in paths) {
        NSCollectionViewLayoutAttributes *entry=[_layout layoutAttributesForItemAtIndexPath:path];
        if (entry) combined=NSIsEmptyRect(combined) ? entry.frame : NSUnionRect(combined,entry.frame);
    }
    if (NSIsEmptyRect(combined)) return;
    NSClipView *clip=self.enclosingScrollView.contentView;
    if (!clip) return;
    if (!position || (position & (NSCollectionViewScrollPositionNearestHorizontalEdge|NSCollectionViewScrollPositionNearestVerticalEdge))) {
        [self scrollRectToVisible:combined]; return;
    }
    NSRect rect=[self convertRect:combined toView:clip]; NSPoint target=clip.bounds.origin; NSSize size=clip.bounds.size;
    if (position & NSCollectionViewScrollPositionTop) target.y=NSMinY(rect);
    else if (position & NSCollectionViewScrollPositionCenteredVertically) target.y=NSMidY(rect)-size.height/2;
    else if (position & NSCollectionViewScrollPositionBottom) target.y=NSMaxY(rect)-size.height;
    BOOL rightToLeft=self.userInterfaceLayoutDirection==NSUserInterfaceLayoutDirectionRightToLeft;
    if (position & (NSCollectionViewScrollPositionLeft|(rightToLeft?NSCollectionViewScrollPositionTrailingEdge:NSCollectionViewScrollPositionLeadingEdge))) target.x=NSMinX(rect);
    else if (position & NSCollectionViewScrollPositionCenteredHorizontally) target.x=NSMidX(rect)-size.width/2;
    else if (position & (NSCollectionViewScrollPositionRight|(rightToLeft?NSCollectionViewScrollPositionLeadingEdge:NSCollectionViewScrollPositionTrailingEdge))) target.x=NSMaxX(rect)-size.width;
    [clip scrollToPoint:target];
}
- (void)dealloc {
    [_layout mineSetCollectionView:nil]; [_layout release];
    [_items release]; [_supplementaryViews release]; [_classes release]; [_nibs release]; [_pools release];
    [_selectionIndexPaths release]; [_content release]; [_backgroundColors release]; [_itemPrototype release];
    [super dealloc];
}
@end
