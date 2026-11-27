/* SPDX-License-Identifier: MIT
 * Independently authored for Mine. Uses the existing NSController editor registry
 * and Foundation KVC/KVO; no implementation copied from the Apple SDK or runtime.
 */
#import <AppKit/NSArrayController.h>
#import <AppKit/NSKeyValueBinding.h>
#import <Foundation/NSKeyValueCoding.h>

@interface MineControllerSelection : NSObject {
@public __weak NSObjectController *owner;
}
@end
@implementation MineControllerSelection
- (id)valueForKey:(NSString *)key {
    NSArray *selected=owner.selectedObjects;
    if (!selected.count) return NSNoSelectionMarker;
    id result=nil;
    BOOL first=YES;
    for (id object in selected) {
        id value;
        @try { value=[object valueForKey:key]; }
        @catch (NSException *error) {
            if ([error.name isEqual:NSUndefinedKeyException]) return NSNotApplicableMarker;
            @throw;
        }
        if (first) { result=value; first=NO; }
        else if (result!=value && ![result isEqual:value]) return NSMultipleValuesMarker;
    }
    return result;
}
- (void)setValue:(id)value forKey:(NSString *)key {
    if (!owner.isEditable || NSIsControllerMarker(value)) return;
    NSArray *selected=owner.selectedObjects;
    for (id object in selected) [object setValue:value forKey:key];
}
@end

@implementation NSObjectController
- (instancetype)init { return [self initWithContent:nil]; }
- (instancetype)initWithContent:(id)value {
    if((self=[super init])){_editable=YES;_objectClass=NSMutableDictionary.class;_content=[value retain];}
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    if((self=[self init])){
        _declaredKeys=[[coder decodeObjectForKey:@"NSDeclaredKeys"] copy];
        if([coder containsValueForKey:@"NSEditable"])_editable=[coder decodeBoolForKey:@"NSEditable"];
        NSString *name=[coder decodeObjectForKey:@"NSObjectClassName"];
        if(name.length && NSClassFromString(name))_objectClass=NSClassFromString(name);
        if([coder containsValueForKey:@"NSContent"])[self setContent:[coder decodeObjectForKey:@"NSContent"]];
    }
    return self;
}
- (id)content { return _content; }
- (void)setContent:(id)value {
    if(_content==value || ![self commitEditing])return;
    [self willChangeValueForKey:@"selection"];
    [self willChangeValueForKey:@"selectedObjects"];
    [value retain];[_content release];_content=value;
    [self didChangeValueForKey:@"selectedObjects"];
    [self didChangeValueForKey:@"selection"];
}
- (Class)objectClass { return _objectClass; }
- (void)setObjectClass:(Class)value { _objectClass=value ?: NSMutableDictionary.class; }
- (BOOL)isEditable { return _editable; }
- (void)setEditable:(BOOL)value { _editable=value; }
- (NSArray *)selectedObjects { return _content ? @[_content] : @[]; }
- (id)selection {
    MineControllerSelection *selection=[[[MineControllerSelection alloc] init] autorelease];
    selection->owner=self;
    return selection;
}
- (BOOL)canAdd { return _editable; }
- (BOOL)canRemove { return _editable && _content!=nil; }
- (id)newObject { return [[_objectClass alloc] init]; }
- (void)addObject:(id)object { if(_editable)[self setContent:object]; }
- (void)removeObject:(id)object { if(_editable && _content==object)[self setContent:nil]; }
- (void)add:(id)sender { if(self.canAdd){id object=[self newObject];[self addObject:object];[object release];} }
- (void)remove:(id)sender { if(self.canRemove)[self removeObject:_content]; }
- (void)dealloc { [_content release];[_declaredKeys release];[super dealloc]; }
@end

static char itemChangeContext;
@interface NSArrayController () {
    NSMutableArray *_items;
    NSIndexSet *_selection;
    BOOL _preservesSelection,_avoidsEmptySelection,_selectsInsertedObjects;
    NSMutableDictionary *_itemPaths;
    NSMutableArray *_itemWatches;
}
- (void)mineReplace:(NSArray *)items selection:(NSIndexSet *)selection;
- (void)mineRefreshItemWatches;
@end

@implementation NSArrayController
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    if([@[@"content",@"contentArray",@"arrangedObjects",@"selectionIndexes",@"selectionIndex",@"selectedObjects",@"selection"] containsObject:key])return NO;
    return [super automaticallyNotifiesObserversForKey:key];
}
- (instancetype)init { return [self initWithContent:nil]; }
- (instancetype)initWithContent:(id)value {
    if((self=[super initWithContent:nil])){
        _items=[value ? (NSArray *)value : @[] mutableCopy];
        _selection=[NSIndexSet new];_itemPaths=[NSMutableDictionary new];_itemWatches=[NSMutableArray new];
        _preservesSelection=YES;_selectsInsertedObjects=YES;
    }
    return self;
}
- (id)content { return self.contentArray; }
- (void)setContent:(id)value { [self setContentArray:value]; }
- (NSArray *)contentArray { return [[_items copy] autorelease]; }
- (NSArray *)arrangedObjects { return self.contentArray; }
- (NSIndexSet *)selectionIndexes { return [[_selection copy] autorelease]; }
- (NSUInteger)selectionIndex { return _selection.count ? _selection.firstIndex : NSNotFound; }
- (NSArray *)selectedObjects {
    NSMutableArray *result=[NSMutableArray array];
    for(NSUInteger i=_selection.firstIndex;i!=NSNotFound;i=[_selection indexGreaterThanIndex:i])
        if(i<_items.count)[result addObject:_items[i]];
    return result;
}
- (id)selectedObject { return self.selectedObjects.firstObject; }
- (void)setSelectedObject:(id)object { [self setSelectedObjects:object?@[object]:@[]]; }
- (NSArray *)contentObjects { return self.contentArray; }
- (void)setContentObjects:(NSArray *)objects { self.contentArray=objects; }
- (BOOL)canRemove { return _editable && _selection.count>0; }
- (BOOL)preservesSelection { return _preservesSelection; }
- (void)setPreservesSelection:(BOOL)value { _preservesSelection=value; }
- (BOOL)avoidsEmptySelection { return _avoidsEmptySelection; }
- (void)setAvoidsEmptySelection:(BOOL)value {
    _avoidsEmptySelection=value;
    if(value && !_selection.count && _items.count)[self setSelectionIndex:0];
}
- (BOOL)selectsInsertedObjects { return _selectsInsertedObjects; }
- (void)setSelectsInsertedObjects:(BOOL)value { _selectsInsertedObjects=value; }
- (NSIndexSet *)mineValidSelection:(NSIndexSet *)indexes count:(NSUInteger)count {
    NSMutableIndexSet *valid=[NSMutableIndexSet indexSet];
    for(NSUInteger i=indexes.firstIndex;indexes && i!=NSNotFound;i=[indexes indexGreaterThanIndex:i])
        if(i<count)[valid addIndex:i];
    if(_avoidsEmptySelection && !valid.count && count)[valid addIndex:0];
    return valid;
}
- (NSIndexSet *)mineSelectionForItems:(NSArray *)items {
    if(!_preservesSelection)return [self mineValidSelection:_selection count:items.count];
    NSMutableIndexSet *result=[NSMutableIndexSet indexSet];
    for(id selected in self.selectedObjects)
        for(NSUInteger i=0;i<items.count;++i)
            if(![result containsIndex:i] && items[i]==selected){[result addIndex:i];break;}
    return [self mineValidSelection:result count:items.count];
}
- (void)mineReplace:(NSArray *)items selection:(NSIndexSet *)indexes {
    NSArray *keys=@[@"content",@"contentArray",@"arrangedObjects",@"selectionIndexes",@"selectionIndex",@"selectedObjects",@"selection",@"selectedObject",@"contentObjects"];
    for(NSString *key in keys)[self willChangeValueForKey:key];
    NSMutableArray *next=[items mutableCopy];NSIndexSet *selection=[[self mineValidSelection:indexes count:items.count] copy];
    [_items release];_items=next;[_selection release];_selection=selection;
    [self mineRefreshItemWatches];
    for(NSString *key in [keys reverseObjectEnumerator])[self didChangeValueForKey:key];
}
- (void)setContentArray:(NSArray *)value {
    if(value && ![value isKindOfClass:NSArray.class])
        [[NSException exceptionWithName:NSInvalidArgumentException reason:@"NSArrayController content must be an array" userInfo:nil] raise];
    if(![self commitEditing])return;
    NSArray *items=value ?: @[];[self mineReplace:items selection:[self mineSelectionForItems:items]];
}
- (BOOL)setSelectionIndexes:(NSIndexSet *)indexes {
    if(![self commitEditing])return NO;
    NSIndexSet *next=[self mineValidSelection:indexes count:_items.count];
    if([next isEqualToIndexSet:_selection])return YES;
    for(NSString *key in @[@"selectionIndexes",@"selectionIndex",@"selectedObjects",@"selection",@"selectedObject"])[self willChangeValueForKey:key];
    [next retain];[_selection release];_selection=next;
    for(NSString *key in @[@"selectedObject",@"selection",@"selectedObjects",@"selectionIndex",@"selectionIndexes"])[self didChangeValueForKey:key];
    return YES;
}
- (BOOL)setSelectionIndex:(NSUInteger)index { return [self setSelectionIndexes:index==NSNotFound ? [NSIndexSet indexSet] : [NSIndexSet indexSetWithIndex:index]]; }
- (BOOL)addSelectionIndexes:(NSIndexSet *)indexes { NSMutableIndexSet *next=[[_selection mutableCopy] autorelease];[next addIndexes:indexes];return [self setSelectionIndexes:next]; }
- (BOOL)removeSelectionIndexes:(NSIndexSet *)indexes { NSMutableIndexSet *next=[[_selection mutableCopy] autorelease];[next removeIndexes:indexes];return [self setSelectionIndexes:next]; }
- (BOOL)setSelectedObjects:(NSArray *)objects {
    NSMutableIndexSet *next=[NSMutableIndexSet indexSet];
    for(id object in objects)for(NSUInteger i=0;i<_items.count;++i)
        if(_items[i]==object && ![next containsIndex:i]){[next addIndex:i];break;}
    return [self setSelectionIndexes:next];
}
- (void)insertObject:(id)object atArrangedObjectIndex:(NSUInteger)index {
    if(!_editable || ![self commitEditing])return;
    if(!object || index>_items.count)[[NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid array insertion" userInfo:nil] raise];
    NSMutableArray *next=[[_items mutableCopy] autorelease];[next insertObject:object atIndex:index];
    NSIndexSet *selection=_selectsInsertedObjects ? [NSIndexSet indexSetWithIndex:index] : [self mineSelectionForItems:next];
    [self mineReplace:next selection:selection];
}
- (void)addObject:(id)object { [self insertObject:object atArrangedObjectIndex:_items.count]; }
- (void)addObjects:(NSArray *)objects {
    if(!_editable || ![self commitEditing] || !objects.count)return;
    NSMutableArray *next=[[_items mutableCopy] autorelease];NSUInteger start=next.count;[next addObjectsFromArray:objects];
    NSIndexSet *selection=_selectsInsertedObjects ? [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(start,objects.count)] : [self mineSelectionForItems:next];
    [self mineReplace:next selection:selection];
}
- (void)removeObjectsAtArrangedObjectIndexes:(NSIndexSet *)indexes {
    if(!_editable || ![self commitEditing])return;
    NSMutableArray *next=[[_items mutableCopy] autorelease];
    for(NSUInteger i=indexes.lastIndex;i!=NSNotFound;i=[indexes indexLessThanIndex:i])if(i<next.count)[next removeObjectAtIndex:i];
    [self mineReplace:next selection:[self mineSelectionForItems:next]];
}
- (void)removeObjectAtArrangedObjectIndex:(NSUInteger)index { [self removeObjectsAtArrangedObjectIndexes:[NSIndexSet indexSetWithIndex:index]]; }
- (void)removeObjects:(NSArray *)objects {
    NSMutableIndexSet *indexes=[NSMutableIndexSet indexSet];
    for(NSUInteger i=0;i<_items.count;++i)for(id object in objects)if(_items[i]==object){[indexes addIndex:i];break;}
    [self removeObjectsAtArrangedObjectIndexes:indexes];
}
- (void)removeObject:(id)object { [self removeObjects:object ? @[object] : @[]]; }
- (void)remove:(id)sender { [self removeObjectsAtArrangedObjectIndexes:_selection]; }
- (void)rearrangeObjects { if([self commitEditing])[self mineReplace:_items selection:_selection]; }

/* The existing Foundation key-path observer does not fan out across NSArray.
 * Register the actual suffix on each unique row while a client observes a
 * collection key path. Dictionary mutations must still be KVO-compliant. */
- (NSString *)mineItemPath:(NSString *)path {
    for(NSString *prefix in @[@"arrangedObjects.",@"selectedObjects.",@"selection.",@"selectedObject."])
        if([path hasPrefix:prefix] && path.length>prefix.length)return [path substringFromIndex:prefix.length];
    return nil;
}
- (void)mineRefreshItemWatches {
    for(NSArray *watch in _itemWatches)[watch[0] removeObserver:self forKeyPath:watch[1] context:&itemChangeContext];
    [_itemWatches removeAllObjects];
    NSMutableArray *seen=[NSMutableArray array];
    for(id row in _items){
        BOOL found=NO;for(id old in seen)if(old==row){found=YES;break;}if(found)continue;
        [seen addObject:row];
        for(NSString *path in _itemPaths){
            [row addObserver:self forKeyPath:path options:NSKeyValueObservingOptionPrior context:&itemChangeContext];
            [_itemWatches addObject:@[row,path]];
        }
    }
}
- (void)mineChangeItemPath:(NSString *)path delta:(NSInteger)delta {
    NSString *itemPath=[self mineItemPath:path];if(!itemPath)return;
    NSInteger count=[_itemPaths[itemPath] integerValue]+delta;
    if(count>0)_itemPaths[itemPath]=@(count);else [_itemPaths removeObjectForKey:itemPath];
    [self mineRefreshItemWatches];
}
- (void)addObserver:(NSObject *)observer forKeyPath:(NSString *)path options:(NSKeyValueObservingOptions)options context:(void *)context {
    [self mineChangeItemPath:path delta:1];
    @try { [super addObserver:observer forKeyPath:path options:options context:context]; }
    @catch(id error){[self mineChangeItemPath:path delta:-1];@throw;}
}
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path {
    [super removeObserver:observer forKeyPath:path];[self mineChangeItemPath:path delta:-1];
}
- (void)removeObserver:(NSObject *)observer forKeyPath:(NSString *)path context:(void *)context {
    [super removeObserver:observer forKeyPath:path context:context];[self mineChangeItemPath:path delta:-1];
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if(context==&itemChangeContext){
        if([change[NSKeyValueChangeNotificationIsPriorKey] boolValue]){
            [self willChangeValueForKey:@"arrangedObjects"];[self willChangeValueForKey:@"selectedObjects"];
            [self willChangeValueForKey:@"selection"];[self willChangeValueForKey:@"selectedObject"];
        }else{
            [self didChangeValueForKey:@"selectedObject"];[self didChangeValueForKey:@"selection"];
            [self didChangeValueForKey:@"selectedObjects"];[self didChangeValueForKey:@"arrangedObjects"];
        }
    }else [super observeValueForKeyPath:path ofObject:object change:change context:context];
}
- (void)dealloc {
    for(NSArray *watch in _itemWatches)[watch[0] removeObserver:self forKeyPath:watch[1] context:&itemChangeContext];
    [_itemWatches release];[_itemPaths release];[_items release];[_selection release];[super dealloc];
}
@end
