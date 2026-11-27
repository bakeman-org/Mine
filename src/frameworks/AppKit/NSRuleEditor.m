/* SPDX-License-Identifier: MIT */
#import "../Foundation/FoundationPrivate.h"
#import "AppKitPrivate.h"
#import <AppKit/NSPredicateEditor.h>
#include <sys/param.h>

NSNotificationName const NSRuleEditorRowsDidChangeNotification=@"NSRuleEditorRowsDidChangeNotification";
#define RULE_PART(key) NSRuleEditorPredicatePartKey const key=@#key
RULE_PART(NSRuleEditorPredicateLeftExpression);
RULE_PART(NSRuleEditorPredicateRightExpression);
RULE_PART(NSRuleEditorPredicateComparisonModifier);
RULE_PART(NSRuleEditorPredicateOptions);
RULE_PART(NSRuleEditorPredicateOperatorType);
RULE_PART(NSRuleEditorPredicateCustomSelector);
RULE_PART(NSRuleEditorPredicateCompoundType);
#undef RULE_PART

@interface MineRuleRow : NSObject {
@public
    NSRuleEditorRowType type;
    MineRuleRow *parent;
    NSArray *criteria,*values;
    NSPredicateEditorRowTemplate *rowTemplate;
    NSPredicate *original;
    NSMutableArray<MineRuleRow *> *children;
}
@end
@implementation MineRuleRow
- (instancetype)init { if ((self=[super init])) children=[NSMutableArray new];return self; }
- (void)dealloc { [criteria release];[values release];[rowTemplate release];[original release];[children release];[super dealloc]; }
@end

static void flattenRows(NSArray<MineRuleRow *> *rows,NSMutableArray *result) {
    for (MineRuleRow *row in rows) { [result addObject:row];flattenRows(row->children,result); }
}
static NSPredicate *compoundPredicate(NSCompoundPredicateType type,NSArray<NSPredicate *> *children) {
    if (type>NSOrPredicateType || (type==NSNotPredicateType && children.count!=1)) return nil;
    return [[[NSCompoundPredicate alloc] initWithType:type subpredicates:children] autorelease];
}

@interface NSRuleEditor () <NSTextFieldDelegate>
- (void)mineReplaceRows:(NSArray<MineRuleRow *> *)rows;
- (void)minePrepareRow:(MineRuleRow *)row atIndex:(NSInteger)index;
- (NSPredicate *)minePredicateForRow:(MineRuleRow *)row atIndex:(NSInteger)index children:(NSArray *)children;
- (void)mineRebuildViews;
@end

@implementation NSRuleEditor {
    NSMutableArray<MineRuleRow *> *_roots;
    NSArray<MineRuleRow *> *_rows;
    NSIndexSet *_selectedRows;
    NSPredicate *_predicate;
    __weak id<NSRuleEditorDelegate> _delegate;
}
@synthesize editable=_editable, rowHeight=_rowHeight;
@synthesize nestingMode=_nestingMode,canRemoveAllRows=_canRemoveAllRows;
@synthesize formattingDictionary=_formattingDictionary, formattingStringsFilename=_formattingStringsFilename;
- (void)mineInitializeRows {
    _roots=[NSMutableArray new];_rows=[NSArray new];_selectedRows=[NSIndexSet new];
    _editable=YES;_nestingMode=NSRuleEditorNestingModeCompound;_rowHeight=28;
    if (!self.cell) self.cell=[[[NSActionCell alloc] init] autorelease];
}
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) [self mineInitializeRows];
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        [self mineInitializeRows];
        if ([coder containsValueForKey:@"NSEditable"]) self.editable=[coder decodeBoolForKey:@"NSEditable"];
        if ([coder containsValueForKey:@"NSCanRemoveAllRows"]) self.canRemoveAllRows=[coder decodeBoolForKey:@"NSCanRemoveAllRows"];
        if ([coder containsValueForKey:@"NSNestingMode"]) self.nestingMode=[coder decodeIntegerForKey:@"NSNestingMode"];
        if ([coder containsValueForKey:@"NSRowHeight"]) self.rowHeight=[coder decodeDoubleForKey:@"NSRowHeight"];
    }
    return self;
}
- (void)dealloc {
    [_roots release];[_rows release];[_selectedRows release];[_predicate release];
    [_formattingDictionary release];[_formattingStringsFilename release];[super dealloc];
}
- (BOOL)isFlipped { return YES; }
- (NSInteger)numberOfRows { return (NSInteger)_rows.count; }
- (NSIndexSet *)selectedRowIndexes { return _selectedRows; }
- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric,MAX(1,self.numberOfRows)*_rowHeight); }
- (MineRuleRow *)mineRowAtIndex:(NSInteger)index {
    if (index<0 || index>=self.numberOfRows) mineRaise(NSRangeException,@"Rule row index is outside the editor");
    return _rows[(NSUInteger)index];
}
- (NSInteger)mineIndexOfRow:(MineRuleRow *)row {
    NSUInteger index=row ? [_rows indexOfObjectIdenticalTo:row] : NSNotFound;
    return index==NSNotFound ? -1 : (NSInteger)index;
}
- (void)setNestingMode:(NSRuleEditorNestingMode)mode {
    if (mode>NSRuleEditorNestingModeSimple) mineRaise(NSInvalidArgumentException,@"Invalid rule editor nesting mode");
    _nestingMode=mode;[self mineRebuildViews];
}
- (void)setEditable:(BOOL)value { _editable=value;[self mineRebuildViews]; }
- (void)setEnabled:(BOOL)value { [super setEnabled:value];[self mineRebuildViews]; }
- (void)setCanRemoveAllRows:(BOOL)value { _canRemoveAllRows=value;[self mineRebuildViews]; }
- (void)setRowHeight:(CGFloat)height {
    if (!isfinite(height) || height<=0) return;
    _rowHeight=height;[self invalidateIntrinsicContentSize];self.needsLayout=YES;
}
- (void)setDelegate:(id<NSRuleEditorDelegate>)delegate { _delegate=delegate;[self reloadCriteria]; }
- (id<NSRuleEditorDelegate>)delegate { return _delegate; }
- (void)setFormattingDictionary:(NSDictionary *)dictionary {
    NSDictionary *copy=[dictionary copy];[_formattingDictionary release];_formattingDictionary=copy;
    [_formattingStringsFilename release];_formattingStringsFilename=nil;
    [self mineRebuildViews];
}
- (void)setFormattingStringsFilename:(NSString *)filename {
    NSString *name=[filename copy];[_formattingStringsFilename release];_formattingStringsFilename=name;
    NSDictionary *values=nil;
    if (name.length) {
        NSString *resource=[NSBundle.mainBundle pathForResource:name.stringByDeletingPathExtension ofType:@"strings"];
        values=resource ? [NSDictionary dictionaryWithContentsOfFile:resource] : nil;
    }
    [_formattingDictionary release];_formattingDictionary=[values copy];[self mineRebuildViews];
}
- (NSArray *)criteriaForRow:(NSInteger)row { return [self mineRowAtIndex:row]->criteria ?: @[]; }
- (NSArray *)displayValuesForRow:(NSInteger)row { return [self mineRowAtIndex:row]->values ?: @[]; }
- (NSRuleEditorRowType)rowTypeForRow:(NSInteger)row { return [self mineRowAtIndex:row]->type; }
- (NSInteger)parentRowForRow:(NSInteger)row { return [self mineIndexOfRow:[self mineRowAtIndex:row]->parent]; }
- (NSIndexSet *)subrowIndexesForRow:(NSInteger)row {
    NSArray *children=row==-1 ? _roots : [self mineRowAtIndex:row]->children;
    NSMutableIndexSet *indexes=[NSMutableIndexSet indexSet];
    for (MineRuleRow *child in children) [indexes addIndex:(NSUInteger)[self mineIndexOfRow:child]];
    return [[indexes copy] autorelease];
}
- (NSInteger)rowForDisplayValue:(id)value {
    for (NSUInteger i=0;i<_rows.count;++i) if ([_rows[i]->values containsObject:value]) return (NSInteger)i;
    return -1;
}
- (void)selectRowIndexes:(NSIndexSet *)indexes byExtendingSelection:(BOOL)extend {
    if (indexes.count && indexes.lastIndex>=_rows.count) mineRaise(NSRangeException,@"Invalid rule editor selection");
    NSMutableIndexSet *selected=extend ? [[_selectedRows mutableCopy] autorelease] : [NSMutableIndexSet indexSet];
    if (indexes) [selected addIndexes:indexes];
    [_selectedRows release];_selectedRows=[selected copy];self.needsDisplay=YES;
}
- (NSArray *)mineCandidatesForCriterion:(id)criterion rowType:(NSRuleEditorRowType)type {
    id<NSRuleEditorDelegate> delegate=self.delegate;
    if (![delegate respondsToSelector:@selector(ruleEditor:numberOfChildrenForCriterion:withRowType:)] ||
        ![delegate respondsToSelector:@selector(ruleEditor:child:forCriterion:withRowType:)]) return @[];
    NSInteger count=[delegate ruleEditor:self numberOfChildrenForCriterion:criterion withRowType:type];
    NSMutableArray *choices=[NSMutableArray array];
    for (NSInteger i=0;i<count;++i) {
        id item=[delegate ruleEditor:self child:i forCriterion:criterion withRowType:type];
        if (item) [choices addObject:item];
    }
    return choices;
}
- (id)mineDisplayValueForCriterion:(id)criterion atIndex:(NSInteger)row {
    id<NSRuleEditorDelegate> delegate=self.delegate;
    return [delegate respondsToSelector:@selector(ruleEditor:displayValueForCriterion:inRow:)] ?
        [delegate ruleEditor:self displayValueForCriterion:criterion inRow:row] : [criterion description];
}
- (void)mineSetCriteria:(NSArray *)criteria displayValues:(NSArray *)values row:(MineRuleRow *)row {
    NSArray *newCriteria=[criteria copy],*newValues=[values copy];
    [row->criteria release];row->criteria=newCriteria;[row->values release];row->values=newValues;
}
- (void)mineCompleteCriteria:(NSMutableArray *)criteria values:(NSMutableArray *)values row:(MineRuleRow *)row index:(NSInteger)index {
    while (criteria.count<64) {
        id choice=[self mineCandidatesForCriterion:criteria.lastObject rowType:row->type].firstObject;
        if (!choice || [criteria containsObject:choice]) break;
        [criteria addObject:choice];
        [values addObject:[self mineDisplayValueForCriterion:choice atIndex:index] ?: NSNull.null];
    }
    [self mineSetCriteria:criteria displayValues:values row:row];
}
- (void)minePrepareRow:(MineRuleRow *)row atIndex:(NSInteger)index {
    NSMutableArray *criteria=[NSMutableArray array],*values=[NSMutableArray array];
    for (id existing in row->criteria) {
        if (![[self mineCandidatesForCriterion:criteria.lastObject rowType:row->type] containsObject:existing]) break;
        [criteria addObject:existing];[values addObject:[self mineDisplayValueForCriterion:existing atIndex:index] ?: NSNull.null];
    }
    [self mineCompleteCriteria:criteria values:values row:row index:index];
}
- (void)reloadCriteria {
    for (NSUInteger i=0;i<_rows.count;++i) [self minePrepareRow:_rows[i] atIndex:(NSInteger)i];
    [self mineRebuildViews];[self reloadPredicate];
}
- (void)setCriteria:(NSArray *)criteria andDisplayValues:(NSArray *)values forRowAtIndex:(NSInteger)index {
    if (criteria.count!=values.count) mineRaise(NSInvalidArgumentException,@"Rule criteria and display values must correspond");
    [self mineSetCriteria:criteria displayValues:values row:[self mineRowAtIndex:index]];
    [self mineRowsDidChange];
}
- (void)mineReindexRows {
    NSMutableArray *rows=[NSMutableArray array];flattenRows(_roots,rows);
    NSArray *copy=[rows copy];[_rows release];_rows=copy;
    NSMutableIndexSet *valid=[NSMutableIndexSet indexSet];
    [_selectedRows enumerateIndexesUsingBlock:^(NSUInteger index,BOOL *stop) {
        if (index>=rows.count) *stop=YES;
        else [valid addIndex:index];
    }];
    [self selectRowIndexes:valid byExtendingSelection:NO];
}
- (void)mineRowsDidChange {
    [self mineRebuildViews];[self invalidateIntrinsicContentSize];[self reloadPredicate];
    NSNotification *note=[NSNotification notificationWithName:NSRuleEditorRowsDidChangeNotification object:self];
    [NSNotificationCenter.defaultCenter postNotification:note];
    if ([self.delegate respondsToSelector:@selector(ruleEditorRowsDidChange:)]) [self.delegate ruleEditorRowsDidChange:note];
}
- (void)mineReplaceRows:(NSArray<MineRuleRow *> *)rows {
    [_roots setArray:rows];[self mineReindexRows];[self mineRowsDidChange];
}
- (void)insertRowAtIndex:(NSInteger)index withRowType:(NSRuleEditorRowType)type asSubrowOfRow:(NSInteger)parentIndex animate:(BOOL)animate {
    (void)animate;
    if (index<0 || index>self.numberOfRows || parentIndex< -1 || type>NSRuleEditorRowTypeCompound)
        mineRaise(NSInvalidArgumentException,@"Invalid rule row insertion");
    MineRuleRow *parent=parentIndex==-1 ? nil : [self mineRowAtIndex:parentIndex];
    if ((parent && (parent->type!=NSRuleEditorRowTypeCompound || index<=parentIndex)) ||
        (_nestingMode==NSRuleEditorNestingModeSingle && _rows.count) ||
        (_nestingMode<=NSRuleEditorNestingModeList && (parent || type!=NSRuleEditorRowTypeSimple)) ||
        (_nestingMode==NSRuleEditorNestingModeSimple && ((parent && (parent->parent || type==NSRuleEditorRowTypeCompound)) ||
         (!parent && _roots.count)))) mineRaise(NSInvalidArgumentException,@"Rule row is incompatible with the nesting mode");
    NSMutableArray *siblings=parent ? parent->children : _roots;
    MineRuleRow *row=[[[MineRuleRow alloc] init] autorelease];row->parent=parent;row->type=type;
    NSUInteger position=0;
    while (position<siblings.count && [self mineIndexOfRow:siblings[position]]<index) ++position;
    [siblings insertObject:row atIndex:position];[self mineReindexRows];
    [self minePrepareRow:row atIndex:[self mineIndexOfRow:row]];[self mineRowsDidChange];
}
- (void)addRow:(id)sender {
    (void)sender;
    if (_nestingMode==NSRuleEditorNestingModeSingle && _rows.count) return;
    NSInteger parent=-1;
    NSRuleEditorRowType type=NSRuleEditorRowTypeSimple;
    if (_nestingMode==NSRuleEditorNestingModeSimple) {
        if (_roots.count) parent=0;
        else type=NSRuleEditorRowTypeCompound;
    }
    [self insertRowAtIndex:self.numberOfRows withRowType:type asSubrowOfRow:parent animate:YES];
}
- (void)removeRowAtIndex:(NSInteger)row {
    [self mineRowAtIndex:row];[self removeRowsAtIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)row] includeSubrows:YES];
}
- (void)removeRowsAtIndexes:(NSIndexSet *)indexes includeSubrows:(BOOL)include {
    if (!indexes.count) return;
    if (indexes.lastIndex>=_rows.count) mineRaise(NSRangeException,@"Invalid rule row removal");
    if (!_canRemoveAllRows) {
        BOOL hasRemaining=NO;
        for (NSUInteger i=0;i<_rows.count;++i) {
            if ([indexes containsIndex:i]) continue;
            MineRuleRow *parent=_rows[i]->parent;
            while (include && parent && ![indexes containsIndex:(NSUInteger)[self mineIndexOfRow:parent]]) parent=parent->parent;
            if (!include || !parent) { hasRemaining=YES;break; }
        }
        if (!hasRemaining) return;
    }
    [indexes enumerateIndexesWithOptions:NSEnumerationReverse usingBlock:^(NSUInteger i,BOOL *stop) {
        (void)stop;
        MineRuleRow *row=_rows[i],*parent=row->parent;
        NSMutableArray *siblings=parent ? parent->children : _roots;
        NSUInteger position=[siblings indexOfObjectIdenticalTo:row];
        if (position==NSNotFound) return;
        [siblings removeObjectAtIndex:position];
        if (!include) {
            for (MineRuleRow *child in row->children) {
                child->parent=parent;[siblings insertObject:child atIndex:position++];
            }
        }
    }];
    [self mineReindexRows];[self mineRowsDidChange];
}
- (NSPredicate *)minePredicateForRow:(MineRuleRow *)row atIndex:(NSInteger)index children:(NSArray *)children {
    id<NSRuleEditorDelegate> delegate=self.delegate;
    if (![delegate respondsToSelector:@selector(ruleEditor:predicatePartsForCriterion:withDisplayValue:inRow:)]) return nil;
    NSMutableDictionary *parts=[NSMutableDictionary dictionary];
    for (NSUInteger i=0;i<row->criteria.count;++i) {
        id value=row->values[i];
        NSDictionary *part=[delegate ruleEditor:self predicatePartsForCriterion:row->criteria[i]
                                 withDisplayValue:value==NSNull.null ? nil : value inRow:index];
        if (part) [parts addEntriesFromDictionary:part];
    }
    NSNumber *type=parts[NSRuleEditorPredicateCompoundType];
    if (row->type==NSRuleEditorRowTypeCompound) return type ? compoundPredicate(type.unsignedIntegerValue,children) : nil;
    NSExpression *left=parts[NSRuleEditorPredicateLeftExpression],*right=parts[NSRuleEditorPredicateRightExpression];
    NSString *selector=parts[NSRuleEditorPredicateCustomSelector];
    if (!left || !right) return nil;
    if ([selector isKindOfClass:NSString.class])
        return [NSComparisonPredicate predicateWithLeftExpression:left rightExpression:right customSelector:NSSelectorFromString(selector)];
    NSNumber *op=parts[NSRuleEditorPredicateOperatorType];
    if (!op) return nil;
    return [NSComparisonPredicate predicateWithLeftExpression:left rightExpression:right
        modifier:[parts[NSRuleEditorPredicateComparisonModifier] unsignedIntegerValue] type:op.unsignedIntegerValue
        options:[parts[NSRuleEditorPredicateOptions] unsignedIntegerValue]];
}
- (NSPredicate *)mineBuildPredicate:(MineRuleRow *)row {
    NSMutableArray *children=[NSMutableArray array];
    for (MineRuleRow *child in row->children) {
        NSPredicate *predicate=[self mineBuildPredicate:child];if (predicate) [children addObject:predicate];
    }
    return [self minePredicateForRow:row atIndex:[self mineIndexOfRow:row] children:children];
}
- (NSPredicate *)predicateForRow:(NSInteger)row { return [self mineBuildPredicate:[self mineRowAtIndex:row]]; }
- (NSPredicate *)predicate { return _predicate; }
- (id)objectValue { return self.predicate; }
- (void)reloadPredicate {
    NSMutableArray *predicates=[NSMutableArray array];
    for (MineRuleRow *row in _roots) {
        NSPredicate *predicate=[self mineBuildPredicate:row];if (predicate) [predicates addObject:predicate];
    }
    NSPredicate *value=predicates.count>1 ? [NSCompoundPredicate andPredicateWithSubpredicates:predicates] : predicates.firstObject;
    [value retain];[_predicate release];_predicate=value;
}
- (NSString *)mineTitleForValue:(id)value {
    if (!value || value==NSNull.null) return @"";
    NSString *title=[value isKindOfClass:NSString.class] ? value : [value description];
    return _formattingDictionary[title] ?: title;
}
- (NSPopUpButton *)minePopupForRow:(MineRuleRow *)row index:(NSInteger)index column:(NSUInteger)column {
    id previous=column ? row->criteria[column-1] : nil;
    NSArray *choices=[self mineCandidatesForCriterion:previous rowType:row->type];
    if (choices.count<2) return nil;
    NSPopUpButton *popup=[[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO] autorelease];
    popup.tag=(NSInteger)column;popup.autoenablesItems=NO;popup.target=self;popup.action=@selector(mineChooseCriterion:);
    for (id choice in choices) {
        NSString *title=[self mineTitleForValue:[self mineDisplayValueForCriterion:choice atIndex:index]];
        NSMenuItem *item=[[[NSMenuItem alloc] initWithTitle:title action:NULL keyEquivalent:@""] autorelease];
        item.representedObject=choice;[[(NSPopUpButtonCell *)popup.cell menu] addItem:item];
        if ([choice isEqual:row->criteria[column]]) [popup selectItem:item];
    }
    return popup;
}
- (NSArray<NSView *> *)mineViewsForRow:(MineRuleRow *)row index:(NSInteger)index {
    NSMutableArray *views=[NSMutableArray array];
    for (NSUInteger i=0;i<row->values.count;++i) {
        id value=row->values[i];
        NSView *view=[value isKindOfClass:NSView.class] ? value : [self minePopupForRow:row index:index column:i];
        if (!view) view=[NSTextField labelWithString:[self mineTitleForValue:value]];
        [views addObject:view];
    }
    return views;
}
- (NSButton *)mineButtonWithTitle:(NSString *)title action:(SEL)action {
    NSButton *button=[[[NSButton alloc] initWithFrame:NSZeroRect] autorelease];
    button.title=title;button.bezelStyle=NSSmallSquareBezelStyle;button.target=self;button.action=action;
    return button;
}
- (void)mineRebuildViews {
    if (!_rows) return;
    NSMutableArray *rows=[NSMutableArray array];
    BOOL editable=_editable && self.enabled;
    for (NSUInteger i=0;i<_rows.count;++i) {
        MineRuleRow *row=_rows[i];
        NSView *holder=[[[NSView alloc] initWithFrame:NSZeroRect] autorelease];
        for (NSView *view in [self mineViewsForRow:row index:(NSInteger)i]) {
            if ([view isKindOfClass:NSControl.class]) [(NSControl *)view setEnabled:editable];
            [holder addSubview:view];
        }
        if (editable && _nestingMode!=NSRuleEditorNestingModeSingle) {
            NSButton *remove=[self mineButtonWithTitle:@"−" action:@selector(mineRemoveRow:)];
            remove.enabled=_canRemoveAllRows || _rows.count>1;
            [holder addSubview:remove];
            [holder addSubview:[self mineButtonWithTitle:@"+" action:@selector(mineAddSibling:)]];
        }
        [rows addObject:holder];
    }
    if (!rows.count && editable) {
        NSView *holder=[[[NSView alloc] initWithFrame:NSZeroRect] autorelease];
        [holder addSubview:[self mineButtonWithTitle:@"+" action:@selector(addRow:)]];
        [rows addObject:holder];
    }
    self.subviews=rows;self.needsLayout=YES;self.needsDisplay=YES;
}
- (void)layout {
    [super layout];
    NSArray *holders=self.subviews;
    NSRect bounds=self.bounds;
    for (NSUInteger i=0;i<holders.count;++i) {
        MineRuleRow *row=i<_rows.count ? _rows[i] : nil;
        CGFloat indent=0;
        for (MineRuleRow *parent=row ? row->parent : nil;parent;parent=parent->parent) indent+=16;
        NSView *holder=holders[i];
        holder.frame=NSMakeRect(NSMinX(bounds)+indent,NSMinY(bounds)+i*_rowHeight,MAX(0,NSWidth(bounds)-indent),_rowHeight);
        NSArray *views=holder.subviews;
        NSUInteger buttons=0;
        for (NSView *view in views)
            if ([view isKindOfClass:NSButton.class] && [(NSButton *)view target]==self &&
                ([(NSButton *)view action]==@selector(mineRemoveRow:) || [(NSButton *)view action]==@selector(mineAddSibling:) ||
                 [(NSButton *)view action]==@selector(addRow:))) ++buttons;
        CGFloat width=NSWidth(holder.bounds),x=4,contentEnd=MAX(4,width-buttons*25-4);
        for (NSUInteger column=0;column<views.count;++column) {
            NSView *view=views[column];
            CGFloat preferred=column>=views.count-buttons ? 22 : view.intrinsicContentSize.width;
            CGFloat remaining=column>=views.count-buttons ? width-x : contentEnd-x;
            if (column==views.count-buttons) { x=contentEnd;remaining=width-x; }
            if (preferred<=0 || (column+buttons+1==views.count && [view isKindOfClass:NSTextField.class]))
                preferred=remaining/MAX(1,views.count-buttons-column);
            CGFloat w=MAX(0,MIN(remaining,preferred)),h=MIN(23,_rowHeight);
            view.frame=NSMakeRect(x,(_rowHeight-h)/2,w,h);x+=w+3;
        }
    }
}
- (void)drawRect:(NSRect)dirty {
    [NSColor.selectedControlColor setFill];
    [_selectedRows enumerateIndexesUsingBlock:^(NSUInteger index,BOOL *stop) {
        (void)stop;NSRect row=NSMakeRect(NSMinX(self.bounds),NSMinY(self.bounds)+index*_rowHeight,NSWidth(self.bounds),_rowHeight);
        if (NSIntersectsRect(dirty,row)) NSRectFill(row);
    }];
}
- (void)mouseDown:(NSEvent *)event {
    if([self mineHandleIgnoredMultiClick:event])return;
    NSPoint point=[self convertPoint:event.locationInWindow fromView:nil];
    NSInteger index=(NSInteger)floor((point.y-NSMinY(self.bounds))/_rowHeight);
    if (index>=0 && index<self.numberOfRows)
        [self selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)index]
         byExtendingSelection:(event.modifierFlags&NSEventModifierFlagCommand)!=0];
}
- (NSInteger)mineIndexForControl:(NSView *)control {
    NSUInteger index=[self.subviews indexOfObjectIdenticalTo:control.superview];
    return index<_rows.count ? (NSInteger)index : -1;
}
- (void)mineRemoveRow:(NSView *)control {
    NSInteger index=[self mineIndexForControl:control];if (index>=0) [self removeRowAtIndex:index];
}
- (void)mineAddSibling:(NSView *)control {
    NSInteger index=[self mineIndexForControl:control];
    if (index<0) return;
    MineRuleRow *row=_rows[(NSUInteger)index];
    if (row->type==NSRuleEditorRowTypeCompound) {
        [self insertRowAtIndex:index+1 withRowType:NSRuleEditorRowTypeSimple asSubrowOfRow:index animate:YES];
    } else {
        [self insertRowAtIndex:index+1 withRowType:NSRuleEditorRowTypeSimple
                  asSubrowOfRow:[self mineIndexOfRow:row->parent] animate:YES];
    }
}
- (void)mineChooseCriterion:(NSPopUpButton *)popup {
    NSInteger index=[self mineIndexForControl:popup];
    if (index<0) return;
    MineRuleRow *row=_rows[(NSUInteger)index];
    NSUInteger column=(NSUInteger)popup.tag;
    id choice=popup.selectedItem.representedObject;
    if (!choice || column>=row->criteria.count) return;
    NSRange prefix=NSMakeRange(0,column);
    NSMutableArray *criteria=[NSMutableArray arrayWithArray:[row->criteria subarrayWithRange:prefix]];
    NSMutableArray *values=[NSMutableArray arrayWithArray:[row->values subarrayWithRange:prefix]];
    [criteria addObject:choice];[values addObject:[self mineDisplayValueForCriterion:choice atIndex:index] ?: NSNull.null];
    [self mineCompleteCriteria:criteria values:values row:row index:index];
    [self mineRowsDidChange];[self sendAction:self.action to:self.target];
}
- (void)mineUserChangedValue:(NSControl *)sender {
    (void)sender;[self reloadPredicate];[self sendAction:self.action to:self.target];
}
- (void)controlTextDidEndEditing:(NSNotification *)notification { [self mineUserChangedValue:notification.object]; }
@end

static NSArray<NSNumber *> *equalityOperators(void) {
    return @[@(NSEqualToPredicateOperatorType),@(NSNotEqualToPredicateOperatorType)];
}
static NSArray<NSNumber *> *attributeOperators(NSAttributeType type) {
    if (type==NSStringAttributeType) return @[@(NSEqualToPredicateOperatorType),@(NSNotEqualToPredicateOperatorType),
        @(NSContainsPredicateOperatorType),@(NSBeginsWithPredicateOperatorType),@(NSEndsWithPredicateOperatorType)];
    if ((type>=NSInteger16AttributeType && type<=NSFloatAttributeType) || type==NSDateAttributeType)
        return @[@(NSEqualToPredicateOperatorType),@(NSNotEqualToPredicateOperatorType),@(NSLessThanPredicateOperatorType),
                 @(NSLessThanOrEqualToPredicateOperatorType),@(NSGreaterThanPredicateOperatorType),@(NSGreaterThanOrEqualToPredicateOperatorType)];
    return equalityOperators();
}
static NSString *operatorTitle(NSNumber *number) {
    static NSString *const titles[]={@"<",@"≤",@">",@"≥",@"is",@"is not",@"matches",@"like",
        @"begins with",@"ends with",@"is in",@"custom"};
    NSUInteger type=number.unsignedIntegerValue;
    if (type<sizeof(titles)/sizeof(*titles)) return titles[type];
    if (type==NSContainsPredicateOperatorType) return @"contains";
    if (type==NSBetweenPredicateOperatorType) return @"is between";
    return number.stringValue;
}
static NSString *compoundTitle(NSNumber *number) {
    switch (number.unsignedIntegerValue) {
    case NSNotPredicateType: return @"None";
    case NSAndPredicateType: return @"All";
    case NSOrPredicateType: return @"Any";
    default: return number.stringValue;
    }
}
static NSPopUpButton *popupForValues(NSArray *values,NSString *(^title)(id value)) {
    NSPopUpButton *popup=[[[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO] autorelease];
    popup.autoenablesItems=NO;
    NSMenu *menu=[(NSPopUpButtonCell *)popup.cell menu];
    for (id value in values) {
        NSMenuItem *item=[[[NSMenuItem alloc] initWithTitle:title(value) ?: @"" action:NULL keyEquivalent:@""] autorelease];
        item.representedObject=value;[menu addItem:item];
    }
    if (menu.numberOfItems) [popup selectItemAtIndex:0];
    return popup;
}
static BOOL sameExpression(NSExpression *left,NSExpression *right) {
    if (left==right) return YES;
    if (!left || !right || left.expressionType!=right.expressionType) return NO;
    if (left.expressionType==NSConstantValueExpressionType) {
        id a=left.constantValue,b=right.constantValue;
        return a==b || [a isEqual:b];
    }
    return [[left description] isEqual:[right description]];
}
static void selectPopupValue(NSPopUpButton *popup,id value) {
    for (NSMenuItem *item in popup.itemArray) {
        id represented=item.representedObject;
        if (represented==value || [represented isEqual:value] ||
            ([represented isKindOfClass:NSExpression.class] && [value isKindOfClass:NSExpression.class] &&
             sameExpression(represented,value))) { [popup selectItem:item];return; }
    }
}

@implementation NSPredicateEditorRowTemplate {
    NSArray *_templateViews;
    NSComparisonPredicate *_originalComparison;
}
- (instancetype)initWithLeftExpressions:(NSArray *)left rightExpressions:(NSArray *)right
                                  modifier:(NSComparisonPredicateModifier)modifier
                                 operators:(NSArray *)operators options:(NSUInteger)options {
    if ((self=[super init])) {
        _leftExpressions=[left copy];_rightExpressions=[right copy];_operators=[operators copy];
        _modifier=modifier;_options=options;
    }
    return self;
}
- (instancetype)initWithLeftExpressions:(NSArray *)left rightExpressionAttributeType:(NSAttributeType)type
                                  modifier:(NSComparisonPredicateModifier)modifier
                                 operators:(NSArray *)operators options:(NSUInteger)options {
    if ((self=[self initWithLeftExpressions:left rightExpressions:nil modifier:modifier operators:operators options:options]))
        _rightExpressionAttributeType=type;
    return self;
}
- (instancetype)initWithCompoundTypes:(NSArray *)types {
    if ((self=[super init])) _compoundTypes=[types copy];
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    NSArray *types=[coder decodeObjectForKey:@"NSCompoundTypes"];
    if (types) return [self initWithCompoundTypes:types];
    NSArray *left=[coder decodeObjectForKey:@"NSLeftExpressions"],*right=[coder decodeObjectForKey:@"NSRightExpressions"];
    NSArray *operators=[coder decodeObjectForKey:@"NSOperators"];
    NSUInteger modifier=[coder decodeIntegerForKey:@"NSModifier"],options=[coder decodeIntegerForKey:@"NSOptions"];
    return right ? [self initWithLeftExpressions:left rightExpressions:right modifier:modifier operators:operators options:options] :
        [self initWithLeftExpressions:left rightExpressionAttributeType:[coder decodeIntegerForKey:@"NSRightExpressionAttributeType"]
             modifier:modifier operators:operators options:options];
}
- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:_compoundTypes forKey:@"NSCompoundTypes"];
    [coder encodeObject:_leftExpressions forKey:@"NSLeftExpressions"];[coder encodeObject:_rightExpressions forKey:@"NSRightExpressions"];
    [coder encodeObject:_operators forKey:@"NSOperators"];[coder encodeInteger:_modifier forKey:@"NSModifier"];
    [coder encodeInteger:_options forKey:@"NSOptions"];
    [coder encodeInteger:_rightExpressionAttributeType forKey:@"NSRightExpressionAttributeType"];
}
- (id)copyWithZone:(NSZone *)zone {
    Class cls=self.class;
    if (_compoundTypes) return [[cls allocWithZone:zone] initWithCompoundTypes:_compoundTypes];
    if (_rightExpressions) return [[cls allocWithZone:zone] initWithLeftExpressions:_leftExpressions
        rightExpressions:_rightExpressions modifier:_modifier operators:_operators options:_options];
    return [[cls allocWithZone:zone] initWithLeftExpressions:_leftExpressions
        rightExpressionAttributeType:_rightExpressionAttributeType modifier:_modifier operators:_operators options:_options];
}
- (void)dealloc {
    [_compoundTypes release];[_leftExpressions release];[_rightExpressions release];[_operators release];
    [_templateViews release];[_originalComparison release];[super dealloc];
}
+ (NSArray *)templatesWithAttributeKeyPaths:(NSArray<NSString *> *)paths inEntityDescription:(NSEntityDescription *)entity {
    NSMutableArray *templates=[NSMutableArray array];
    for (NSString *path in paths) {
        NSArray *keys=[path componentsSeparatedByString:@"."];
        NSEntityDescription *owner=entity;
        NSComparisonPredicateModifier modifier=NSDirectPredicateModifier;
        for (NSUInteger i=0;i+1<keys.count && owner;++i) {
            NSRelationshipDescription *relation=owner.relationshipsByName[keys[i]];
            if (relation.isToMany) modifier=NSAnyPredicateModifier;
            owner=relation.destinationEntity;
        }
        NSAttributeDescription *attribute=owner.attributesByName[keys.lastObject];
        if (!attribute) continue;
        [templates addObject:[[[self alloc] initWithLeftExpressions:@[[NSExpression expressionForKeyPath:path]]
            rightExpressionAttributeType:attribute.attributeType modifier:modifier
            operators:attributeOperators(attribute.attributeType) options:0] autorelease]];
    }
    return [[templates copy] autorelease];
}
- (NSArray *)templateViews {
    if (_templateViews) return _templateViews;
    if (_compoundTypes) {
        _templateViews=[@[popupForValues(_compoundTypes,^(NSNumber *value) { return compoundTitle(value); }),
                          [NSTextField labelWithString:@"of the following"]] retain];
    } else if (_leftExpressions.count && _operators.count) {
        NSString *(^name)(id)=^NSString *(id value) {
            if ([value isKindOfClass:NSExpression.class]) {
                NSExpression *expression=value;
                if (expression.keyPath) return expression.keyPath;
                if ([expression.constantValue isKindOfClass:NSString.class]) return expression.constantValue;
            }
            return [value description];
        };
        NSView *right;
        if (_rightExpressions) right=popupForValues(_rightExpressions,name);
        else if (_rightExpressionAttributeType==NSBooleanAttributeType)
            right=popupForValues(@[@NO,@YES],^(NSNumber *value) { return value.boolValue ? @"true" : @"false"; });
        else if (_rightExpressionAttributeType==NSDateAttributeType) {
            NSDatePicker *picker=[[[NSDatePicker alloc] initWithFrame:NSZeroRect] autorelease];
            picker.dateValue=NSDate.date;right=picker;
        } else right=[NSTextField textFieldWithString:@""];
        _templateViews=[@[popupForValues(_leftExpressions,name),
            popupForValues(_operators,^(NSNumber *value) { return operatorTitle(value); }),right] retain];
    } else _templateViews=[@[] retain];
    return _templateViews;
}
- (double)matchForPredicate:(NSPredicate *)predicate {
    if (_compoundTypes && [predicate isKindOfClass:NSCompoundPredicate.class])
        return [_compoundTypes containsObject:@([(NSCompoundPredicate *)predicate compoundPredicateType])] ? 1 : 0;
    if (![predicate isKindOfClass:NSComparisonPredicate.class]) return 0;
    NSComparisonPredicate *comparison=(NSComparisonPredicate *)predicate;
    if (comparison.comparisonPredicateModifier!=_modifier || comparison.options!=_options ||
        ![_operators containsObject:@(comparison.predicateOperatorType)]) return 0;
    BOOL leftMatch=NO;
    for (NSExpression *left in _leftExpressions) if (sameExpression(left,comparison.leftExpression)) { leftMatch=YES;break; }
    if (!leftMatch) return 0;
    if (!_rightExpressions) return comparison.rightExpression.expressionType==NSConstantValueExpressionType ? .5 : 0;
    for (NSExpression *right in _rightExpressions) if (sameExpression(right,comparison.rightExpression)) return 1;
    return 0;
}
- (void)setPredicate:(NSPredicate *)predicate {
    NSArray *views=self.templateViews;
    if (_compoundTypes && views.count && [predicate isKindOfClass:NSCompoundPredicate.class]) {
        selectPopupValue(views[0],@([(NSCompoundPredicate *)predicate compoundPredicateType]));return;
    }
    if (views.count!=3 || ![predicate isKindOfClass:NSComparisonPredicate.class]) return;
    NSComparisonPredicate *comparison=(NSComparisonPredicate *)predicate;
    [comparison retain];[_originalComparison release];_originalComparison=comparison;
    selectPopupValue(views[0],comparison.leftExpression);selectPopupValue(views[1],@(comparison.predicateOperatorType));
    id right=views[2],constant=comparison.rightExpression.constantValue;
    if (_rightExpressions) selectPopupValue(right,comparison.rightExpression);
    else if (_rightExpressionAttributeType==NSBooleanAttributeType) selectPopupValue(right,@([constant boolValue]));
    else if ([right isKindOfClass:NSDatePicker.class] && [constant isKindOfClass:NSDate.class]) [right setDateValue:constant];
    else if ([right isKindOfClass:NSTextField.class]) [right setStringValue:constant ? [constant description] : @""];
}
- (NSArray *)displayableSubpredicatesOfPredicate:(NSPredicate *)predicate {
    return _compoundTypes && [predicate isKindOfClass:NSCompoundPredicate.class] ? [(NSCompoundPredicate *)predicate subpredicates] : nil;
}
- (NSPredicate *)predicateWithSubpredicates:(NSArray *)subpredicates {
    NSArray *views=self.templateViews;
    if (_compoundTypes && views.count) {
        NSNumber *type=[views[0] selectedItem].representedObject;
        return type ? compoundPredicate(type.unsignedIntegerValue,subpredicates ?: @[]) : nil;
    }
    if (views.count!=3) return nil;
    NSExpression *left=[views[0] selectedItem].representedObject;
    NSNumber *operation=[views[1] selectedItem].representedObject;
    NSExpression *right=nil;
    id control=views[2],constant=nil;
    if (_rightExpressions) right=[control selectedItem].representedObject;
    else {
        if (_rightExpressionAttributeType==NSBooleanAttributeType) constant=[control selectedItem].representedObject;
        else if ([control isKindOfClass:NSDatePicker.class]) constant=[control dateValue];
        else {
            NSString *text=[control stringValue];
            if (_rightExpressionAttributeType>=NSInteger16AttributeType && _rightExpressionAttributeType<=NSFloatAttributeType) {
                NSNumberFormatter *formatter=[[[NSNumberFormatter alloc] init] autorelease];
                formatter.numberStyle=NSNumberFormatterDecimalStyle;
                formatter.allowsFloats=_rightExpressionAttributeType>=NSDecimalAttributeType;
                formatter.generatesDecimalNumbers=_rightExpressionAttributeType==NSDecimalAttributeType;
                constant=[formatter numberFromString:text];
                if (!constant) return _originalComparison;
            } else constant=text;
        }
        right=[NSExpression expressionForConstantValue:constant];
    }
    if (!left || !right || !operation) return _originalComparison;
    if (operation.unsignedIntegerValue==NSCustomSelectorPredicateOperatorType) return _originalComparison;
    return [NSComparisonPredicate predicateWithLeftExpression:left rightExpression:right modifier:_modifier
                                             type:operation.unsignedIntegerValue options:_options];
}
@end

@implementation NSPredicateEditor {
    NSArray<NSPredicateEditorRowTemplate *> *_rowTemplates;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self=[super initWithCoder:coder])) {
        self.rowTemplates=[coder decodeObjectForKey:@"NSRowTemplates"];
        id value=[coder decodeObjectForKey:@"NSPredicate"];
        if ([value isKindOfClass:NSPredicate.class]) self.objectValue=value;
    }
    return self;
}
- (NSArray *)rowTemplates { return _rowTemplates ?: @[]; }
- (void)setRowTemplates:(NSArray *)templates {
    NSPredicate *current=[[self.predicate retain] autorelease];
    NSArray *copy=[templates copy];[_rowTemplates release];_rowTemplates=copy;
    if (current) self.objectValue=current;
    else [self mineRebuildViews];
}
- (NSPredicateEditorRowTemplate *)mineBestTemplateForPredicate:(NSPredicate *)predicate {
    NSPredicateEditorRowTemplate *best=nil;
    double score=0;
    for (NSPredicateEditorRowTemplate *candidate in _rowTemplates) {
        double match=[candidate matchForPredicate:predicate];
        if (match>score) { best=candidate;score=match; }
    }
    return best;
}
- (MineRuleRow *)mineRowForPredicate:(NSPredicate *)predicate parent:(MineRuleRow *)parent {
    MineRuleRow *row=[[[MineRuleRow alloc] init] autorelease];
    row->parent=parent;row->original=[predicate retain];
    row->rowTemplate=[[self mineBestTemplateForPredicate:predicate] copy];
    [row->rowTemplate setPredicate:predicate];
    NSArray *children=[row->rowTemplate displayableSubpredicatesOfPredicate:predicate];
    if (!row->rowTemplate && [predicate isKindOfClass:NSCompoundPredicate.class])
        children=[(NSCompoundPredicate *)predicate subpredicates];
    row->type=children || row->rowTemplate.compoundTypes.count ? NSRuleEditorRowTypeCompound : NSRuleEditorRowTypeSimple;
    for (NSPredicate *child in children) [row->children addObject:[self mineRowForPredicate:child parent:row]];
    return row;
}
- (void)setObjectValue:(id)value {
    if (value && ![value isKindOfClass:NSPredicate.class]) mineRaise(NSInvalidArgumentException,@"A predicate editor requires an NSPredicate");
    [self mineReplaceRows:value ? @[[self mineRowForPredicate:value parent:nil]] : @[]];
}
- (void)minePrepareRow:(MineRuleRow *)row atIndex:(NSInteger)index {
    (void)index;
    if (row->rowTemplate || row->original) return;
    for (NSPredicateEditorRowTemplate *candidate in _rowTemplates) {
        if ((candidate.compoundTypes.count!=0)!=(row->type==NSRuleEditorRowTypeCompound)) continue;
        row->rowTemplate=[candidate copy];break;
    }
    if (row->type==NSRuleEditorRowTypeCompound && !row->rowTemplate)
        row->rowTemplate=[[NSPredicateEditorRowTemplate alloc] initWithCompoundTypes:@[@(NSAndPredicateType),@(NSOrPredicateType),@(NSNotPredicateType)]];
}
- (NSArray<NSView *> *)mineViewsForRow:(MineRuleRow *)row index:(NSInteger)index {
    (void)index;
    NSArray *views=row->rowTemplate.templateViews;
    if (!views.count && row->type==NSRuleEditorRowTypeSimple) {
        NSTextField *field=(row->values.count && [row->values[0] isKindOfClass:NSTextField.class]) ? row->values[0] : nil;
        if (!field) {
            field=[NSTextField textFieldWithString:row->original.predicateFormat ?: @""];
            field.placeholderString=@"Predicate";
            [row->values release];row->values=[@[field] retain];
        }
        views=@[field];
    } else if (!views.count && [row->original isKindOfClass:NSCompoundPredicate.class]) {
        NSCompoundPredicate *predicate=(NSCompoundPredicate *)row->original;
        NSPredicateEditorRowTemplate *template=[[NSPredicateEditorRowTemplate alloc]
            initWithCompoundTypes:@[@(NSAndPredicateType),@(NSOrPredicateType),@(NSNotPredicateType)]];
        [template setPredicate:predicate];row->rowTemplate=template;views=template.templateViews;
    }
    for (NSView *view in views) {
        if ([view isKindOfClass:NSTextField.class] && [(NSTextField *)view isEditable]) {
            NSTextField *field=(NSTextField *)view;
            if (!field.delegate) field.delegate=self;
        } else if ([view isKindOfClass:NSControl.class]) {
            NSControl *control=(NSControl *)view;
            if (!control.action) { control.target=self;control.action=@selector(mineUserChangedValue:); }
        }
    }
    return views ?: @[];
}
- (NSPredicate *)minePredicateForRow:(MineRuleRow *)row atIndex:(NSInteger)index children:(NSArray *)children {
    (void)index;
    if (row->rowTemplate) return [row->rowTemplate predicateWithSubpredicates:row->type==NSRuleEditorRowTypeCompound ? children : nil];
    if (row->type==NSRuleEditorRowTypeCompound)
        return compoundPredicate([(NSCompoundPredicate *)row->original compoundPredicateType],children);
    NSTextField *field=(row->values.count && [row->values[0] isKindOfClass:NSTextField.class]) ? row->values[0] : nil;
    NSString *format=field.stringValue;
    if (!format.length || [format isEqual:row->original.predicateFormat]) return row->original;
    @try { return [NSPredicate predicateWithFormat:format argumentArray:@[]]; }
    @catch (NSException *exception) {
        if (![exception.name isEqual:NSInvalidArgumentException]) @throw;
        return row->original;
    }
}
- (void)dealloc { [_rowTemplates release];[super dealloc]; }
@end
