/* SPDX-License-Identifier: MIT -- Mine Core Data lightweight SQLite migration. */
#import "CoreDataStorePrivate.h"
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static NSError *migrationError(NSInteger code, NSString *message, NSError *underlying) {
    NSDictionary *info = underlying ? @{NSLocalizedDescriptionKey:message, NSUnderlyingErrorKey:underlying}
                                   : @{NSLocalizedDescriptionKey:message};
    return [NSError errorWithDomain:NSCocoaErrorDomain code:code userInfo:info];
}

static BOOL failMigration(NSError **error, NSInteger code, NSString *message, NSError *underlying) {
    if (error) *error = migrationError(code, message, underlying);
    return NO;
}

static NSError *posixError(int code) {
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil];
}

static NSDictionary *modelSignature(NSManagedObjectModel *model) {
    NSMutableDictionary *renames = [NSMutableDictionary dictionary];
    for (NSEntityDescription *entity in model.entities)
        if (entity.renamingIdentifier.length) [renames setObject:entity.renamingIdentifier forKey:entity.name];
    return @{@"descriptor":MineCDModelDescriptor(model), @"entityRenamings":renames};
}

static BOOL supportedAttribute(NSAttributeType type) {
    switch (type) {
    case NSInteger16AttributeType: case NSInteger32AttributeType: case NSInteger64AttributeType:
    case NSDoubleAttributeType: case NSFloatAttributeType: case NSBooleanAttributeType:
    case NSStringAttributeType: case NSDateAttributeType: case NSBinaryDataAttributeType:
        return YES;
    default:
        return NO;
    }
}

// An explicit renaming identifier can match either a prior name or its stable ID.
static id priorDescription(id next, NSDictionary *previous, BOOL *ambiguous) {
    NSString *name = [next name], *rename = [next renamingIdentifier];
    id matched = nil;
    if (rename.length) {
        for (id candidate in previous.allValues) {
            if (![rename isEqual:[candidate name]] && ![rename isEqual:[candidate renamingIdentifier]]) continue;
            if (matched) { *ambiguous = YES; return nil; }
            matched = candidate;
        }
    }
    return matched ?: [previous objectForKey:name];
}

static BOOL validRelationships(NSEntityDescription *entity, NSManagedObjectModel *model) {
    if (entity.superentity || entity.subentities.count) return NO;
    for (NSRelationshipDescription *rel in entity.relationshipsByName.allValues) {
        if (rel.isTransient) continue;
        NSRelationshipDescription *inverse = rel.inverseRelationship;
        if (rel.isOrdered || rel.destinationEntity.managedObjectModel != model ||
            (rel.maxCount && rel.minCount > rel.maxCount) ||
            (inverse && (inverse.isTransient || inverse.inverseRelationship != rel ||
                         inverse.destinationEntity != entity || inverse.entity != rel.destinationEntity)))
            return NO;
    }
    return YES;
}

@interface NSMappingModel () {
    NSDictionary *_sourceSignature, *_destinationSignature;
    NSDictionary *_entityPlans;
}
- (BOOL)matchesSource:(NSDictionary *)source destination:(NSDictionary *)destination;
@property(readonly) NSDictionary *entityPlans;
@end

@implementation NSMappingModel
@synthesize entityPlans = _entityPlans;

+ (instancetype)inferredMappingModelForSourceModel:(NSManagedObjectModel *)source
                                 destinationModel:(NSManagedObjectModel *)destination error:(NSError **)error {
    if (![source isKindOfClass:NSManagedObjectModel.class] || ![destination isKindOfClass:NSManagedObjectModel.class]) {
        failMigration(error, NSInferredMappingModelError, @"Two managed object models are required", nil);
        return nil;
    }
    @try {
        NSDictionary *sourceEntities = source.entitiesByName, *destinationEntities = destination.entitiesByName;
        NSMutableDictionary *plan = [NSMutableDictionary dictionary];
        NSMutableDictionary *sourceForDestination = [NSMutableDictionary dictionary];
        NSString *problem = @"Ordered relationships and entity inheritance are outside lightweight migration";
        for (NSEntityDescription *entity in source.entities)
            if (!validRelationships(entity, source)) goto failed;
        for (NSEntityDescription *entity in destination.entities)
            if (!validRelationships(entity, destination)) goto failed;
        problem = @"Destination uses an unsupported persistent attribute type";
        for (NSEntityDescription *entity in destination.entities)
            for (NSAttributeDescription *attribute in entity.attributesByName.allValues)
                if (!attribute.isTransient && !supportedAttribute(attribute.attributeType)) goto failed;

        problem = @"Entity renaming is ambiguous or references an absent entity";
        for (NSEntityDescription *entity in destination.entities) {
            BOOL ambiguous = NO;
            NSEntityDescription *previous = priorDescription(entity, sourceEntities, &ambiguous);
            if (ambiguous || (!previous && entity.renamingIdentifier.length) ||
                (previous && [sourceForDestination.allValues containsObject:previous.name])) goto failed;
            if (previous) [sourceForDestination setObject:previous.name forKey:entity.name];
        }
        for (NSString *name in sourceForDestination) {
            NSEntityDescription *entity = [destinationEntities objectForKey:name];
            NSEntityDescription *previous = [sourceEntities objectForKey:[sourceForDestination objectForKey:name]];
            NSMutableDictionary *attributes = [NSMutableDictionary dictionary], *relationships = [NSMutableDictionary dictionary];
            NSDictionary *priorProperties = previous.propertiesByName;
            NSMutableSet *used = [NSMutableSet set];
            for (NSPropertyDescription *property in entity.properties) {
                if (property.isTransient) continue;
                BOOL ambiguous = NO;
                NSPropertyDescription *prior = priorDescription(property, priorProperties, &ambiguous);
                problem = @"Property renaming is ambiguous or changes a transient property";
                if (ambiguous || (!prior && property.renamingIdentifier.length) ||
                    (prior && (prior.isTransient || [used containsObject:prior.name]))) goto failed;
                if (prior) [used addObject:prior.name];
                if ([property isKindOfClass:NSAttributeDescription.class]) {
                    NSAttributeDescription *attribute = (id)property, *old = (id)prior;
                    problem = @"Attribute requires a compatible scalar type or a default for missing mandatory values";
                    if (!supportedAttribute(attribute.attributeType) ||
                        (old && (![old isKindOfClass:NSAttributeDescription.class] || old.attributeType != attribute.attributeType)) ||
                        (!attribute.isOptional && !attribute.defaultValue && (!old || old.isOptional))) goto failed;
                    if (old) [attributes setObject:old.name forKey:attribute.name];
                } else {
                    NSRelationshipDescription *rel = (id)property, *old = (id)prior;
                    problem = @"Relationship changes target or cardinality type, or requires new values";
                    if ((old && (![old isKindOfClass:NSRelationshipDescription.class] || old.isToMany != rel.isToMany ||
                         ![[sourceForDestination objectForKey:rel.destinationEntity.name] isEqual:old.destinationEntity.name])) ||
                        (!old && !rel.isOptional)) goto failed;
                    if (old) [relationships setObject:old.name forKey:rel.name];
                }
            }
            [plan setObject:@{@"name":entity.name, @"attributes":attributes, @"relationships":relationships}
                     forKey:previous.name];
        }
        NSMappingModel *result = [[[self alloc] init] autorelease];
        result->_sourceSignature = [modelSignature(source) copy];
        result->_destinationSignature = [modelSignature(destination) copy];
        result->_entityPlans = [plan copy];
        return result;
failed:
        failMigration(error, NSInferredMappingModelError, problem, nil);
        return nil;
    } @catch (NSException *e) {
        failMigration(error, NSInferredMappingModelError, e.reason, nil);
        return nil;
    }
}

+ (instancetype)mappingModelFromBundles:(NSArray<NSBundle *> *)bundles
                         forSourceModel:(NSManagedObjectModel *)source
                       destinationModel:(NSManagedObjectModel *)destination {
    if (!source || !destination) return nil;
    // Mine mapping manifests opt a specific model pair into the inferred rules.
    // A proprietary .cdm cannot supply executable mapping rules here.
    @try {
        NSDictionary *src = modelSignature(source), *dst = modelSignature(destination);
        if (!bundles) bundles = [NSBundle.allBundles arrayByAddingObjectsFromArray:NSBundle.allFrameworks];
        for (NSBundle *bundle in bundles)
            for (NSString *path in [bundle pathsForResourcesOfType:@"minemapping" inDirectory:nil]) {
                NSData *data = [NSData dataWithContentsOfFile:path];
                if (!data.length || data.length > 1024 * 1024) continue;
                id record = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL];
                if ([record isKindOfClass:NSDictionary.class] && [[record objectForKey:@"format"] isEqual:@"MineCoreDataMapping/1"] &&
                    [[record objectForKey:@"source"] isEqual:src] && [[record objectForKey:@"destination"] isEqual:dst])
                    return [self inferredMappingModelForSourceModel:source destinationModel:destination error:NULL];
            }
    } @catch (NSException *exception) {
        return nil;
    }
    return nil;
}

- (BOOL)matchesSource:(NSDictionary *)source destination:(NSDictionary *)destination {
    return [_sourceSignature isEqual:source] && [_destinationSignature isEqual:destination];
}

- (void)dealloc {
    [_sourceSignature release]; [_destinationSignature release]; [_entityPlans release];
    [super dealloc];
}
@end

static NSDictionary *mapAttributes(NSMappingModel *mapping, NSManagedObjectModel *source,
                                    NSManagedObjectModel *destination, NSDictionary *rows, NSError **error) {
    NSMutableDictionary *next = [NSMutableDictionary dictionaryWithCapacity:rows.count];
    NSDictionary *sourceEntities = source.entitiesByName, *destinationEntities = destination.entitiesByName;
    for (NSString *token in rows) {
        NSDictionary *row = [rows objectForKey:token];
        NSString *name = [row objectForKey:@"entity"];
        if (![sourceEntities objectForKey:name]) {
            failMigration(error, NSMigrationManagerSourceStoreError, @"Unknown source entity in migration store", nil);
            return nil;
        }
        NSDictionary *plan = [mapping.entityPlans objectForKey:name];
        if (!plan) continue; // A removed source entity has no destination rows.
        NSEntityDescription *entity = [destinationEntities objectForKey:[plan objectForKey:@"name"]];
        NSDictionary *sourceValues = [row objectForKey:@"values"], *attributePlan = [plan objectForKey:@"attributes"];
        NSMutableDictionary *values = [NSMutableDictionary dictionary];
        for (NSAttributeDescription *attribute in entity.attributesByName.allValues) {
            if (attribute.isTransient) continue;
            NSString *old = [attributePlan objectForKey:attribute.name];
            id value = old ? [sourceValues objectForKey:old] : attribute.defaultValue;
            if (!value && !attribute.isOptional) value = attribute.defaultValue;
            if (value) [values setObject:value forKey:attribute.name];
        }
        NSError *validation = nil;
        if (!MineCDValidateAttributes(entity, values, nil, &validation)) {
            failMigration(error, NSMigrationError, @"Migrated attribute validation failed", validation);
            return nil;
        }
        [next setObject:@{@"entity":entity.name, @"version":[row objectForKey:@"version"],
                          @"values":values, @"relationships":[NSMutableDictionary dictionary]} forKey:token];
    }
    return next;
}

static BOOL mapRelationships(NSMappingModel *mapping, NSManagedObjectModel *destination,
                             NSDictionary *source, NSDictionary *next, NSError **error) {
    NSDictionary *entities = destination.entitiesByName;
    for (NSString *token in next) {
        NSDictionary *row = [next objectForKey:token], *prior = [source objectForKey:token];
        NSEntityDescription *entity = [entities objectForKey:[row objectForKey:@"entity"]];
        NSDictionary *plan = [[mapping.entityPlans objectForKey:[prior objectForKey:@"entity"]] objectForKey:@"relationships"];
        NSDictionary *oldRelations = [prior objectForKey:@"relationships"];
        NSMutableDictionary *relationships = [row objectForKey:@"relationships"];
        for (NSRelationshipDescription *rel in entity.relationshipsByName.allValues) {
            if (rel.isTransient) continue;
            NSString *old = [plan objectForKey:rel.name];
            NSArray *targets = old ? [oldRelations objectForKey:old] : nil;
            NSUInteger count = targets.count;
            if ((!count && !rel.isOptional) || (count && count < rel.minCount) ||
                (rel.maxCount && count > rel.maxCount))
                return failMigration(error, NSMigrationError, @"Migrated relationship violates destination cardinality", nil);
            for (NSString *target in targets)
                if (![[[next objectForKey:target] objectForKey:@"entity"] isEqual:rel.destinationEntity.name])
                    return failMigration(error, NSMigrationError, @"Migrated relationship has an invalid target", nil);
            if (count) [relationships setObject:targets forKey:rel.name];
        }
    }
    for (NSString *token in next) {
        NSDictionary *row = [next objectForKey:token], *rels = [row objectForKey:@"relationships"];
        NSEntityDescription *entity = [entities objectForKey:[row objectForKey:@"entity"]];
        NSDictionary *descriptions = entity.relationshipsByName;
        for (NSString *name in rels) {
            NSRelationshipDescription *rel = [descriptions objectForKey:name];
            NSString *inverse = rel.inverseRelationship.name;
            if (!inverse) continue;
            for (NSString *target in [rels objectForKey:name]) {
                NSDictionary *other = [[next objectForKey:target] objectForKey:@"relationships"];
                if (![[other objectForKey:inverse] containsObject:token])
                    return failMigration(error, NSMigrationError, @"Migrated inverse relationship is not reciprocal", nil);
            }
        }
    }
    return YES;
}

static BOOL migrationOptionsValid(NSDictionary *options, BOOL readOnlyAllowed) {
    if (options && ![options isKindOfClass:NSDictionary.class]) return NO;
    for (NSString *key in options) {
        if ([key isEqual:NSReadOnlyPersistentStoreOption]) {
            id value = [options objectForKey:key];
            if (![value isKindOfClass:NSNumber.class] || (!readOnlyAllowed && [value boolValue])) return NO;
        } else if ([key isEqual:NSSQLitePragmasOption]) {
            // Journal mode and full synchronization are fixed during staging.
            if (![[options objectForKey:key] isKindOfClass:NSDictionary.class] ||
                [[options objectForKey:key] count]) return NO;
        } else return NO;
    }
    return YES;
}

static BOOL stagingSidecarsAbsent(NSString *path) {
    struct stat st;
    for (NSString *suffix in @[@"-journal", @"-wal", @"-shm"]) {
        const char *sidecar = [path stringByAppendingString:suffix].fileSystemRepresentation;
        if (lstat(sidecar, &st) == 0 || errno != ENOENT) return NO;
    }
    return YES;
}

static void cleanStagingPath(NSString *path) {
    if (!path) return;
    unlink(path.fileSystemRepresentation);
    for (NSString *suffix in @[@"-journal", @"-wal", @"-shm"])
        unlink([path stringByAppendingString:suffix].fileSystemRepresentation);
}

@implementation NSMigrationManager {
    NSManagedObjectModel *_sourceModel, *_destinationModel;
    NSMappingModel *_mappingModel;
    NSDictionary *_userInfo;
    NSError *_cancelled;
    float _migrationProgress;
    BOOL _migrating;
}
@synthesize sourceModel = _sourceModel, destinationModel = _destinationModel;

- (instancetype)initWithSourceModel:(NSManagedObjectModel *)source destinationModel:(NSManagedObjectModel *)destination {
    if (!(self = [super init])) return nil;
    if (![source isKindOfClass:NSManagedObjectModel.class] || ![destination isKindOfClass:NSManagedObjectModel.class]) {
        [self release];
        return nil;
    }
    _sourceModel = [source retain]; _destinationModel = [destination retain];
    _sourceModel->_used = YES; _destinationModel->_used = YES;
    return self;
}

- (NSMappingModel *)mappingModel { @synchronized (self) { return [[_mappingModel retain] autorelease]; } }
- (NSDictionary *)userInfo { @synchronized (self) { return [[_userInfo retain] autorelease]; } }
- (void)setUserInfo:(NSDictionary *)info {
    @synchronized (self) { [info retain]; [_userInfo release]; _userInfo = info; }
}
- (float)migrationProgress { @synchronized (self) { return _migrationProgress; } }

- (void)publishProgress:(float)progress {
    [self willChangeValueForKey:@"migrationProgress"];
    @synchronized (self) { _migrationProgress = progress; }
    [self didChangeValueForKey:@"migrationProgress"];
}

- (void)cancelMigrationWithError:(NSError *)error {
    @synchronized (self) {
        if (_migrating && !_cancelled)
            _cancelled = [migrationError(NSMigrationCancelledError, @"Store migration was cancelled", error) retain];
    }
}

- (BOOL)canContinue:(NSError **)error {
    @synchronized (self) {
        if (!_cancelled) return YES;
        if (error) *error = [[_cancelled retain] autorelease];
        return NO;
    }
}

- (BOOL)migrateStoreFromURL:(NSURL *)sourceURL type:(NSString *)sourceType options:(NSDictionary *)sourceOptions
           withMappingModel:(NSMappingModel *)mapping toDestinationURL:(NSURL *)destinationURL
            destinationType:(NSString *)destinationType destinationOptions:(NSDictionary *)destinationOptions
                      error:(NSError **)error {
    if (!sourceURL.isFileURL || !destinationURL.isFileURL || !sourceURL.path.length || !destinationURL.path.length ||
        ![sourceType isEqual:NSSQLiteStoreType] || ![destinationType isEqual:NSSQLiteStoreType] ||
        !migrationOptionsValid(sourceOptions, YES) || !migrationOptionsValid(destinationOptions, NO))
        return failMigration(error, NSMigrationError, @"Migration requires supported SQLite file URLs and options", nil);

    @synchronized (self) {
        if (_migrating)
            return failMigration(error, NSMigrationError, @"This manager already has a running migration", nil);
        _migrating = YES;
        [_cancelled release]; _cancelled = nil;
        [_mappingModel release]; _mappingModel = nil;
    }

    MineCDSQLiteBackend *reader = nil, *writer = nil;
    NSString *staging = nil;
    char *temporary = NULL;
    BOOL created = NO, published = NO;
    @try {
        [self publishProgress:0];
        NSDictionary *source = modelSignature(_sourceModel), *destination = modelSignature(_destinationModel);
        if (!mapping) mapping = [NSMappingModel inferredMappingModelForSourceModel:_sourceModel destinationModel:_destinationModel error:error];
        if (!mapping) return NO;
        if (![mapping isKindOfClass:NSMappingModel.class] || ![mapping matchesSource:source destination:destination])
            return failMigration(error, NSMigrationMissingMappingModelError, @"Mapping belongs to different model versions", nil);
        @synchronized (self) { _mappingModel = [mapping retain]; }

        NSError *underlying = nil;
        reader = [[MineCDSQLiteBackend alloc] initWithURL:sourceURL model:[source objectForKey:@"descriptor"]
                                                options:@{NSReadOnlyPersistentStoreOption:@YES} error:&underlying];
        NSDictionary *rows = reader ? [reader readRecords:&underlying] : nil;
        [reader close];
        if (!rows)
            return failMigration(error, NSMigrationManagerSourceStoreError, @"Unable to read the source Mine SQLite store", underlying);
        [self publishProgress:.2f];
        if (![self canContinue:error]) return NO;

        NSDictionary *next = mapAttributes(mapping, _sourceModel, _destinationModel, rows, error);
        if (!next) return NO;
        [self publishProgress:.55f];
        if (![self canContinue:error] || !mapRelationships(mapping, _destinationModel, rows, next, error)) return NO;
        [self publishProgress:.8f];
        if (![self canContinue:error]) return NO;

        NSString *target = destinationURL.path;
        NSString *name = [target stringByAppendingString:@".mine-migrate.XXXXXX"];
        temporary = strdup(name.fileSystemRepresentation);
        if (!temporary)
            return failMigration(error, NSMigrationManagerDestinationStoreError, @"Unable to allocate staging path", posixError(ENOMEM));
        int fd = mkstemp(temporary);
        if (fd < 0)
            return failMigration(error, NSMigrationManagerDestinationStoreError, @"Unable to create destination staging file", posixError(errno));
        created = YES;
        close(fd);
        staging = [NSString stringWithUTF8String:temporary];
        if (!staging)
            return failMigration(error, NSMigrationManagerDestinationStoreError, @"Staging path is not valid UTF-8", nil);

        writer = [[MineCDSQLiteBackend alloc] initWithURL:[NSURL fileURLWithPath:staging]
            model:[destination objectForKey:@"descriptor"]
            options:@{NSSQLitePragmasOption:@{@"journal_mode":@"DELETE"}} error:&underlying];
        NSDictionary *empty = writer ? [writer beginWrite:&underlying] : nil;
        if (!empty || ![writer commitRecords:next previous:empty error:&underlying])
            return failMigration(error, NSMigrationManagerDestinationStoreError, @"Unable to commit destination migration", underlying);
        [writer close];
        if (!stagingSidecarsAbsent(staging))
            return failMigration(error, NSMigrationManagerDestinationStoreError, @"Destination has uncommitted SQLite sidecars", nil);

        [self publishProgress:.95f];
        @synchronized (self) {
            if (![self canContinue:error]) return NO;
            if (!stagingSidecarsAbsent(target))
                return failMigration(error, NSMigrationManagerDestinationStoreError, @"Destination SQLite sidecars already exist", nil);
            if (renamex_np(temporary, target.fileSystemRepresentation, RENAME_EXCL) != 0)
                return failMigration(error, NSMigrationManagerDestinationStoreError, @"Unable to publish new destination store", posixError(errno));
            published = YES;
        }
        [self publishProgress:1];
        return YES;
    } @catch (NSException *exception) {
        return published || failMigration(error, NSMigrationError, exception.reason, nil);
    } @finally {
        [reader release]; [writer release];
        if (!published) {
            if (staging) cleanStagingPath(staging);
            else if (created) unlink(temporary);
        }
        free(temporary);
        @synchronized (self) { _migrating = NO; }
    }
}

- (void)dealloc {
    [_sourceModel release]; [_destinationModel release]; [_mappingModel release]; [_userInfo release]; [_cancelled release];
    [super dealloc];
}
@end
