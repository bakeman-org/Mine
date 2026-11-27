/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSKeyValueObserving.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSMetadata.h>
#import <Foundation/NSOperation.h>
#import <Foundation/NSPredicate.h>
#import <Foundation/NSSet.h>
#import <Foundation/NSSortDescriptor.h>
#import <Foundation/NSURL.h>
#import <CoreServices/FSEvents.h>
#import <CoreServices/Metadata.h>
#include <dlfcn.h>
#include <math.h>

#define METADATA_ITEM(name) NSString *const NSMetadataItem##name##Key = @"kMDItem" #name
METADATA_ITEM(FSName); METADATA_ITEM(DisplayName); METADATA_ITEM(Path); METADATA_ITEM(FSSize);
METADATA_ITEM(FSCreationDate); METADATA_ITEM(FSContentChangeDate);
METADATA_ITEM(ContentType); METADATA_ITEM(ContentTypeTree);
#undef METADATA_ITEM
#define METADATA_STRING(name) NSString *const name = @#name
METADATA_STRING(NSMetadataItemURLKey);
METADATA_STRING(NSMetadataItemIsUbiquitousKey);
METADATA_STRING(NSMetadataUbiquitousItemIsExternalDocumentKey);
METADATA_STRING(NSMetadataUbiquitousItemURLInLocalContainerKey);
METADATA_STRING(NSMetadataUbiquitousItemHasUnresolvedConflictsKey);
METADATA_STRING(NSMetadataUbiquitousItemDownloadingStatusKey);
METADATA_STRING(NSMetadataUbiquitousItemIsDownloadedKey);
METADATA_STRING(NSMetadataUbiquitousItemDownloadingStatusNotDownloaded);
METADATA_STRING(NSMetadataUbiquitousItemDownloadingStatusDownloaded);
METADATA_STRING(NSMetadataUbiquitousItemDownloadingStatusCurrent);
METADATA_STRING(NSMetadataUbiquitousItemIsDownloadingKey);
METADATA_STRING(NSMetadataUbiquitousItemIsUploadedKey);
METADATA_STRING(NSMetadataUbiquitousItemIsUploadingKey);
METADATA_STRING(NSMetadataUbiquitousItemPercentDownloadedKey);
METADATA_STRING(NSMetadataUbiquitousItemPercentUploadedKey);
METADATA_STRING(NSMetadataQueryDidStartGatheringNotification);
METADATA_STRING(NSMetadataQueryGatheringProgressNotification);
METADATA_STRING(NSMetadataQueryDidFinishGatheringNotification);
METADATA_STRING(NSMetadataQueryDidUpdateNotification);
METADATA_STRING(NSMetadataQueryUpdateAddedItemsKey);
METADATA_STRING(NSMetadataQueryUpdateChangedItemsKey);
METADATA_STRING(NSMetadataQueryUpdateRemovedItemsKey);
METADATA_STRING(NSMetadataQueryResultContentRelevanceAttribute);
METADATA_STRING(NSMetadataQueryUserHomeScope);
METADATA_STRING(NSMetadataQueryLocalComputerScope);
METADATA_STRING(NSMetadataQueryNetworkScope);
METADATA_STRING(NSMetadataQueryIndexedLocalComputerScope);
METADATA_STRING(NSMetadataQueryIndexedNetworkScope);
METADATA_STRING(NSMetadataQueryUbiquitousDataScope);
METADATA_STRING(NSMetadataQueryUbiquitousDocumentsScope);
METADATA_STRING(NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope);
#undef METADATA_STRING

// CoreServices also uses Foundation. Load its metadata and file event APIs when a query is created.
#define METADATA_BACKEND(X) \
    X(MDItemCreateWithURL) X(MDItemCopyAttribute) X(MDItemCopyAttributeNames) \
    X(MDQuerySetSearchScope) X(MDQueryStop) X(MDQueryGetResultCount) X(MDQueryGetResultAtIndex) \
    X(FSEventStreamCreate) X(FSEventStreamSetDispatchQueue) X(FSEventStreamStart) \
    X(FSEventStreamInvalidate) X(FSEventStreamRelease)
static struct {
#define BACKEND_FIELD(name) __typeof__(&name) name;
    METADATA_BACKEND(BACKEND_FIELD)
#undef BACKEND_FIELD
    MDQueryRef (*createQuery)(NSPredicate *, BOOL);
    Boolean (*runQuery)(MDQueryRef);
    CFArrayRef (*copyWatchPaths)(MDQueryRef);
    BOOL available;
} metadata;

static BOOL loadMetadata(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *image = dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW | RTLD_LOCAL);
        if (!image) return;
#define LOAD_BACKEND(name) metadata.name = (__typeof__(metadata.name))dlsym(image, #name);
        METADATA_BACKEND(LOAD_BACKEND)
#undef LOAD_BACKEND
        metadata.createQuery = (MDQueryRef (*)(NSPredicate *, BOOL))dlsym(image,"mine_mdquery_create_with_predicate");
        metadata.runQuery = (Boolean (*)(MDQueryRef))dlsym(image,"mine_mdquery_run");
        metadata.copyWatchPaths = (CFArrayRef (*)(MDQueryRef))dlsym(image,"mine_mdquery_copy_watch_paths");
        metadata.available = metadata.createQuery && metadata.runQuery && metadata.copyWatchPaths;
#define CHECK_BACKEND(name) metadata.available = metadata.available && metadata.name;
        METADATA_BACKEND(CHECK_BACKEND)
#undef CHECK_BACKEND
    });
    return metadata.available;
}
#undef METADATA_BACKEND

@interface NSMetadataItem ()
- (instancetype)mineInitWithItem:(id)item;
@end
@implementation NSMetadataItem { id _item; }
- (instancetype)mineInitWithItem:(id)item {
    if (!item) { [self release]; return nil; }
    if ((self = [super init])) _item = [item retain];
    return self;
}
- (instancetype)initWithURL:(NSURL *)url {
    if (!url.isFileURL || !loadMetadata()) { [self release]; return nil; }
    id item = [(id)metadata.MDItemCreateWithURL(NULL, (CFURLRef)url) autorelease];
    return [self mineInitWithItem:item];
}
- (id)valueForAttribute:(NSString *)attribute {
    return _item ? [(id)metadata.MDItemCopyAttribute((MDItemRef)_item, (CFStringRef)attribute) autorelease] : nil;
}
- (id)valueForUndefinedKey:(NSString *)key { return [self valueForAttribute:key]; }
- (NSArray *)attributes {
    if (!_item) return @[];
    NSArray *names = [(id)metadata.MDItemCopyAttributeNames((MDItemRef)_item) autorelease];
    return [names arrayByAddingObjectsFromArray:@[NSMetadataItemURLKey,NSMetadataItemIsUbiquitousKey]];
}
- (NSDictionary *)valuesForAttributes:(NSArray *)names {
    NSMutableDictionary *values = [NSMutableDictionary dictionaryWithCapacity:names.count];
    for (NSString *name in names) {
        id value = [self valueForAttribute:name];
        if (value) values[name] = value;
    }
    return [[values copy] autorelease];
}
- (void)dealloc { [_item release]; [super dealloc]; }
@end

@interface MineMetadataRow : NSObject {
  @public
    NSMetadataItem *item;
    id result;
}
@end
@implementation MineMetadataRow
- (void)dealloc { [item release]; [result release]; [super dealloc]; }
@end

@interface NSMetadataQueryAttributeValueTuple ()
- (instancetype)mineInitWithAttribute:(NSString *)attribute value:(id)value count:(NSUInteger)count;
@end
@implementation NSMetadataQueryAttributeValueTuple
- (instancetype)mineInitWithAttribute:(NSString *)attribute value:(id)value count:(NSUInteger)count {
    if ((self = [super init])) { _attribute = [attribute copy]; _value = [value retain]; _count = count; }
    return self;
}
- (void)dealloc { [_attribute release]; [_value release]; [super dealloc]; }
@end

@interface NSMetadataQueryResultGroup ()
- (instancetype)mineInitWithAttribute:(NSString *)attribute value:(id)value results:(NSArray *)results subgroups:(NSArray *)subgroups;
@end
@implementation NSMetadataQueryResultGroup
- (instancetype)mineInitWithAttribute:(NSString *)attribute value:(id)value results:(NSArray *)results subgroups:(NSArray *)subgroups {
    if ((self = [super init])) {
        _attribute = [attribute copy]; _value = [value retain]; _results = [results copy]; _subgroups = [subgroups copy];
    }
    return self;
}
- (NSUInteger)resultCount { return _results.count; }
- (id)resultAtIndex:(NSUInteger)index { return _results[index]; }
- (void)dealloc { [_attribute release]; [_value release]; [_results release]; [_subgroups release]; [super dealloc]; }
@end

@interface MineMetadataQueryState : NSObject {
  @public
    __weak NSMetadataQuery *owner;
    NSPredicate *predicate;
    NSArray *scopes, *sorting;
    NSDictionary *items;
    NSArray *rows;
    id activeQuery;
    NSOperationQueue *delivery;
    FSEventStreamRef watcher;
    NSTimeInterval interval;
    NSUInteger disabled;
    BOOL gathering, stopped, scanning, dirty, exactItems;
}
@end
@implementation MineMetadataQueryState
- (void)dealloc {
    [predicate release]; [scopes release]; [sorting release]; [items release]; [rows release];
    [activeQuery release]; [delivery release];
    [super dealloc];
}
@end

static BOOL cloudScope(id scope) {
    return [scope isEqual:NSMetadataQueryUbiquitousDataScope] || [scope isEqual:NSMetadataQueryUbiquitousDocumentsScope] ||
           [scope isEqual:NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope];
}

static NSArray *searchLocations(NSArray *locations, BOOL exact) {
    NSMutableArray *resolved = [NSMutableArray arrayWithCapacity:locations.count];
    for (id location in locations) {
        if (!exact && cloudScope(location)) continue;
        if (exact && [location isKindOfClass:NSMetadataItem.class]) location = [location valueForAttribute:NSMetadataItemURLKey];
        if ([location isKindOfClass:NSURL.class] && [location isFileURL]) {
            [resolved addObject:location];
            continue;
        }
        if ([location isKindOfClass:NSString.class] && [location length]) {
            if (!exact) {
                if ([location isEqual:NSMetadataQueryUserHomeScope]) location = @"kMDQueryScopeHome";
                else if ([location isEqual:NSMetadataQueryLocalComputerScope]) location = @"kMDQueryScopeComputer";
                else if ([location isEqual:NSMetadataQueryNetworkScope]) location = @"kMDQueryScopeNetwork";
                else if ([location isEqual:NSMetadataQueryIndexedLocalComputerScope]) location = @"kMDQueryScopeComputerIndexed";
                else if ([location isEqual:NSMetadataQueryIndexedNetworkScope]) location = @"kMDQueryScopeNetworkIndexed";
                else location = [NSURL fileURLWithPath:location];
            } else location = [NSURL fileURLWithPath:location];
            if (location) [resolved addObject:location];
            continue;
        }
        return nil;
    }
    return [[resolved copy] autorelease];
}

static const void *retainWatchState(const void *value) { return [(id)value retain]; }
static void releaseWatchState(const void *value) { [(id)value release]; }

@interface NSMetadataQuery ()
- (void)mineFilesChanged:(MineMetadataQueryState *)state;
- (void)mineScheduleGathering:(MineMetadataQueryState *)state;
- (void)minePublish:(NSDictionary *)items state:(MineMetadataQueryState *)state initial:(BOOL)initial;
@end
static void metadataFilesChanged(ConstFSEventStreamRef stream, void *context, size_t count, void *paths,
                                 const FSEventStreamEventFlags flags[], const FSEventStreamEventId ids[]) {
    MineMetadataQueryState *state = context;
    NSMetadataQuery *query = [state->owner retain];
    [query mineFilesChanged:state];
    [query release];
}

static NSArray *rowResults(NSArray *rows) {
    NSMutableArray *results = [NSMutableArray arrayWithCapacity:rows.count];
    for (MineMetadataRow *row in rows) [results addObject:row->result];
    return [[results copy] autorelease];
}

static BOOL metadataChanged(NSMetadataItem *previous, NSMetadataItem *next) {
    id before = [previous valueForAttribute:@"kMDItemAttributeChangeDate"];
    id after = [next valueForAttribute:@"kMDItemAttributeChangeDate"];
    return before != after && ![before isEqual:after];
}

@implementation NSMetadataQuery {
    NSPredicate *_predicate;
    NSArray *_searchScopes;
    MineMetadataQueryState *_state;
}
- (instancetype)init {
    if ((self = [super init])) {
        _searchScopes = [@[] retain]; _sortDescriptors = [@[] retain]; _valueListAttributes = [@[] retain];
        _notificationBatchingInterval = 1;
    }
    return self;
}
- (NSPredicate *)predicate { @synchronized(self) { return [[_predicate retain] autorelease]; } }
- (void)setPredicate:(NSPredicate *)predicate {
    BOOL restart;
    @synchronized(self) {
        if (_predicate == predicate) return;
        NSPredicate *prior = _predicate;
        _predicate = [predicate copy];
        [prior release];
        restart = _state && !_state->stopped;
    }
    if (restart) { [self stopQuery]; [self startQuery]; }
}
- (NSArray *)searchScopes { @synchronized(self) { return [[_searchScopes retain] autorelease]; } }
- (void)setSearchScopes:(NSArray *)scopes {
    BOOL cloud = NO, local = NO;
    for (id scope in scopes) {
        if (cloudScope(scope)) cloud = YES; else local = YES;
    }
    if ((cloud && local) || !searchLocations(scopes, NO))
        mineRaise(NSInvalidArgumentException, @"The metadata query search scopes are incompatible");
    @synchronized(self) {
        NSArray *old = _searchScopes;
        _searchScopes = [(scopes ?: @[]) copy];
        [old release];
    }
}
- (BOOL)isStarted { @synchronized(self) { return _state != nil; } }
- (BOOL)isStopped { @synchronized(self) { return _state && _state->stopped; } }
- (BOOL)isGathering { @synchronized(self) { return _state && _state->gathering && !_state->stopped; } }
- (BOOL)mineIsActive:(MineMetadataQueryState *)state {
    @synchronized(self) { return _state == state && !state->stopped; }
}
- (BOOL)startQuery {
    if (!loadMetadata()) return NO;
    MineMetadataQueryState *state;
    @synchronized(self) {
        if (!_predicate || (_state && !_state->stopped)) return NO;
        NSArray *specificItems = self.searchItems;
        NSArray *locations = specificItems ?: _searchScopes;
        NSArray *resolved = searchLocations(locations, specificItems != nil);
        if (!resolved) return NO;
        state = [[[MineMetadataQueryState alloc] init] autorelease];
        state->owner = self;
        state->predicate = [_predicate copy];
        state->scopes = (specificItems || locations.count) ? [resolved retain] : nil;
        state->exactItems = specificItems != nil;
        state->sorting = [self.sortDescriptors copy];
        state->delivery = [(self.operationQueue ?: NSOperationQueue.mainQueue) retain];
        state->interval = self.notificationBatchingInterval;
        state->gathering = YES;
        [_state release];
        _state = [state retain];
    }
    [state->delivery addOperationWithBlock:^{
        if (![self mineIsActive:state]) return;
        [NSNotificationCenter.defaultCenter postNotificationName:NSMetadataQueryDidStartGatheringNotification object:self];
        @synchronized(self) { [self mineScheduleGathering:state]; }
    }];
    return YES;
}
- (void)mineWatch:(MineMetadataQueryState *)state query:(MDQueryRef)query {
    NSArray *paths = [(id)metadata.copyWatchPaths(query) autorelease];
    if (!paths.count) return;
    NSTimeInterval interval = isfinite(state->interval) ? fmax(0, state->interval) : 1;
    FSEventStreamContext context = {0, state, retainWatchState, releaseWatchState, NULL};
    FSEventStreamRef stream = metadata.FSEventStreamCreate(NULL, metadataFilesChanged, &context, (CFArrayRef)paths,
        kFSEventStreamEventIdSinceNow, interval, kFSEventStreamCreateFlagFileEvents);
    if (!stream) return;
    metadata.FSEventStreamSetDispatchQueue(stream,dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0));
    @synchronized(self) {
        if (_state == state && !state->stopped && metadata.FSEventStreamStart(stream)) {
            state->watcher = stream;
            return;
        }
    }
    metadata.FSEventStreamInvalidate(stream);
    metadata.FSEventStreamRelease(stream);
}
- (void)mineScheduleGathering:(MineMetadataQueryState *)state {
    if (_state != state || state->stopped || state->scanning || (!state->gathering && (!state->dirty || state->disabled))) return;
    BOOL initial = state->gathering;
    state->dirty = NO;
    state->scanning = YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0), ^{
        @autoreleasepool {
            id query = [(id)metadata.createQuery(state->predicate,state->exactItems) autorelease];
            if (!query) {
                [state->delivery addOperationWithBlock:^{ [self minePublish:@{} state:state initial:initial]; }];
                return;
            }
            metadata.MDQuerySetSearchScope((MDQueryRef)query,(CFArrayRef)state->scopes,0);
            @synchronized(self) {
                if (_state != state || state->stopped) return;
                state->activeQuery = [query retain];
            }
            if (initial) [self mineWatch:state query:(MDQueryRef)query];
            NSMutableDictionary *found = [NSMutableDictionary dictionary];
            if (metadata.runQuery((MDQueryRef)query)) {
                CFIndex count = metadata.MDQueryGetResultCount((MDQueryRef)query);
                for (CFIndex index = 0; index < count; ++index) {
                    id raw = (id)metadata.MDQueryGetResultAtIndex((MDQueryRef)query,index);
                    NSMetadataItem *item = [[[NSMetadataItem alloc] mineInitWithItem:raw] autorelease];
                    NSString *path = [item valueForAttribute:NSMetadataItemPathKey];
                    if (path) found[path] = item;
                }
            }
            @synchronized(self) {
                [state->activeQuery release]; state->activeQuery = nil;
                if (_state != state || state->stopped) return;
            }
            [state->delivery addOperationWithBlock:^{ [self minePublish:found state:state initial:initial]; }];
        }
    });
}
- (void)mineFilesChanged:(MineMetadataQueryState *)state {
    @synchronized(self) {
        if (_state != state || state->stopped) return;
        state->dirty = YES;
        [self mineScheduleGathering:state];
    }
}
- (void)minePublish:(NSDictionary *)items state:(MineMetadataQueryState *)state initial:(BOOL)initial {
    NSDictionary *previous;
    @synchronized(self) {
        if (_state != state || state->stopped) return;
        if (!initial && state->disabled) { state->dirty = YES; state->scanning = NO; return; }
        previous = [[state->items retain] autorelease];
    }
    NSArray *ordered = [items.allKeys sortedArrayUsingComparator:^NSComparisonResult(NSString *a,NSString *b) {
        for (NSSortDescriptor *sort in state->sorting) {
            NSComparisonResult result = [sort compareObject:items[a] toObject:items[b]];
            if (result != NSOrderedSame) return result;
        }
        return [a compare:b];
    }];
    NSMutableArray *rows = [NSMutableArray arrayWithCapacity:items.count];
    NSMutableArray *added = [NSMutableArray array], *changed = [NSMutableArray array], *removed = [NSMutableArray array];
    id<NSMetadataQueryDelegate> delegate = self.delegate;
    BOOL replace = [delegate respondsToSelector:@selector(metadataQuery:replacementObjectForResultObject:)];
    for (NSString *path in ordered) {
        NSMetadataItem *item = items[path];
        MineMetadataRow *row = [[MineMetadataRow alloc] init];
        row->item = [item retain];
        row->result = [(replace ? [delegate metadataQuery:self replacementObjectForResultObject:item] ?: item : item) retain];
        [rows addObject:row];
        if (!initial) {
            if (!previous[path]) [added addObject:row->result];
            else if (metadataChanged(previous[path],item)) [changed addObject:row->result];
        }
        [row release];
    }
    if (!initial) for (NSString *path in previous) if (!items[path]) [removed addObject:previous[path]];
    @synchronized(self) {
        if (_state != state || state->stopped) return;
        if (!initial && state->disabled) { state->dirty = YES; state->scanning = NO; return; }
        [self willChangeValueForKey:@"results"];
        [self willChangeValueForKey:@"resultCount"];
        [state->items release]; state->items = [items copy];
        [state->rows release]; state->rows = [rows copy];
        state->gathering = NO;
        [self didChangeValueForKey:@"resultCount"];
        [self didChangeValueForKey:@"results"];
    }
    @try {
        if (initial) {
            [NSNotificationCenter.defaultCenter postNotificationName:NSMetadataQueryGatheringProgressNotification object:self];
            if ([self mineIsActive:state])
                [NSNotificationCenter.defaultCenter postNotificationName:NSMetadataQueryDidFinishGatheringNotification object:self];
        } else if (added.count || changed.count || removed.count) {
            NSDictionary *details = @{ NSMetadataQueryUpdateAddedItemsKey:added, NSMetadataQueryUpdateChangedItemsKey:changed,
                                       NSMetadataQueryUpdateRemovedItemsKey:removed };
            [NSNotificationCenter.defaultCenter postNotificationName:NSMetadataQueryDidUpdateNotification object:self userInfo:details];
        }
    } @finally {
        @synchronized(self) {
            state->scanning = NO;
            [self mineScheduleGathering:state];
        }
    }
}
- (void)stopQuery {
    FSEventStreamRef stream;
    @synchronized(self) {
        if (!_state || _state->stopped) return;
        _state->stopped = YES;
        _state->gathering = NO;
        if (_state->activeQuery) metadata.MDQueryStop((MDQueryRef)_state->activeQuery);
        stream = _state->watcher;
        _state->watcher = NULL;
    }
    if (stream) { metadata.FSEventStreamInvalidate(stream); metadata.FSEventStreamRelease(stream); }
}
- (void)disableUpdates { @synchronized(self) { if (_state) ++_state->disabled; } }
- (void)enableUpdates {
    @synchronized(self) {
        if (_state && _state->disabled && !--_state->disabled) [self mineScheduleGathering:_state];
    }
}
- (NSArray *)mineRows {
    @synchronized(self) { return _state && _state->rows ? [[_state->rows retain] autorelease] : @[]; }
}
- (NSArray *)results { return rowResults([self mineRows]); }
- (NSUInteger)resultCount { return [self mineRows].count; }
- (id)resultAtIndex:(NSUInteger)index { return ((MineMetadataRow *)[self mineRows][index])->result; }
- (NSUInteger)indexOfResult:(id)result { return [self.results indexOfObject:result]; }
- (id)mineValue:(NSString *)key row:(MineMetadataRow *)row {
    id value = [row->item valueForAttribute:key];
    id<NSMetadataQueryDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(metadataQuery:replacementValueForAttribute:value:)])
        return [delegate metadataQuery:self replacementValueForAttribute:key value:value];
    return value;
}
- (id)valueOfAttribute:(NSString *)key forResultAtIndex:(NSUInteger)index {
    return [self mineValue:key row:[self mineRows][index]];
}
- (void)enumerateResultsUsingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    [self enumerateResultsWithOptions:0 usingBlock:block];
}
- (void)enumerateResultsWithOptions:(NSEnumerationOptions)options usingBlock:(void (^)(id, NSUInteger, BOOL *))block {
    if (!block) return;
    [[self mineRows] enumerateObjectsWithOptions:options usingBlock:^(MineMetadataRow *row, NSUInteger index, BOOL *stop) {
        block(row->result,index,stop);
    }];
}
- (NSDictionary *)valueLists {
    NSArray *rows = [self mineRows];
    NSMutableDictionary *lists = [NSMutableDictionary dictionary];
    for (NSString *attribute in self.valueListAttributes) {
        NSCountedSet *counts = [NSCountedSet set];
        for (MineMetadataRow *row in rows) {
            id value = [self mineValue:attribute row:row];
            if (value) [counts addObject:value];
        }
        NSMutableArray *tuples = [NSMutableArray arrayWithCapacity:counts.count];
        for (id value in counts) {
            NSMetadataQueryAttributeValueTuple *tuple = [[NSMetadataQueryAttributeValueTuple alloc]
                mineInitWithAttribute:attribute value:value count:[counts countForObject:value]];
            [tuples addObject:tuple]; [tuple release];
        }
        lists[attribute] = [[tuples copy] autorelease];
    }
    return [[lists copy] autorelease];
}
- (NSArray *)mineGroups:(NSArray *)rows attributes:(NSArray *)attributes index:(NSUInteger)index {
    if (index >= attributes.count) return nil;
    NSString *key = attributes[index];
    NSMutableDictionary *groups = [NSMutableDictionary dictionary];
    NSMutableArray *values = [NSMutableArray array];
    for (MineMetadataRow *row in rows) {
        id value = [self mineValue:key row:row] ?: NSNull.null;
        NSMutableArray *members = groups[value];
        if (!members) { groups[value] = members = [NSMutableArray array]; [values addObject:value]; }
        [members addObject:row];
    }
    NSMutableArray *results = [NSMutableArray arrayWithCapacity:values.count];
    for (id value in values) {
        NSArray *members = groups[value];
        NSArray *children = [self mineGroups:members attributes:attributes index:index+1];
        NSMetadataQueryResultGroup *group = [[NSMetadataQueryResultGroup alloc] mineInitWithAttribute:key
            value:value == NSNull.null ? nil : value results:rowResults(members) subgroups:children];
        [results addObject:group]; [group release];
    }
    return [[results copy] autorelease];
}
- (NSArray *)groupedResults { return [self mineGroups:[self mineRows] attributes:self.groupingAttributes index:0] ?: @[]; }
- (void)dealloc {
    [self stopQuery]; [_state release]; [_predicate release]; [_searchScopes release]; [_searchItems release];
    [_sortDescriptors release]; [_valueListAttributes release]; [_groupingAttributes release]; [_operationQueue release];
    [super dealloc];
}
@end
