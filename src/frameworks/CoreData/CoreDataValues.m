/* SPDX-License-Identifier: MIT -- original Mine model descriptor/value transformation. */
#import "CoreDataStorePrivate.h"
static BOOL valueError(NSError **e,NSString *s){if(e)*e=[NSError errorWithDomain:NSCocoaErrorDomain code:NSPersistentStoreSaveError userInfo:@{NSLocalizedDescriptionKey:s}];return NO;}
/* Scalar record values also appear in legacy model/default-value plists. */
static id storedScalar(NSAttributeDescription *a,id value){
    if(a.attributeType==NSUUIDAttributeType){unsigned char bytes[16];[(NSUUID *)value getUUIDBytes:bytes];return [NSData dataWithBytes:bytes length:sizeof(bytes)];}
    if(a.attributeType==NSURIAttributeType)return [(NSURL *)value absoluteString];
    return value;
}
static id decodedScalar(NSAttributeDescription *a,id value,NSError **error){
    if(a.attributeType==NSUUIDAttributeType){
        if(![value isKindOfClass:NSData.class]||[(NSData *)value length]!=16){valueError(error,@"UUID attributes require 16 stored bytes");return nil;}
        return [[[NSUUID alloc]initWithUUIDBytes:[(NSData *)value bytes]]autorelease];
    }
    if(a.attributeType==NSURIAttributeType){
        if(![value isKindOfClass:NSString.class]||!(value=[NSURL URLWithString:value])){valueError(error,@"URI attributes require a stored URL string");return nil;}
    }
    return value;
}
NSDictionary *MineCDPersistentValues(NSManagedObject *o,NSError **error){
    NSMutableDictionary *values=[NSMutableDictionary dictionary];
    @try{for(NSAttributeDescription *a in o.entity.attributesByName.allValues){if(a.isTransient)continue;id v=[o->_values objectForKey:a.name];if(!v)continue;
        /* Keep record values property-list compatible for both SQLite formats
         * and migration snapshots. The public managed value remains NSUUID/NSURL. */
        v=storedScalar(a,v);
        if(a.attributeType==NSTransformableAttributeType){NSValueTransformer *t=a.valueTransformerName?[NSValueTransformer valueTransformerForName:a.valueTransformerName]:nil;
            if(a.valueTransformerName&&!t){valueError(error,@"Named attribute transformer is not registered");return nil;}
            v=t?[t transformedValue:v]:[NSKeyedArchiver archivedDataWithRootObject:v];
            if(![v isKindOfClass:NSData.class]){valueError(error,@"Transformable attributes require real serialized NSData");return nil;}}
        [values setObject:v forKey:a.name];
    }}@catch(NSException *e){valueError(error,e.reason);return nil;}return values;
}
NSDictionary *MineCDDecodedValues(NSEntityDescription *entity,NSDictionary *stored,NSError **error){
    NSMutableDictionary *values=[NSMutableDictionary dictionary];
    @try{for(NSString *name in stored){NSAttributeDescription *a=[entity.attributesByName objectForKey:name];if(!a||a.isTransient){valueError(error,@"Store contains an unknown or transient attribute");return nil;}id v=[stored objectForKey:name];
        v=decodedScalar(a,v,error);if(!v)return nil;
        if(a.attributeType==NSTransformableAttributeType){NSValueTransformer *t=a.valueTransformerName?[NSValueTransformer valueTransformerForName:a.valueTransformerName]:nil;
            if(a.valueTransformerName&&(!t||![[t class]allowsReverseTransformation])){valueError(error,@"Named attribute reverse transformer is unavailable");return nil;}
            v=t?[t reverseTransformedValue:v]:[NSKeyedUnarchiver unarchiveTopLevelObjectWithData:v error:error];if(!v){valueError(error,@"Unable to decode transformable attribute data");return nil;}}
        [values setObject:v forKey:name];
    }}@catch(NSException *e){valueError(error,e.reason);return nil;}return values;
}
static NSArray *byName(NSArray *a){return [a sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"name"ascending:YES]]];}
NSDictionary *MineCDModelDescriptor(NSManagedObjectModel *model){
    NSMutableArray *entities=[NSMutableArray array];
    for(NSEntityDescription *e in byName(model.entities)){
        NSMutableArray *properties=[NSMutableArray array],*indexes=[NSMutableArray array];
        for(NSPropertyDescription *p in byName(e.properties)){
            NSMutableDictionary *d=[NSMutableDictionary dictionaryWithDictionary:@{@"name":p.name,@"optional":@(p.isOptional),@"transient":@(p.isTransient),@"indexed":@(p.isIndexed)}];
            if(p.renamingIdentifier)[d setObject:p.renamingIdentifier forKey:@"renaming"];if(p.versionHashModifier)[d setObject:p.versionHashModifier forKey:@"versionModifier"];
            NSMutableArray *validation=[NSMutableArray array];for(NSPredicate *v in p.validationPredicates)[validation addObject:v.predicateFormat];[d setObject:validation forKey:@"validation"];
            if([p isKindOfClass:NSAttributeDescription.class]){NSAttributeDescription *a=(id)p;[d setObject:@"attribute"forKey:@"kind"];[d setObject:@(a.attributeType)forKey:@"type"];if(a.defaultValue)[d setObject:storedScalar(a,a.defaultValue) forKey:@"default"];if(a.valueTransformerName)[d setObject:a.valueTransformerName forKey:@"transformer"];}
            else{NSRelationshipDescription *r=(id)p;[d setObject:@"relationship"forKey:@"kind"];[d setObject:r.destinationEntity.name forKey:@"destination"];if(r.inverseRelationship)[d setObject:r.inverseRelationship.name forKey:@"inverse"];[d setObject:@(r.minCount)forKey:@"min"];[d setObject:@(r.maxCount)forKey:@"max"];[d setObject:@(r.deleteRule)forKey:@"delete"];[d setObject:@(r.isOrdered)forKey:@"ordered"];}
            [properties addObject:d];
        }
        for(NSFetchIndexDescription *i in byName(e.indexes)){NSMutableArray *elements=[NSMutableArray array];for(NSFetchIndexElementDescription *el in i.elements)[elements addObject:@{@"name":el.propertyName,@"type":@(el.collationType),@"ascending":@(el.isAscending)}];NSMutableDictionary *d=[NSMutableDictionary dictionaryWithDictionary:@{@"name":i.name,@"elements":elements}];if(i.partialIndexPredicate)[d setObject:i.partialIndexPredicate.predicateFormat forKey:@"partial"];[indexes addObject:d];}
        NSMutableDictionary *d=[NSMutableDictionary dictionaryWithDictionary:@{@"name":e.name,@"class":e.managedObjectClassName,@"properties":properties,@"indexes":indexes}];if(e.superentity)[d setObject:e.superentity.name forKey:@"super"];if(e.versionHashModifier)[d setObject:e.versionHashModifier forKey:@"versionModifier"];[entities addObject:d];
    }
    return @{@"descriptor":@1,@"entities":entities,@"versions":[model.versionIdentifiers.allObjects sortedArrayUsingSelector:@selector(compare:)]};
}
static void restoreValidation(NSPropertyDescription *property, id formats) {
    if (!formats) return;
    if (![formats isKindOfClass:NSArray.class])
        @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid validation predicate list" userInfo:nil];
    NSMutableArray *predicates = [NSMutableArray array], *warnings = [NSMutableArray array];
    for (id format in formats) {
        if (![format isKindOfClass:NSString.class])
            @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"Invalid stored validation predicate" userInfo:nil];
        [predicates addObject:[NSPredicate predicateWithFormat:format]];
        [warnings addObject:@""];
    }
    [property setValidationPredicates:predicates withValidationWarnings:warnings];
}
NSManagedObjectModel *MineCDModelFromDescriptor(NSDictionary *descriptor) {
    if (![descriptor isKindOfClass:NSDictionary.class] || ![[descriptor objectForKey:@"descriptor"] isEqual:@1]) return nil;
    NSArray *entityInfos = [descriptor objectForKey:@"entities"], *versions = [descriptor objectForKey:@"versions"];
    if (![entityInfos isKindOfClass:NSArray.class] || ![versions isKindOfClass:NSArray.class]) return nil;
    @try {
        NSMutableArray *entities = [NSMutableArray array];
        NSMutableDictionary *byName = [NSMutableDictionary dictionary];
        NSMutableArray *relationships = [NSMutableArray array], *supers = [NSMutableArray array];
        for (NSDictionary *info in entityInfos) {
            if (![info isKindOfClass:NSDictionary.class] || ![[info objectForKey:@"properties"] isKindOfClass:NSArray.class] ||
                ![[info objectForKey:@"indexes"] isKindOfClass:NSArray.class]) return nil;
            NSEntityDescription *entity = [[NSEntityDescription alloc] init];
            [entity setName:[info objectForKey:@"name"]];
            if ([[info objectForKey:@"class"] isKindOfClass:NSString.class]) [entity setManagedObjectClassName:[info objectForKey:@"class"]];
            if ([[info objectForKey:@"versionModifier"] isKindOfClass:NSString.class]) [entity setVersionHashModifier:[info objectForKey:@"versionModifier"]];
            NSMutableArray *properties = [NSMutableArray array];
            for (NSDictionary *prop in [info objectForKey:@"properties"]) {
                if (![prop isKindOfClass:NSDictionary.class]) { [entity release]; return nil; }
                NSString *kind = [prop objectForKey:@"kind"];
                if ([kind isEqual:@"attribute"]) {
                    NSAttributeDescription *attribute = [[NSAttributeDescription alloc] init];
                    [attribute setName:[prop objectForKey:@"name"]];
                    [attribute setAttributeType:[[prop objectForKey:@"type"] unsignedIntegerValue]];
                    [attribute setOptional:[[prop objectForKey:@"optional"] boolValue]];
                    [attribute setTransient:[[prop objectForKey:@"transient"] boolValue]];
                    [attribute setIndexed:[[prop objectForKey:@"indexed"] boolValue]];
                    if ([[prop objectForKey:@"renaming"] isKindOfClass:NSString.class]) [attribute setRenamingIdentifier:[prop objectForKey:@"renaming"]];
                    if ([[prop objectForKey:@"versionModifier"] isKindOfClass:NSString.class]) [attribute setVersionHashModifier:[prop objectForKey:@"versionModifier"]];
                    if ([prop objectForKey:@"default"]) {
                        id value=decodedScalar(attribute,[prop objectForKey:@"default"],NULL);
                        if(!value){[attribute release];[entity release];return nil;}
                        [attribute setDefaultValue:value];
                    }
                    if ([[prop objectForKey:@"transformer"] isKindOfClass:NSString.class]) [attribute setValueTransformerName:[prop objectForKey:@"transformer"]];
                    restoreValidation(attribute, [prop objectForKey:@"validation"]);
                    [properties addObject:attribute]; [attribute release];
                } else if ([kind isEqual:@"relationship"]) {
                    NSRelationshipDescription *rel = [[NSRelationshipDescription alloc] init];
                    [rel setName:[prop objectForKey:@"name"]];
                    [rel setOptional:[[prop objectForKey:@"optional"] boolValue]];
                    [rel setTransient:[[prop objectForKey:@"transient"] boolValue]];
                    [rel setIndexed:[[prop objectForKey:@"indexed"] boolValue]];
                    [rel setMinCount:[[prop objectForKey:@"min"] unsignedIntegerValue]];
                    [rel setMaxCount:[[prop objectForKey:@"max"] unsignedIntegerValue]];
                    [rel setDeleteRule:[[prop objectForKey:@"delete"] unsignedIntegerValue]];
                    [rel setOrdered:[[prop objectForKey:@"ordered"] boolValue]];
                    if ([[prop objectForKey:@"renaming"] isKindOfClass:NSString.class]) [rel setRenamingIdentifier:[prop objectForKey:@"renaming"]];
                    if ([[prop objectForKey:@"versionModifier"] isKindOfClass:NSString.class]) [rel setVersionHashModifier:[prop objectForKey:@"versionModifier"]];
                    restoreValidation(rel, [prop objectForKey:@"validation"]);
                    [relationships addObject:@{@"rel":rel, @"destination":[prop objectForKey:@"destination"] ?: [NSNull null], @"inverse":[prop objectForKey:@"inverse"] ?: [NSNull null]}];
                    [properties addObject:rel]; [rel release];
                } else { [entity release]; return nil; }
            }
            [entity setProperties:properties];
            NSMutableArray *indexes = [NSMutableArray array];
            for (NSDictionary *indexInfo in [info objectForKey:@"indexes"]) {
                if (![indexInfo isKindOfClass:NSDictionary.class] || ![[indexInfo objectForKey:@"elements"] isKindOfClass:NSArray.class]) { [entity release]; return nil; }
                NSMutableArray *elements = [NSMutableArray array];
                for (NSDictionary *element in [indexInfo objectForKey:@"elements"]) {
                    NSPropertyDescription *property = [entity.propertiesByName objectForKey:[element objectForKey:@"name"]];
                    if (!property || ![[element objectForKey:@"type"] isKindOfClass:NSNumber.class]) { [entity release]; return nil; }
                    NSFetchIndexElementDescription *item = [[NSFetchIndexElementDescription alloc] initWithProperty:property collationType:[[element objectForKey:@"type"] unsignedIntegerValue]];
                    [item setAscending:[[element objectForKey:@"ascending"] boolValue]];
                    [elements addObject:item]; [item release];
                }
                NSFetchIndexDescription *index = [[NSFetchIndexDescription alloc] initWithName:[indexInfo objectForKey:@"name"] elements:elements];
                if ([[indexInfo objectForKey:@"partial"] isKindOfClass:NSString.class])
                    [index setPartialIndexPredicate:[NSPredicate predicateWithFormat:[indexInfo objectForKey:@"partial"]]];
                [indexes addObject:index]; [index release];
            }
            [entity setIndexes:indexes];
            if ([info objectForKey:@"super"]) [supers addObject:@{@"entity":entity, @"super":[info objectForKey:@"super"]}];
            [byName setObject:entity forKey:entity.name]; [entities addObject:entity]; [entity release];
        }
        for (NSDictionary *item in relationships) {
            NSRelationshipDescription *rel = [item objectForKey:@"rel"];
            id destination = [item objectForKey:@"destination"], inverse = [item objectForKey:@"inverse"];
            NSEntityDescription *target = [destination isKindOfClass:NSString.class] ? [byName objectForKey:destination] : nil;
            if (!target) return nil;
            [rel setDestinationEntity:target];
            if ([inverse isKindOfClass:NSString.class]) {
                NSRelationshipDescription *other = [target.relationshipsByName objectForKey:inverse];
                if (!other) return nil;
                [rel setInverseRelationship:other];
            }
        }
        for (NSDictionary *item in supers) {
            NSEntityDescription *parent = [byName objectForKey:[item objectForKey:@"super"]];
            if (!parent) return nil;
            NSMutableArray *children = [NSMutableArray arrayWithArray:parent.subentities];
            [children addObject:[item objectForKey:@"entity"]];
            [parent setSubentities:children];
        }
        NSManagedObjectModel *model = [[NSManagedObjectModel alloc] init];
        [model setEntities:entities];
        [model setVersionIdentifiers:[NSSet setWithArray:versions]];
        if (![MineCDModelDescriptor(model) isEqual:descriptor]) { [model release]; return nil; }
        return [model autorelease];
    } @catch (NSException *exception) {
        return nil;
    }
}
