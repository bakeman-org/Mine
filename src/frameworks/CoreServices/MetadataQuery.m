/* SPDX-License-Identifier: MIT */
#import <Foundation/Foundation.h>
#include <CoreServices/Metadata.h>
#include <CoreServices/FSEvents.h>
#import "MetadataCatalog.h"
#import "MetadataContent.h"
#import <Foundation/NSComparisonPredicate.h>
#include <dirent.h>
#include <dispatch/dispatch.h>
#include <limits.h>
#include <pthread.h>
#include <sys/stat.h>
#include <unistd.h>

#define MD_KEY(name) CFStringRef const name = CFSTR(#name)
MD_KEY(kMDQueryScopeComputer);
MD_KEY(kMDQueryScopeHome);
MD_KEY(kMDQueryScopeNetwork);
MD_KEY(kMDQueryScopeAllIndexed);
MD_KEY(kMDQueryScopeComputerIndexed);
MD_KEY(kMDQueryScopeNetworkIndexed);
MD_KEY(kMDQueryDidFinishNotification);
MD_KEY(kMDQueryDidUpdateNotification);
MD_KEY(kMDQueryUpdateAddedItems);
MD_KEY(kMDQueryUpdateChangedItems);
MD_KEY(kMDQueryUpdateRemovedItems);
#undef MD_KEY

// Spotlight's suffix modifiers and implicit comparisons to multi-valued
// attributes are expressed explicitly before invoking Foundation's parser.
static BOOL isWordCharacter(unichar value) {
    return (value >= 'a' && value <= 'z') || (value >= 'A' && value <= 'Z') ||
           (value >= '0' && value <= '9') || value == '_';
}

static NSRange previousComparator(NSString *text) {
    NSUInteger end = text.length;
    while (end && [text characterAtIndex:end - 1] <= ' ') --end;
    if (end && [text characterAtIndex:end - 1] == ']') {
        while (end && [text characterAtIndex:end - 1] != '[') --end;
        if (!end) return NSMakeRange(NSNotFound, 0);
        --end;
        while (end && [text characterAtIndex:end - 1] <= ' ') --end;
    }
    if (end < 2) return NSMakeRange(NSNotFound, 0);
    unichar first = [text characterAtIndex:end - 2], second = [text characterAtIndex:end - 1];
    if ((first == '=' || first == '!') && second == '=') return NSMakeRange(end - 2, 2);
    return NSMakeRange(NSNotFound, 0);
}

static NSString *predicateFormat(NSString *format) {
    NSMutableString *result = [NSMutableString stringWithString:@""];
    for (NSUInteger i = 0; i < format.length;) {
        unichar character = [format characterAtIndex:i];
        NSUInteger start = i++;
        if (character == '\'' || character == '"') {
            BOOL wildcard = NO, closed = NO;
            for (; i < format.length;) {
                unichar current = [format characterAtIndex:i++];
                if (current == '\\') {
                    if (i < format.length) ++i;
                } else if (current == character) {
                    if (i < format.length && [format characterAtIndex:i] == character) ++i;
                    else { closed = YES; break; }
                } else if (current == '*' || current == '?') wildcard = YES;
            }
            if (!closed) return nil;
            NSString *literal = [format substringWithRange:NSMakeRange(start, i - start)];
            NSRange comparator = previousComparator(result);
            NSMutableString *flags = [NSMutableString stringWithString:@""];
            if (comparator.location != NSNotFound) {
                for (; i < format.length; ++i) {
                    unichar flag = [format characterAtIndex:i];
                    if (flag != 'c' && flag != 'd' && flag != 'n') break;
                    [flags appendString:[format substringWithRange:NSMakeRange(i, 1)]];
                }
                if (i < format.length && isWordCharacter([format characterAtIndex:i])) return nil;
                if (wildcard) {
                    if ([result characterAtIndex:comparator.location] == '!') return nil;
                    [result replaceCharactersInRange:comparator withString:@" LIKE "];
                    comparator.length = 6;
                }
                if (flags.length) {
                    NSUInteger at = NSMaxRange(comparator);
                    [result insertString:[NSString stringWithFormat:@"[%@]", flags] atIndex:at];
                }
            }
            [result appendString:literal];
        } else if (isWordCharacter(character) && !(character >= '0' && character <= '9')) {
            while (i < format.length && isWordCharacter([format characterAtIndex:i])) ++i;
            NSString *word = [format substringWithRange:NSMakeRange(start, i - start)];
            if ([word hasPrefix:@"kMDItem"]) {
                CFDictionaryRef schema = MDSchemaCopyMetaAttributesForAttribute((CFStringRef)word);
                if (schema) {
                    NSNumber *multi = [(NSDictionary *)schema objectForKey:(NSString *)kMDAttributeMultiValued];
                    if (multi.boolValue) {
                        NSUInteger next = i;
                        while (next < format.length && [format characterAtIndex:next] <= ' ') ++next;
                        BOOL negated = next + 1 < format.length && [format characterAtIndex:next] == '!' &&
                                       [format characterAtIndex:next + 1] == '=';
                        [result appendString:negated ? @"ALL " : @"ANY "];
                    }
                    CFRelease(schema);
                }
            }
            [result appendString:word];
        } else [result appendString:[format substringWithRange:NSMakeRange(start, 1)]];
    }
    return result;
}

static BOOL stringArray(NSArray *values) {
    if (values && ![values isKindOfClass:NSArray.class]) return NO;
    for (id value in values) if (![value isKindOfClass:NSString.class]) return NO;
    return YES;
}

static void addRoot(NSMutableDictionary *roots, NSURL *url) {
    if (!url.isFileURL) return;
    url = url.URLByStandardizingPath;
    if (url.path) roots[url.path] = url;
}

static BOOL pathInside(NSString *path, NSString *directory) {
    return directory.length && ([path isEqual:directory] ||
        [path hasPrefix:[directory isEqual:@"/"] ? @"/" : [directory stringByAppendingString:@"/"]]);
}

static NSArray *searchRoots(NSArray *scope) {
    NSMutableDictionary *roots = [NSMutableDictionary dictionary];
    NSString *home = NSHomeDirectory();
    BOOL localIndex = NO, remoteIndex = NO;
    for (id location in scope ?: @[(NSString *)kMDQueryScopeHome]) {
        if ([location isKindOfClass:NSURL.class]) {
            addRoot(roots, location);
            continue;
        }
        NSString *value = location;
        if ([value isEqual:(NSString *)kMDQueryScopeHome]) {
            if (home.length) addRoot(roots, [NSURL fileURLWithPath:home isDirectory:YES]);
            continue;
        }
        BOOL local = [value isEqual:(NSString *)kMDQueryScopeComputer];
        BOOL network = [value isEqual:(NSString *)kMDQueryScopeNetwork];
        if (local || network) {
            if (local && home.length) addRoot(roots, [NSURL fileURLWithPath:home isDirectory:YES]);
            for (NSURL *url in [NSFileManager.defaultManager mountedVolumeURLsIncludingResourceValuesForKeys:
                               @[NSURLVolumeIsLocalKey] options:NSVolumeEnumerationSkipHiddenVolumes]) {
                NSNumber *isLocal = nil;
                if ([url getResourceValue:&isLocal forKey:NSURLVolumeIsLocalKey error:NULL] &&
                    isLocal && isLocal.boolValue == local) addRoot(roots, url);
            }
        } else if (value.isAbsolutePath) addRoot(roots, [NSURL fileURLWithPath:value]);
        else if ([value isEqual:(NSString *)kMDQueryScopeAllIndexed]) localIndex = remoteIndex = YES;
        else if ([value isEqual:(NSString *)kMDQueryScopeComputerIndexed]) localIndex = YES;
        else if ([value isEqual:(NSString *)kMDQueryScopeNetworkIndexed]) remoteIndex = YES;
        else return nil;
    }
    if (localIndex || remoteIndex) {
        MineMetadataCatalog *catalog = [[MineMetadataCatalog alloc] init];
        for (NSString *path in [catalog indexedRootsLocal:localIndex remote:remoteIndex])
            addRoot(roots,[NSURL fileURLWithPath:path isDirectory:YES]);
        [catalog release];
        if (localIndex && home.isAbsolutePath) addRoot(roots,[NSURL fileURLWithPath:home isDirectory:YES]);
    }
    return roots.allValues;
}

// Pause background gathering while a latency-sensitive guest operation is active.
static pthread_mutex_t pauseLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t pauseChanged = PTHREAD_COND_INITIALIZER;
static BOOL indexingPaused;

void _MDSuspendIndexing(void) {
    pthread_mutex_lock(&pauseLock);
    indexingPaused = YES;
    pthread_mutex_unlock(&pauseLock);
}

void _MDResumeIndexing(void) {
    pthread_mutex_lock(&pauseLock);
    indexingPaused = NO;
    pthread_cond_broadcast(&pauseChanged);
    pthread_mutex_unlock(&pauseLock);
}

@interface MineMetadataQuery : NSObject {
  @public
    NSPredicate *predicate;
    NSString *catalogDirectory, *trigramPhrase;
    NSArray *scope, *sorting, *valueLists, *results, *roots;
    NSDictionary *items;
    NSSet *directories;
    NSMutableSet *pendingPaths;
    NSRunLoop *ownerLoop;
    FSEventStreamRef watcher;
    NSUInteger updatesDisabled;
    BOOL started, complete, invalidScope, itemsOnly, working, rescan, watchRootChanged, pathsOnly, searchesText;
    _Atomic(BOOL) stopped;
}
- (void)gather:(NSArray *)locations background:(BOOL)background;
- (void)scheduleUpdates;
- (void)acceptPaths:(NSArray *)paths count:(size_t)count flags:(const FSEventStreamEventFlags *)flags;
- (void)finishInitial:(NSDictionary *)found directories:(NSSet *)visible ordered:(NSArray *)ordered;
- (BOOL)startWatching;
@end

static BOOL continueGathering(MineMetadataQuery *query, BOOL background) {
    if (background) {
        pthread_mutex_lock(&pauseLock);
        while (indexingPaused && !__c11_atomic_load(&query->stopped, __ATOMIC_RELAXED))
            pthread_cond_wait(&pauseChanged, &pauseLock);
        pthread_mutex_unlock(&pauseLock);
    }
    return !__c11_atomic_load(&query->stopped, __ATOMIC_RELAXED);
}

// MDItem captures a fresh stat after a path passes the inexpensive name filter.
BOOL mine_mditem_matches_device(MDItemRef item, dev_t device);

static BOOL usesPathExpression(NSExpression *expression) {
    if (!expression) return NO;
    if (expression.expressionType == NSConstantValueExpressionType) return YES;
    if (expression.expressionType != NSKeyPathExpressionType) return NO;
    NSString *key = expression.keyPath;
    return [key isEqual:(NSString *)kMDItemPath] || [key isEqual:(NSString *)kMDItemFSName];
}
static BOOL usesOnlyPathAttributes(NSPredicate *predicate) {
    if ([predicate isKindOfClass:NSCompoundPredicate.class]) {
        for (NSPredicate *part in ((NSCompoundPredicate *)predicate).subpredicates)
            if (!usesOnlyPathAttributes(part)) return NO;
        return YES;
    }
    if (![predicate isKindOfClass:NSComparisonPredicate.class]) return NO;
    NSComparisonPredicate *comparison = (NSComparisonPredicate *)predicate;
    return comparison.comparisonPredicateModifier == NSDirectPredicateModifier &&
           comparison.predicateOperatorType != NSCustomSelectorPredicateOperatorType &&
           usesPathExpression(comparison.leftExpression) && usesPathExpression(comparison.rightExpression);
}

static void collectPath(MineMetadataQuery *query, NSString *path, const dev_t *device,
                        MineMetadataContent *content, NSMutableDictionary *found) {
    if (!path.length || found[path] || pathInside(path,query->catalogDirectory)) return;
    MDItemRef item = NULL;
    @try {
        if (query->pathsOnly && ![query->predicate evaluateWithObject:
            @{(NSString *)kMDItemPath:path, (NSString *)kMDItemFSName:path.lastPathComponent}]) return;
        item = MDItemCreateWithURL(NULL,(CFURLRef)[NSURL fileURLWithPath:path]);
        if (!item || (device && !mine_mditem_matches_device(item,*device))) return;
        BOOL match = query->pathsOnly ||
            (content ? [content evaluate:query->predicate item:item path:path] :
                       [query->predicate evaluateWithObject:(id)item]);
        if (match) found[path] = (id)item;
    } @catch (NSException *exception) {
        if (![exception.name isEqual:NSInvalidArgumentException]) @throw;
    } @finally {
        if (item) CFRelease(item);
    }
}

static BOOL comparable(id left, id right) {
    return ([left isKindOfClass:NSString.class] && [right isKindOfClass:NSString.class]) ||
           ([left isKindOfClass:NSNumber.class] && [right isKindOfClass:NSNumber.class]) ||
           ([left isKindOfClass:NSDate.class] && [right isKindOfClass:NSDate.class]);
}

static BOOL isPackage(NSString *path) {
    NSString *ext = path.pathExtension.lowercaseString;
    return [@[@"app", @"framework", @"bundle", @"appex", @"plugin", @"kext"] containsObject:ext] ||
        !access([path stringByAppendingPathComponent:@"Contents/Info.plist"].fileSystemRepresentation,F_OK);
}

static BOOL walkCatalog(MineMetadataQuery *query, MineMetadataCatalog *catalog, MineMetadataContent *content, NSString *path,
                        const struct stat *status, BOOL background, NSMutableSet *visible, NSMutableDictionary *found) {
    NSArray *entries = [catalog entriesAtPath:path stamp:status];
    if (!entries) return NO;
    if (visible) [visible addObject:path];
    for (NSArray *entry in entries) @autoreleasepool {
        if (!continueGathering(query,background)) return NO;
        NSString *child = [path stringByAppendingPathComponent:entry[0]];
        if (pathInside(child,query->catalogDirectory)) continue;
        unsigned int type = [entry[1] unsignedIntValue];
        if (type == DT_DIR || type == DT_UNKNOWN) {
            struct stat info;
            if (lstat(child.fileSystemRepresentation,&info) || info.st_dev != status->st_dev) continue;
            if (S_ISDIR(info.st_mode) && !isPackage(child))
                walkCatalog(query,catalog,content,child,&info,background,visible,found);
        }
        collectPath(query,child,&status->st_dev,content,found);
    }
    return YES;
}

static NSMutableDictionary *scanRoots(MineMetadataQuery *query, NSArray *roots, BOOL background, NSMutableSet *visible) {
    NSMutableDictionary *found = [NSMutableDictionary dictionary];
    MineMetadataCatalog *catalog = nil;
    MineMetadataContent *content = query->searchesText
        ? [[MineMetadataContent alloc] initWithTrigramPhrase:query->trigramPhrase] : nil;
    @try {
        for (NSURL *root in roots) @autoreleasepool {
            struct stat status;
            NSString *path = root.path;
            if (!continueGathering(query,background) || pathInside(path,query->catalogDirectory) ||
                lstat(root.fileSystemRepresentation,&status)) continue;
            collectPath(query,path,&status.st_dev,content,found);
            if (query->itemsOnly || !S_ISDIR(status.st_mode)) continue;
            if (!catalog) catalog = [[MineMetadataCatalog alloc] init];
            if (walkCatalog(query,catalog,content,path,&status,background,visible,found))
                [catalog registerRoot:root];
        }
        [catalog flush];
        [content flush];
    } @finally { [content release]; [catalog release]; }
    return found;
}
static NSArray *orderedResults(MineMetadataQuery *query, NSDictionary *found) {
    NSMutableArray *ordered = [NSMutableArray arrayWithArray:found.allValues];
    [ordered sortUsingComparator:^NSComparisonResult(id left, id right) {
        for (NSString *key in query->sorting) {
            id a = [left valueForKey:key], b = [right valueForKey:key];
            if (!a != !b) return a ? NSOrderedDescending : NSOrderedAscending;
            if (comparable(a, b)) {
                NSComparisonResult comparison = [a compare:b];
                if (comparison != NSOrderedSame) return comparison;
            }
        }
        return [[left valueForKey:(NSString *)kMDItemPath] compare:[right valueForKey:(NSString *)kMDItemPath]];
    }];
    return ordered;
}

static BOOL queryStopped(MineMetadataQuery *query) {
    return __c11_atomic_load(&query->stopped, __ATOMIC_RELAXED);
}

static void postQuery(MineMetadataQuery *query, CFStringRef name, NSDictionary *details) {
    if (!queryStopped(query))
        CFNotificationCenterPostNotification(CFNotificationCenterGetLocalCenter(), name, query,
                                             (CFDictionaryRef)details, false);
}

@interface MineMDWatchContext : NSObject {
@public
    __weak MineMetadataQuery *query;
}
@end
@implementation MineMDWatchContext
@end

static const void *retainMDWatch(const void *value) { return [(id)value retain]; }
static void releaseMDWatch(const void *value) { [(id)value release]; }
static void noteFilesChanged(ConstFSEventStreamRef stream, void *info, size_t count, void *paths,
                             const FSEventStreamEventFlags *flags, const FSEventStreamEventId *ids) {
    MineMetadataQuery *query = [((MineMDWatchContext *)info)->query retain];
    [query acceptPaths:(NSArray *)paths count:count flags:flags];
    [query release];
}
static void closeQueryWatcher(FSEventStreamRef stream) {
    if (stream) {
        FSEventStreamInvalidate(stream);
        FSEventStreamRelease(stream);
    }
}
static NSString *watchDirectory(NSString *path, BOOL itemsOnly) {
    if (itemsOnly) path = path.stringByDeletingLastPathComponent;
    for (;;) {
        struct stat status;
        if (!lstat(path.fileSystemRepresentation,&status) && S_ISDIR(status.st_mode)) return path;
        if (!path.length || [path isEqual:@"/"]) return nil;
        path = path.stringByDeletingLastPathComponent;
    }
}
static BOOL hasChanged(id before, id after) {
    if (!before || !after) return before != after;
    for (NSString *key in @[(NSString *)kMDItemAttributeChangeDate, (NSString *)kMDItemFSContentChangeDate,
                             (NSString *)kMDItemFSSize, (NSString *)kMDItemContentType]) {
        id old = [before valueForKey:key], next = [after valueForKey:key];
        if (old != next && ![old isEqual:next]) return YES;
    }
    return NO;
}

@implementation MineMetadataQuery
- (void)dealloc {
    closeQueryWatcher(watcher);
    [predicate release]; [catalogDirectory release]; [trigramPhrase release];
    [scope release]; [sorting release]; [valueLists release]; [results release];
    [roots release]; [items release]; [directories release]; [pendingPaths release]; [ownerLoop release];
    [super dealloc];
}
- (void)gather:(NSArray *)locations background:(BOOL)background {
    NSDictionary *found = scanRoots(self,locations,background,nil);
    @synchronized(self) {
        results = [orderedResults(self,found) copy];
        complete = YES;
    }
}
- (BOOL)startWatching {
    if (!roots.count) return YES;
    NSMutableSet *paths = [NSMutableSet set];
    for (NSURL *url in roots) {
        NSString *path = watchDirectory(url.path,itemsOnly);
        if (path) [paths addObject:path];
    }
    if (!paths.count) return NO;
    MineMDWatchContext *box = [[[MineMDWatchContext alloc] init] autorelease];
    box->query = self;
    FSEventStreamContext context = {0, box, retainMDWatch, releaseMDWatch, NULL};
    FSEventStreamRef stream = FSEventStreamCreate(NULL,noteFilesChanged,&context,(CFArrayRef)paths.allObjects,
        kFSEventStreamEventIdSinceNow,0.05,kFSEventStreamCreateFlagUseCFTypes |
                                      kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot);
    if (!stream) return NO;
    FSEventStreamSetDispatchQueue(stream,dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0));
    FSEventStreamRef old = NULL;
    BOOL installed = NO;
    @synchronized(self) {
        if (!queryStopped(self) && FSEventStreamStart(stream)) {
            old = watcher;
            watcher = stream;
            installed = YES;
        }
    }
    closeQueryWatcher(installed ? old : stream);
    return installed;
}
- (void)finishInitial:(NSDictionary *)found directories:(NSSet *)visible ordered:(NSArray *)ordered {
    @synchronized(self) {
        if (queryStopped(self)) return;
        results = [ordered copy];
        items = [found copy];
        directories = [visible copy];
        complete = YES;
    }
    postQuery(self,kMDQueryDidFinishNotification,nil);
    @synchronized(self) {
        working = NO;
        [self scheduleUpdates];
    }
}
- (void)acceptPaths:(NSArray *)paths count:(size_t)count flags:(const FSEventStreamEventFlags *)flags {
    @synchronized(self) {
        if (queryStopped(self)) return;
        for (size_t i = 0; i < count; ++i) {
            if (pathInside(paths[i],catalogDirectory)) continue;
            if (flags[i] & (kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagUnmount))
                watchRootChanged = YES;
            if (flags[i] & (kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagItemIsDir | kFSEventStreamEventFlagRootChanged))
                rescan = YES;
            else if ([paths[i] length]) [pendingPaths addObject:paths[i]];
        }
        [self scheduleUpdates];
    }
}
- (void)deliverUpdate:(NSDictionary *)found directories:(NSSet *)visible ordered:(NSArray *)ordered
              details:(NSDictionary *)details {
    @synchronized(self) {
        if (queryStopped(self)) return;
        if (updatesDisabled) {
            // Catch up from the public snapshot when the last disable is lifted.
            rescan = YES;
            working = NO;
            return;
        }
        if (details) {
            [items release]; items = [found copy];
            [results release]; results = [ordered copy];
        }
        [directories release]; directories = [visible copy];
    }
    if (details) postQuery(self,kMDQueryDidUpdateNotification,details);
    @synchronized(self) {
        working = NO;
        [self scheduleUpdates];
    }
}
- (void)prepareUpdate:(NSMutableDictionary *)found directories:(NSSet *)visible old:(NSDictionary *)previous
              touched:(NSSet *)changedPaths loop:(NSRunLoop *)loop {
    NSMutableArray *added = [NSMutableArray array], *changed = [NSMutableArray array], *removed = [NSMutableArray array];
    for (NSString *path in changedPaths) {
        id before = previous[path], after = found[path];
        if (!hasChanged(before,after)) {
            if (before && before != after) found[path] = before;
            continue;
        }
        if (!before) [added addObject:after];
        else if (!after) [removed addObject:before];
        else [changed addObject:after];
    }
    NSDictionary *details = nil;
    NSArray *ordered = nil;
    if (added.count || changed.count || removed.count) {
        details = @{(NSString *)kMDQueryUpdateAddedItems:added, (NSString *)kMDQueryUpdateChangedItems:changed,
                    (NSString *)kMDQueryUpdateRemovedItems:removed};
        ordered = orderedResults(self,found);
    }
    if (queryStopped(self)) return;
    __weak MineMetadataQuery *weak = self;
    [loop performBlock:^{ [weak deliverUpdate:found directories:visible ordered:ordered details:details]; }];
}
- (void)scheduleUpdates {
    // Caller holds @synchronized(self).
    if (queryStopped(self) || !complete || working || updatesDisabled ||
        (!rescan && !pendingPaths.count)) return;
    working = YES;
    BOOL full = rescan, rearm = watchRootChanged;
    rescan = watchRootChanged = NO;
    NSSet *paths = [[pendingPaths copy] autorelease];
    [pendingPaths removeAllObjects];
    NSDictionary *previous = items;
    NSSet *visible = directories;
    NSArray *locations = roots;
    NSRunLoop *loop = ownerLoop;
    __weak MineMetadataQuery *weak = self;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0), ^{
        @autoreleasepool {
            MineMetadataQuery *query = [weak retain];
            if (!query) return;
            @try {
                if (rearm) [query startWatching];
                if (!continueGathering(query,YES)) return;
                NSMutableDictionary *found;
                NSSet *newVisible = visible;
                NSSet *touched = paths;
                if (full) {
                    NSMutableSet *scanned = [NSMutableSet set];
                    found = scanRoots(query,locations,YES,scanned);
                    newVisible = scanned;
                    NSMutableSet *all = [NSMutableSet setWithArray:previous.allKeys];
                    [all addObjectsFromArray:found.allKeys];
                    touched = all;
                } else {
                    NSMutableDictionary *pending = [[previous mutableCopy] autorelease];
                    MineMetadataContent *content = query->searchesText
                        ? [[[MineMetadataContent alloc] initWithTrigramPhrase:query->trigramPhrase] autorelease] : nil;
                    for (NSString *path in paths) @autoreleasepool {
                        if (!continueGathering(query,YES)) return;
                        if ([path.lastPathComponent hasPrefix:@"."] || ![visible containsObject:path.stringByDeletingLastPathComponent]) {
                            BOOL explicit = NO;
                            for (NSURL *root in locations) if ([root.path isEqual:path]) { explicit = YES; break; }
                            if (!explicit) continue;
                        }
                        [pending removeObjectForKey:path];
                        collectPath(query,path,NULL,content,pending);
                    }
                    [content flush];
                    found = pending;
                }
                if (!queryStopped(query))
                    [query prepareUpdate:found directories:newVisible old:previous touched:touched loop:loop];
            } @finally { [query release]; }
        }
    });
}
@end

CFTypeID MDQueryGetTypeID(void) { return (CFTypeID)MineMetadataQuery.class; }

MDQueryRef mine_mdquery_create_with_predicate(NSPredicate *predicate, BOOL itemsOnly) {
    if (![predicate isKindOfClass:NSPredicate.class]) return NULL;
    MineMetadataQuery *query = [MineMetadataQuery new];
    query->predicate = [predicate copy];
    query->itemsOnly = itemsOnly;
    query->pathsOnly = usesOnlyPathAttributes(query->predicate);
    query->searchesText = !query->pathsOnly && mine_metadata_predicate_uses_text(query->predicate);
    if (query->searchesText) query->trigramPhrase = [mine_metadata_trigram_phrase(query->predicate) copy];
    query->catalogDirectory = [mine_metadata_catalog_directory() copy];
    return (MDQueryRef)query;
}

MDQueryRef MDQueryCreate(CFAllocatorRef allocator, CFStringRef expression, CFArrayRef values, CFArrayRef order) {
    if (allocator && allocator != kCFAllocatorSystemDefault && allocator != kCFAllocatorMalloc &&
        allocator != kCFAllocatorMallocZone) return NULL;
    if (CFGetTypeID(expression) != CFStringGetTypeID() || ![(NSString *)expression length] ||
        !stringArray((NSArray *)values) || !stringArray((NSArray *)order)) return NULL;
    @autoreleasepool {
        NSString *format = predicateFormat((NSString *)expression);
        if (!format) return NULL;
        NSPredicate *predicate;
        @try { predicate = [NSPredicate predicateWithFormat:format argumentArray:@[]]; }
        @catch (NSException *exception) { return NULL; }
        MineMetadataQuery *query = (MineMetadataQuery *)mine_mdquery_create_with_predicate(predicate, NO);
        if (!query) return NULL;
        query->sorting = [(NSArray *)order copy];
        query->valueLists = [(NSArray *)values copy];
        return (MDQueryRef)query;
    }
}

void MDQuerySetSearchScope(MDQueryRef reference, CFArrayRef directories, uint32_t options) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID()) return;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @synchronized(query) {
        if (query->started) return;
        [query->scope release];
        query->scope = nil;
        query->invalidScope = options || (directories && CFGetTypeID(directories) != CFArrayGetTypeID());
        if (query->invalidScope) return;
        for (id value in (NSArray *)directories) {
            if (![value isKindOfClass:NSString.class] && ![value isKindOfClass:NSURL.class]) {
                query->invalidScope = YES;
                return;
            }
        }
        query->scope = [(NSArray *)directories copy];
    }
}

CFArrayRef mine_mdquery_copy_watch_paths(MDQueryRef reference) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID()) return NULL;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @synchronized(query) {
        if (query->invalidScope) return NULL;
        NSMutableSet *paths = [NSMutableSet set];
        for (NSURL *url in searchRoots(query->scope)) {
            NSString *path = url.path;
            BOOL directory = NO;
            if (query->itemsOnly || ![NSFileManager.defaultManager fileExistsAtPath:path isDirectory:&directory] || !directory)
                path = path.stringByDeletingLastPathComponent;
            if (path.length) [paths addObject:path];
        }
        return (CFArrayRef)[paths.allObjects copy];
    }
}

static Boolean executeQuery(MDQueryRef reference, CFOptionFlags options, BOOL frameworkClient) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID() || (options & ~(kMDQuerySynchronous | kMDQueryWantsUpdates)))
        return false;
    BOOL synchronous = !!(options & kMDQuerySynchronous);
    BOOL live = !!(options & kMDQueryWantsUpdates);
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @autoreleasepool {
        NSArray *locations;
        @synchronized(query) {
            if (query->started || query->invalidScope || queryStopped(query)) return false;
            locations = searchRoots(query->scope);
            if (!locations) return false;
            query->started = YES;
            if (live) {
                query->working = YES;
                query->roots = [locations copy];
                query->pendingPaths = [NSMutableSet new];
                query->ownerLoop = [NSRunLoop.currentRunLoop retain];
            }
        }
        if (live) {
            if (![query startWatching]) return false;
            if (synchronous) {
                NSMutableSet *visible = [NSMutableSet set];
                NSDictionary *found = scanRoots(query,locations,NO,visible);
                [query finishInitial:found directories:visible ordered:orderedResults(query,found)];
            } else {
                NSRunLoop *loop = query->ownerLoop;
                __weak MineMetadataQuery *weak = query;
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW,0), ^{
                    @autoreleasepool {
                        MineMetadataQuery *running = [weak retain];
                        if (!running) return;
                        @try {
                            NSMutableSet *visible = [NSMutableSet set];
                            NSDictionary *found = scanRoots(running,locations,YES,visible);
                            if (!queryStopped(running)) {
                                NSArray *ordered = orderedResults(running,found);
                                [loop performBlock:^{ [weak finishInitial:found directories:visible ordered:ordered]; }];
                            }
                        } @finally { [running release]; }
                    }
                });
            }
        } else if (synchronous) {
            [query gather:locations background:frameworkClient];
            if (!frameworkClient) postQuery(query,kMDQueryDidFinishNotification,nil);
        } else {
            NSRunLoop *owner = NSRunLoop.currentRunLoop;
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                @autoreleasepool {
                    [query gather:locations background:YES];
                    if (!queryStopped(query)) [owner performBlock:^{ postQuery(query,kMDQueryDidFinishNotification,nil); }];
                }
            });
        }
    }
    return true;
}

Boolean MDQueryExecute(MDQueryRef reference, CFOptionFlags options) {
    return executeQuery(reference, options, NO);
}

Boolean mine_mdquery_run(MDQueryRef reference) {
    return executeQuery(reference, kMDQuerySynchronous, YES);
}

void MDQueryStop(MDQueryRef reference) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID()) return;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    pthread_mutex_lock(&pauseLock);
    __c11_atomic_store(&query->stopped, YES, __ATOMIC_RELAXED);
    pthread_cond_broadcast(&pauseChanged);
    pthread_mutex_unlock(&pauseLock);
    FSEventStreamRef stream;
    @synchronized(query) {
        stream = query->watcher;
        query->watcher = NULL;
        [query->pendingPaths removeAllObjects];
    }
    closeQueryWatcher(stream);
}

void MDQueryDisableUpdates(MDQueryRef reference) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID()) return;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @synchronized(query) { ++query->updatesDisabled; }
}

void MDQueryEnableUpdates(MDQueryRef reference) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID()) return;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @synchronized(query) {
        if (query->updatesDisabled && !--query->updatesDisabled) [query scheduleUpdates];
    }
}

Boolean MDQueryIsGatheringComplete(MDQueryRef reference) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID()) return false;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @synchronized(query) { return query->complete; }
}

CFIndex MDQueryGetResultCount(MDQueryRef reference) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID()) return 0;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @synchronized(query) { return (CFIndex)query->results.count; }
}

const void *MDQueryGetResultAtIndex(MDQueryRef reference, CFIndex index) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID() || index < 0) return NULL;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @synchronized(query) { return (NSUInteger)index < query->results.count ? [[query->results[index] retain] autorelease] : NULL; }
}

CFArrayRef MDQueryCopyValuesOfAttribute(MDQueryRef reference, CFStringRef name) {
    if (CFGetTypeID(reference) != MDQueryGetTypeID() || CFGetTypeID(name) != CFStringGetTypeID()) return NULL;
    MineMetadataQuery *query = (MineMetadataQuery *)reference;
    @autoreleasepool {
        NSArray *results;
        @synchronized(query) {
            if (![query->valueLists containsObject:(NSString *)name]) return NULL;
            results = [[query->results retain] autorelease];
        }
        NSMutableSet *values = [NSMutableSet set];
        for (id item in results) {
            id value = [item valueForKey:(NSString *)name];
            if ([value isKindOfClass:NSArray.class]) [values addObjectsFromArray:value];
            else if (value) [values addObject:value];
        }
        return (CFArrayRef)[values.allObjects copy];
    }
}
