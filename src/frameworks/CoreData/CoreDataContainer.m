/* SPDX-License-Identifier: MIT -- NSPersistentContainer / FRC over the existing store and fetch APIs. */
#import <CoreData/CoreData.h>
#include <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>

static void fail(NSString *reason) {
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];
}
static BOOL errorResult(NSError **error, NSInteger code, NSString *message, NSDictionary *extra) {
    if (error) {
        NSMutableDictionary *info = [NSMutableDictionary dictionaryWithDictionary:extra ?: @{}];
        [info setObject:message forKey:NSLocalizedDescriptionKey];
        *error = [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
    }
    return NO;
}

@implementation NSPersistentStoreDescription {
    NSString *_type, *_configuration;
    NSURL *_url;
    NSMutableDictionary *_options, *_pragmas;
    NSTimeInterval _timeout;
    BOOL _async, _migrate, _infer;
}
+ (instancetype)persistentStoreDescriptionWithURL:(NSURL *)url {
    return [[[self alloc] initWithURL:url] autorelease];
}
- (instancetype)init {
    if ((self = [super init])) {
        _type = [NSSQLiteStoreType copy];
        _options = [NSMutableDictionary new];
        _pragmas = [NSMutableDictionary new];
        _migrate = YES;
        _infer = YES;
    }
    return self;
}
- (instancetype)initWithURL:(NSURL *)url {
    if ((self = [self init])) _url = [url copy];
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    NSPersistentStoreDescription *copy = [[NSPersistentStoreDescription alloc] init];
    copy.type = _type;
    copy.configuration = _configuration;
    copy.URL = _url;
    copy.timeout = _timeout;
    copy.shouldAddStoreAsynchronously = _async;
    copy.shouldMigrateStoreAutomatically = _migrate;
    copy.shouldInferMappingModelAutomatically = _infer;
    [copy->_options release];
    copy->_options = [_options mutableCopy];
    [copy->_pragmas release];
    copy->_pragmas = [_pragmas mutableCopy];
    return copy;
}
- (NSString *)type { return _type; }
- (void)setType:(NSString *)type {
    if (getenv("MINE_TRACE_COREDATA"))
        fprintf(stderr, "mine: setType ptr=%p class-hint=%p\n", type,
                type && ((uintptr_t)type >> 48) == 0 ? *(void **)type : NULL);
    if (![type isKindOfClass:NSString.class] || !type.length) fail(@"A store description requires a type");
    NSString *copy = [type copy];
    [_type release];
    _type = copy;
}
- (NSString *)configuration { return _configuration; }
- (void)setConfiguration:(NSString *)configuration {
    NSString *copy = [configuration copy];
    [_configuration release];
    _configuration = copy;
}
- (NSURL *)URL { return _url; }
- (void)setURL:(NSURL *)url {
    NSURL *copy = [url copy];
    [_url release];
    _url = copy;
}
- (NSTimeInterval)timeout { return _timeout; }
- (void)setTimeout:(NSTimeInterval)timeout { _timeout = timeout; }
- (NSDictionary *)options { return [[_options copy] autorelease]; }
- (void)setOptions:(NSDictionary *)options {
    if (options && ![options isKindOfClass:NSDictionary.class]) fail(@"Store description options must be a dictionary");
    NSMutableDictionary *next = [options mutableCopy] ?: [NSMutableDictionary new];
    [_options release];
    _options = next;
}
- (BOOL)isReadOnly { return [[_options objectForKey:NSReadOnlyPersistentStoreOption] boolValue]; }
- (void)setReadOnly:(BOOL)flag { [self setOption:flag ? @YES : nil forKey:NSReadOnlyPersistentStoreOption]; }
- (NSDictionary *)sqlitePragmas { return [[_pragmas copy] autorelease]; }
- (void)setSqlitePragmas:(NSDictionary *)pragmas {
    if (pragmas && ![pragmas isKindOfClass:NSDictionary.class]) fail(@"SQLite pragmas must be a dictionary");
    NSMutableDictionary *next = [pragmas mutableCopy] ?: [NSMutableDictionary new];
    [_pragmas release];
    _pragmas = next;
}
- (BOOL)shouldAddStoreAsynchronously { return _async; }
- (void)setShouldAddStoreAsynchronously:(BOOL)flag { _async = flag; }
- (BOOL)shouldMigrateStoreAutomatically { return _migrate; }
- (void)setShouldMigrateStoreAutomatically:(BOOL)flag { _migrate = flag; }
- (BOOL)shouldInferMappingModelAutomatically { return _infer; }
- (void)setShouldInferMappingModelAutomatically:(BOOL)flag { _infer = flag; }
- (void)setOption:(NSObject *)option forKey:(NSString *)key {
    if (![key isKindOfClass:NSString.class] || !key.length) fail(@"A store option requires a key");
    if (option) [_options setObject:option forKey:key];
    else [_options removeObjectForKey:key];
}
- (void)setValue:(NSObject *)value forPragmaNamed:(NSString *)name {
    if (![name isKindOfClass:NSString.class] || !name.length) fail(@"A SQLite pragma requires a name");
    if (value) [_pragmas setObject:value forKey:name];
    else [_pragmas removeObjectForKey:name];
}
- (void)dealloc {
    [_type release];
    [_configuration release];
    [_url release];
    [_options release];
    [_pragmas release];
    [super dealloc];
}
@end

static NSManagedObjectModel *modelNamed(NSString *name) {
    NSMutableArray *bundles = [NSMutableArray array];
    if ([NSBundle mainBundle]) [bundles addObject:[NSBundle mainBundle]];
    for (NSBundle *bundle in [NSBundle allBundles])
        if (![bundles containsObject:bundle]) [bundles addObject:bundle];
    for (NSBundle *bundle in [NSBundle allFrameworks])
        if (![bundles containsObject:bundle]) [bundles addObject:bundle];
    for (NSBundle *bundle in bundles) {
        NSURL *url = [bundle URLForResource:name withExtension:@"momd"];
        if (!url) url = [bundle URLForResource:name withExtension:@"mom"];
        if (!url) continue;
        NSManagedObjectModel *model = [[NSManagedObjectModel alloc] initWithContentsOfURL:url];
        if (model) return [model autorelease];
    }
    return nil;
}

static dispatch_queue_t storeQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("org.mine.CoreData.persistentContainer", DISPATCH_QUEUE_SERIAL); });
    return queue;
}

@interface NSPersistentContainer ()
- (BOOL)mineAddStore:(NSPersistentStoreDescription *)description error:(NSError **)error;
@end
@implementation NSPersistentContainer {
    NSString *_name;
    NSManagedObjectModel *_model;
    NSPersistentStoreCoordinator *_coordinator;
    NSManagedObjectContext *_viewContext;
    NSArray *_descriptions;
}
+ (instancetype)persistentContainerWithName:(NSString *)name {
    return [[[self alloc] initWithName:name] autorelease];
}
+ (instancetype)persistentContainerWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model {
    return [[[self alloc] initWithName:name managedObjectModel:model] autorelease];
}
+ (NSURL *)defaultDirectoryURL {
    NSFileManager *manager = [NSFileManager defaultManager];
    NSURL *base = [[manager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    if (!base) base = [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES];
    NSString *folder = [NSBundle mainBundle].bundleIdentifier ?: @"CoreData";
    NSURL *url = [base URLByAppendingPathComponent:folder isDirectory:YES];
    [manager createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:NULL];
    return url;
}
- (instancetype)init { fail(@"A persistent container requires initWithName:"); return nil; }
- (instancetype)initWithName:(NSString *)name {
    NSManagedObjectModel *model = modelNamed(name);
    if (!model) fail(@"A named managed object model could not be loaded");
    return [self initWithName:name managedObjectModel:model];
}
- (instancetype)initWithName:(NSString *)name managedObjectModel:(NSManagedObjectModel *)model {
    if (![name isKindOfClass:NSString.class] || !name.length) fail(@"A persistent container requires a nonempty name");
    if (![model isKindOfClass:NSManagedObjectModel.class]) fail(@"A persistent container requires a managed object model");
    if ((self = [super init])) {
        _name = [name copy];
        _model = [model retain];
        _coordinator = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
        _viewContext = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
        NSPersistentStoreCoordinator *coordinator = _coordinator;
        [_viewContext performBlockAndWait:^{
            self->_viewContext.persistentStoreCoordinator = coordinator;
            self->_viewContext.automaticallyMergesChangesFromParent = YES;
        }];
        NSURL *url = [[[self class] defaultDirectoryURL] URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"sqlite"]];
        _descriptions = [[NSArray alloc] initWithObjects:[NSPersistentStoreDescription persistentStoreDescriptionWithURL:url], nil];
    }
    return self;
}
- (NSString *)name { return _name; }
- (NSManagedObjectContext *)viewContext { return _viewContext; }
- (NSPersistentStoreCoordinator *)persistentStoreCoordinator { return _coordinator; }
- (NSManagedObjectModel *)managedObjectModel { return _model; }
- (NSArray *)persistentStoreDescriptions { return [[_descriptions copy] autorelease]; }
- (void)setPersistentStoreDescriptions:(NSArray *)descriptions {
    if (![descriptions isKindOfClass:NSArray.class]) fail(@"persistentStoreDescriptions requires an array");
    for (id description in descriptions)
        if (![description isKindOfClass:NSPersistentStoreDescription.class]) fail(@"Expected NSPersistentStoreDescription");
    NSArray *copy = [descriptions copy];
    [_descriptions release];
    _descriptions = copy;
}
- (BOOL)mineAddStore:(NSPersistentStoreDescription *)description error:(NSError **)error {
    BOOL sqlite = [description.type isEqualToString:NSSQLiteStoreType];
    if (sqlite && !description.URL)
        return errorResult(error, NSPersistentStoreInvalidTypeError, @"SQLite store requires a URL", nil);
    if (description.URL.isFileURL) {
        NSURL *directory = description.URL.URLByDeletingLastPathComponent;
        if (directory && ![[NSFileManager defaultManager] createDirectoryAtURL:directory
                                                   withIntermediateDirectories:YES
                                                                    attributes:nil
                                                                         error:error])
            return NO;
    }
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    if (sqlite) {
        if (description.shouldMigrateStoreAutomatically)
            [options setObject:@YES forKey:NSMigratePersistentStoresAutomaticallyOption];
        if (description.shouldInferMappingModelAutomatically)
            [options setObject:@YES forKey:NSInferMappingModelAutomaticallyOption];
        if (description.sqlitePragmas.count) [options setObject:description.sqlitePragmas forKey:NSSQLitePragmasOption];
    }
    if (description.options) [options addEntriesFromDictionary:description.options];
    NSPersistentStore *store = [_coordinator addPersistentStoreWithType:description.type
                                                          configuration:description.configuration
                                                                    URL:description.URL
                                                                options:options.count ? options : nil
                                                                  error:error];
    return store != nil;
}
- (void)loadPersistentStoresWithCompletionHandler:(void (^)(NSPersistentStoreDescription *, NSError *))block {
    if (!block) fail(@"loadPersistentStoresWithCompletionHandler requires a block");
    NSArray *descriptions = [[_descriptions copy] autorelease];
    for (NSPersistentStoreDescription *description in descriptions) {
        if (description.shouldAddStoreAsynchronously) {
            NSPersistentStoreDescription *item = [description copy];
            dispatch_async(storeQueue(), ^{
                NSError *error = nil;
                [self mineAddStore:item error:&error];
                block(item, error);
                [item release];
            });
        } else {
            NSError *error = nil;
            [self mineAddStore:description error:&error];
            block(description, error);
        }
    }
}
- (NSManagedObjectContext *)newBackgroundContext {
    NSManagedObjectContext *context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    NSPersistentStoreCoordinator *coordinator = _coordinator;
    [context performBlockAndWait:^{ context.persistentStoreCoordinator = coordinator; }];
    return [context autorelease];
}
- (void)performBackgroundTask:(void (^)(NSManagedObjectContext *))block {
    if (!block) fail(@"performBackgroundTask requires a block");
    NSManagedObjectContext *context = [self newBackgroundContext];
    [context performBlock:^{ block(context); }];
}
- (void)dealloc {
    [_name release];
    [_model release];
    [_coordinator release];
    [_viewContext release];
    [_descriptions release];
    [super dealloc];
}
@end

@interface MineCDSectionInfo : NSObject <NSFetchedResultsSectionInfo> {
    NSString *_name, *_indexTitle;
    NSArray *_objects;
}
+ (instancetype)infoWithName:(NSString *)name objects:(NSArray *)objects;
@end
@implementation MineCDSectionInfo
+ (instancetype)infoWithName:(NSString *)name objects:(NSArray *)objects {
    MineCDSectionInfo *info = [[self new] autorelease];
    info->_name = [name copy];
    info->_indexTitle = name.length ? [[[name substringToIndex:1] uppercaseString] copy] : [@"" copy];
    info->_objects = [objects copy];
    return info;
}
- (NSString *)name { return _name; }
- (NSString *)indexTitle { return _indexTitle; }
- (NSUInteger)numberOfObjects { return _objects.count; }
- (NSArray *)objects { return _objects; }
- (void)dealloc {
    [_name release];
    [_indexTitle release];
    [_objects release];
    [super dealloc];
}
@end

static NSString *objectIdentity(id object) {
    if ([object isKindOfClass:NSManagedObject.class]) {
        NSURL *uri = ((NSManagedObject *)object).objectID.URIRepresentation;
        if (uri.absoluteString.length) return uri.absoluteString;
    }
    return [NSString stringWithFormat:@"%p", object];
}
static NSDictionary *sectionIndexMap(NSArray *sections) {
    NSMutableDictionary *map = [NSMutableDictionary dictionary];
    NSUInteger section = 0;
    for (id<NSFetchedResultsSectionInfo> info in sections) {
        NSUInteger item = 0;
        for (id object in info.objects) {
            [map setObject:[NSIndexPath indexPathForItem:(NSInteger)item inSection:(NSInteger)section]
                    forKey:objectIdentity(object)];
            ++item;
        }
        ++section;
    }
    return map;
}

@interface NSFetchedResultsController ()
- (void)mineRebuild:(NSArray *)objects;
- (void)mineEmitFromSections:(NSArray *)oldSections objects:(NSArray *)oldObjects notification:(NSNotification *)note;
- (void)mineContextChanged:(NSNotification *)note;
@end
@implementation NSFetchedResultsController {
    NSFetchRequest *_request;
    NSManagedObjectContext *_context;
    NSString *_sectionNameKeyPath, *_cacheName;
    __weak id<NSFetchedResultsControllerDelegate> _delegate;
    NSArray *_fetchedObjects, *_sections;
    BOOL _fetched, _updating;
}
- (instancetype)init {
    fail(@"NSFetchedResultsController requires initWithFetchRequest:managedObjectContext:sectionNameKeyPath:cacheName:");
    return nil;
}
- (instancetype)initWithFetchRequest:(NSFetchRequest *)fetchRequest
                managedObjectContext:(NSManagedObjectContext *)context
                  sectionNameKeyPath:(NSString *)sectionNameKeyPath
                           cacheName:(NSString *)name {
    if (![fetchRequest isKindOfClass:NSFetchRequest.class]) fail(@"A fetched results controller requires a fetch request");
    if (![context isKindOfClass:NSManagedObjectContext.class]) fail(@"A fetched results controller requires a managed object context");
    if (sectionNameKeyPath.length && !fetchRequest.sortDescriptors.count)
        fail(@"sectionNameKeyPath requires sort descriptors");
    if ((self = [super init])) {
        _request = [fetchRequest copy];
        _context = [context retain];
        _sectionNameKeyPath = [sectionNameKeyPath copy];
        _cacheName = [name copy];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(mineContextChanged:)
                                                     name:NSManagedObjectContextObjectsDidChangeNotification
                                                   object:context];
    }
    return self;
}
- (void)mineRebuild:(NSArray *)objects {
    NSMutableArray *sections = [NSMutableArray array];
    if (objects.count && !_sectionNameKeyPath.length) {
        [sections addObject:[MineCDSectionInfo infoWithName:@"" objects:objects]];
    } else if (objects.count) {
        NSMutableArray *bucket = nil;
        NSString *current = nil;
        for (id object in objects) {
            id value = [object valueForKeyPath:_sectionNameKeyPath];
            NSString *name = value ? [value description] : @"";
            if (!bucket || ![name isEqualToString:current]) {
                if (bucket) [sections addObject:[MineCDSectionInfo infoWithName:current objects:bucket]];
                bucket = [NSMutableArray array];
                current = name;
            }
            [bucket addObject:object];
        }
        if (bucket) [sections addObject:[MineCDSectionInfo infoWithName:current objects:bucket]];
    }
    [_fetchedObjects release];
    _fetchedObjects = [objects copy];
    [_sections release];
    _sections = [sections copy];
}
- (BOOL)performFetch:(NSError **)error {
    _updating = YES;
    @try {
        [_context processPendingChanges];
        NSArray *rows = [_context executeFetchRequest:_request error:error];
        if (!rows) return NO;
        [self mineRebuild:rows];
        _fetched = YES;
        return YES;
    } @finally {
        _updating = NO;
    }
}
- (NSFetchRequest *)fetchRequest { return _request; }
- (NSManagedObjectContext *)managedObjectContext { return _context; }
- (NSString *)sectionNameKeyPath { return _sectionNameKeyPath; }
- (NSString *)cacheName { return _cacheName; }
- (id<NSFetchedResultsControllerDelegate>)delegate { return _delegate; }
- (void)setDelegate:(id<NSFetchedResultsControllerDelegate>)delegate { _delegate = delegate; }
- (NSArray *)fetchedObjects { return _fetchedObjects ?: @[]; }
- (NSArray *)sections { return _sections ?: @[]; }
- (NSString *)sectionIndexTitleForSectionName:(NSString *)sectionName {
    if (!sectionName.length) return nil;
    return [[sectionName substringToIndex:1] uppercaseString];
}
- (NSArray *)sectionIndexTitles {
    NSMutableArray *titles = [NSMutableArray array];
    for (id<NSFetchedResultsSectionInfo> info in self.sections) {
        NSString *title = [self sectionIndexTitleForSectionName:info.name];
        if (title) [titles addObject:title];
    }
    return titles;
}
- (NSInteger)sectionForSectionIndexTitle:(NSString *)title atIndex:(NSInteger)index {
    (void)title;
    return index;
}
- (id)objectAtIndexPath:(NSIndexPath *)indexPath {
    if (![indexPath isKindOfClass:NSIndexPath.class] || indexPath.length < 2)
        fail(@"Fetched results index paths require a section and item");
    NSUInteger section = [indexPath indexAtPosition:0], item = [indexPath indexAtPosition:1];
    if (section >= self.sections.count) fail(@"Fetched results section is out of range");
    id<NSFetchedResultsSectionInfo> info = [self.sections objectAtIndex:section];
    if (item >= info.objects.count) fail(@"Fetched results item is out of range");
    return [info.objects objectAtIndex:item];
}
- (NSIndexPath *)indexPathForObject:(id)object {
    NSUInteger section = 0;
    for (id<NSFetchedResultsSectionInfo> info in self.sections) {
        NSUInteger item = [info.objects indexOfObjectIdenticalTo:object];
        if (item != NSNotFound) return [NSIndexPath indexPathForItem:(NSInteger)item inSection:(NSInteger)section];
        ++section;
    }
    return nil;
}
- (void)mineEmitFromSections:(NSArray *)oldSections objects:(NSArray *)oldObjects notification:(NSNotification *)note {
    id<NSFetchedResultsControllerDelegate> delegate = _delegate;
    if (!delegate) return;
    BOOL will = [delegate respondsToSelector:@selector(controllerWillChangeContent:)];
    BOOL did = [delegate respondsToSelector:@selector(controllerDidChangeContent:)];
    BOOL objectSel = [delegate respondsToSelector:@selector(controller:didChangeObject:atIndexPath:forChangeType:newIndexPath:)];
    BOOL sectionSel = [delegate respondsToSelector:@selector(controller:didChangeSection:atIndex:forChangeType:)];
    if (!will && !did && !objectSel && !sectionSel) return;
    if (will) [delegate controllerWillChangeContent:self];
    NSArray *newSections = self.sections;
    if (sectionSel) {
        NSUInteger limit = oldSections.count < newSections.count ? oldSections.count : newSections.count;
        for (NSUInteger i = oldSections.count; i > limit;) {
            --i;
            [delegate controller:self didChangeSection:[oldSections objectAtIndex:i]
                         atIndex:i forChangeType:NSFetchedResultsChangeDelete];
        }
        for (NSUInteger i = limit; i < newSections.count; ++i) {
            [delegate controller:self didChangeSection:[newSections objectAtIndex:i]
                         atIndex:i forChangeType:NSFetchedResultsChangeInsert];
        }
        for (NSUInteger i = 0; i < limit; ++i) {
            id<NSFetchedResultsSectionInfo> oldInfo = [oldSections objectAtIndex:i];
            id<NSFetchedResultsSectionInfo> newInfo = [newSections objectAtIndex:i];
            if ([oldInfo.name isEqualToString:newInfo.name]) continue;
            [delegate controller:self didChangeSection:oldInfo atIndex:i forChangeType:NSFetchedResultsChangeDelete];
            [delegate controller:self didChangeSection:newInfo atIndex:i forChangeType:NSFetchedResultsChangeInsert];
        }
    }
    if (objectSel) {
        NSDictionary *oldMap = sectionIndexMap(oldSections);
        NSDictionary *newMap = sectionIndexMap(newSections);
        NSSet *updated = [note.userInfo objectForKey:NSUpdatedObjectsKey] ?: [NSSet set];
        NSSet *refreshed = [note.userInfo objectForKey:NSRefreshedObjectsKey] ?: [NSSet set];
        NSMutableSet *touched = [NSMutableSet set];
        for (id object in updated) [touched addObject:objectIdentity(object)];
        for (id object in refreshed) [touched addObject:objectIdentity(object)];
        NSMutableArray *deletes = [NSMutableArray array];
        for (NSString *key in oldMap)
            if (![newMap objectForKey:key]) [deletes addObject:[oldMap objectForKey:key]];
        [deletes sortUsingSelector:@selector(compare:)];
        for (NSUInteger i = deletes.count; i > 0;) {
            --i;
            NSIndexPath *path = [deletes objectAtIndex:i];
            id object = nil;
            NSUInteger section = [path indexAtPosition:0], item = [path indexAtPosition:1];
            if (section < oldSections.count) {
                NSArray *rows = ((id<NSFetchedResultsSectionInfo>)[oldSections objectAtIndex:section]).objects;
                if (item < rows.count) object = [rows objectAtIndex:item];
            }
            [delegate controller:self didChangeObject:object atIndexPath:path
                 forChangeType:NSFetchedResultsChangeDelete newIndexPath:nil];
        }
        NSMutableArray *inserts = [NSMutableArray array];
        for (NSString *key in newMap)
            if (![oldMap objectForKey:key]) [inserts addObject:[newMap objectForKey:key]];
        [inserts sortUsingSelector:@selector(compare:)];
        for (NSIndexPath *path in inserts) {
            [delegate controller:self didChangeObject:[self objectAtIndexPath:path] atIndexPath:nil
                 forChangeType:NSFetchedResultsChangeInsert newIndexPath:path];
        }
        for (NSString *key in oldMap) {
            NSIndexPath *from = [oldMap objectForKey:key], *to = [newMap objectForKey:key];
            if (!to) continue;
            id object = [self objectAtIndexPath:to];
            if ([from compare:to] != NSOrderedSame) {
                [delegate controller:self didChangeObject:object atIndexPath:from
                     forChangeType:NSFetchedResultsChangeMove newIndexPath:to];
            } else if ([touched containsObject:key]) {
                [delegate controller:self didChangeObject:object atIndexPath:from
                     forChangeType:NSFetchedResultsChangeUpdate newIndexPath:nil];
            }
        }
        (void)oldObjects;
    }
    if (did) [delegate controllerDidChangeContent:self];
}
- (void)mineContextChanged:(NSNotification *)note {
    if (!_fetched || _updating) return;
    NSArray *oldObjects = [[_fetchedObjects retain] autorelease];
    NSArray *oldSections = [[_sections retain] autorelease];
    _updating = YES;
    @try {
        NSError *error = nil;
        NSArray *rows = [_context executeFetchRequest:_request error:&error];
        if (!rows) return;
        [self mineRebuild:rows];
        [self mineEmitFromSections:oldSections objects:oldObjects notification:note];
    } @finally {
        _updating = NO;
    }
}
+ (void)deleteCacheWithName:(NSString *)name { (void)name; }
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_request release];
    [_context release];
    [_sectionNameKeyPath release];
    [_cacheName release];
    [_fetchedObjects release];
    [_sections release];
    [super dealloc];
}
@end

@implementation NSIndexPath (NSFetchedResultsController)
+ (NSIndexPath *)indexPathForItem:(NSInteger)item inSection:(NSInteger)section {
    if (item < 0 || section < 0) fail(@"Index path item and section must be nonnegative");
    NSUInteger indexes[2] = {(NSUInteger)section, (NSUInteger)item};
    return [self indexPathWithIndexes:indexes length:2];
}
- (NSInteger)item { return (NSInteger)[self indexAtPosition:1]; }
- (NSInteger)section { return (NSInteger)[self indexAtPosition:0]; }
@end
