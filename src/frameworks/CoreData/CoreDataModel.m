/* SPDX-License-Identifier: MIT -- original Mine CoreData model archive implementation.
 * Apple MOMs are format inputs only; no Apple implementation/resource embedded here. */
#import "CoreDataModelPrivate.h"
#include <objc/runtime.h>

static void badModel(NSString *reason) {@throw [NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];}
static void canEdit(NSManagedObjectModel *m) {if(m && m->_used)badModel(@"A model in use cannot be changed");}
static void requireName(NSString *s) {if(![s isKindOfClass:NSString.class]||!s.length)badModel(@"A model description requires a nonempty name");}
static id nullToNil(id v) {return v==NSNull.null?nil:v;}
static NSArray *arrayValues(id v) {
    if(!v)return @[];
    if([v isKindOfClass:NSDictionary.class])return [v allValues];
    if([v isKindOfClass:NSArray.class])return v;
    badModel(@"Invalid model collection");return nil;
}

/* Private archive adapters decode historical predicate/expression records into
 * Mine's real generic NSPredicate engine. They are not exported replacements for
 * the public NSExpression/NSComparisonPredicate APIs. Unsupported records fail. */
@interface MineCDArchivedExpression : NSObject <NSCoding> {
    NSInteger _kind;id _constant;NSString *_variable,*_path,*_selector;
    MineCDArchivedExpression *_operand;NSArray *_arguments;
}
- (NSString *)mineFormat:(NSMutableArray *)arguments;
@end
@implementation MineCDArchivedExpression
- (instancetype)initWithCoder:(NSCoder *)c {
    if((self=[super init])) {
        _kind=[c decodeIntegerForKey:@"NSExpressionType"];
        if(_kind==0)_constant=[[c decodeObjectForKey:@"NSConstantValue"] retain];
        else if(_kind==2)_variable=[[c decodeObjectForKey:@"NSVariable"] copy];
        else if(_kind==10)_path=[[c decodeObjectForKey:@"NSKeyPath"] copy];
        else if(_kind==3){_operand=[[c decodeObjectForKey:@"NSOperand"] retain];_selector=[[c decodeObjectForKey:@"NSSelectorName"] copy];_arguments=[[c decodeObjectForKey:@"NSArguments"] copy];}
        else if(_kind!=1)badModel(@"Unsupported archived model expression type");
    }return self;
}
- (NSString *)mineFormat:(NSMutableArray *)arguments {
    if(_kind==0){[arguments addObject:_constant?:NSNull.null];return @"%@";}
    if(_kind==1)return @"SELF";
    if(_kind==2){requireName(_variable);return [@"$" stringByAppendingString:_variable];}
    if(_kind==10){requireName(_path);[arguments addObject:_path];return @"%K";}
    if(_kind==3 && ([_selector isEqualToString:@"valueForKeyPath:"]||[_selector isEqualToString:@"valueForKey:"]) && _arguments.count==1 && [[_operand mineFormat:arguments] isEqualToString:@"SELF"]){
        MineCDArchivedExpression *arg=[_arguments objectAtIndex:0];
        if(![arg isKindOfClass:MineCDArchivedExpression.class])badModel(@"Invalid key-path expression argument");
        if([_selector isEqualToString:@"valueForKey:"] && (arg->_kind!=10 || [arg->_path rangeOfString:@"."].location!=NSNotFound))badModel(@"Literal valueForKey keys containing dots are not key paths");
        return [arg mineFormat:arguments];
    }
    badModel(@"Unsupported archived model expression function");return nil;
}
- (void)encodeWithCoder:(NSCoder *)c {(void)c;badModel(@"Archive expression adapters are consumed into predicates before model encoding");}
- (void)dealloc {[_constant release];[_variable release];[_path release];[_selector release];[_operand release];[_arguments release];[super dealloc];}
@end
@interface MineCDArchivedOperator : NSObject <NSCoding> {@public NSUInteger type,modifier,options;BOOL negate;}
@end
@implementation MineCDArchivedOperator
- (instancetype)initWithCoder:(NSCoder *)c {if((self=[super init])){type=[c decodeIntegerForKey:@"NSOperatorType"];modifier=[c decodeIntegerForKey:@"NSModifier"];options=[c decodeIntegerForKey:@"NSOptions"];negate=[c decodeBoolForKey:@"NSNegate"];}return self;}
- (void)encodeWithCoder:(NSCoder *)c {(void)c;badModel(@"Archive operator adapters are consumed into predicates before model encoding");}
@end
@interface MineCDArchivedComparisonPredicate : NSPredicate <NSCoding> {NSPredicate *_actual;NSString *_format;NSArray *_arguments;}
@end
@implementation MineCDArchivedComparisonPredicate
- (instancetype)initWithCoder:(NSCoder *)c {
    if((self=[super init])) {
        if([c containsValueForKey:@"MinePredicateFormat"]){_format=[[c decodeObjectForKey:@"MinePredicateFormat"] copy];_arguments=[[c decodeObjectForKey:@"MinePredicateArguments"] copy];}
        else {
            MineCDArchivedExpression *left=[c decodeObjectForKey:@"NSLeftExpression"],*right=[c decodeObjectForKey:@"NSRightExpression"];
            MineCDArchivedOperator *op=[c decodeObjectForKey:@"NSPredicateOperator"];
            if(![left isKindOfClass:MineCDArchivedExpression.class]||![right isKindOfClass:MineCDArchivedExpression.class]||![op isKindOfClass:MineCDArchivedOperator.class])badModel(@"Invalid archived comparison predicate");
            NSArray *operators=@[@"<",@"<=",@">",@">=",@"==",@"!=",@"MATCHES",@"LIKE",@"BEGINSWITH",@"ENDSWITH",@"IN"];
            if(op->type>=operators.count||op->modifier>2||(op->options&~3))badModel(@"Unsupported archived predicate operator/options");
            NSMutableArray *args=[NSMutableArray array];NSString *lhs=[left mineFormat:args],*rhs=[right mineFormat:args];
            NSString *flags=op->options==1?@"[c]":op->options==2?@"[d]":op->options==3?@"[cd]":@"";
            NSString *quantifier=op->modifier==1?@"ALL ":op->modifier==2?@"ANY ":@"";
            NSString *format=[NSString stringWithFormat:@"%@%@ %@%@ %@",quantifier,lhs,[operators objectAtIndex:op->type],flags,rhs];
            if(op->negate)format=[NSString stringWithFormat:@"NOT (%@)",format];
            _format=[format copy];_arguments=[args copy];
        }
        _actual=[[NSPredicate predicateWithFormat:_format argumentArray:_arguments] retain];
    }return self;
}
- (void)encodeWithCoder:(NSCoder *)c {[c encodeObject:_format forKey:@"MinePredicateFormat"];[c encodeObject:_arguments forKey:@"MinePredicateArguments"];}
- (BOOL)evaluateWithObject:(id)o {return [_actual evaluateWithObject:o];}
- (BOOL)evaluateWithObject:(id)o substitutionVariables:(NSDictionary *)v {return [_actual evaluateWithObject:o substitutionVariables:v];}
- (NSPredicate *)predicateWithSubstitutionVariables:(NSDictionary *)v {return [_actual predicateWithSubstitutionVariables:v];}
- (NSString *)predicateFormat {return _actual.predicateFormat;}
- (id)copyWithZone:(NSZone *)z {(void)z;return [self retain];}
- (void)dealloc {[_actual release];[_format release];[_arguments release];[super dealloc];}
@end
@interface MineCDArchivedCompoundPredicate : NSCompoundPredicate <NSCoding>
@end
@implementation MineCDArchivedCompoundPredicate
- (instancetype)initWithCoder:(NSCoder *)c {return [self initWithType:[c decodeIntegerForKey:@"NSCompoundPredicateType"] subpredicates:[c decodeObjectForKey:@"NSSubpredicates"]];}
- (void)encodeWithCoder:(NSCoder *)c {[c encodeInteger:self.compoundPredicateType forKey:@"NSCompoundPredicateType"];[c encodeObject:self.subpredicates forKey:@"NSSubpredicates"];}
@end
static void registerModelAliases(NSKeyedUnarchiver *u) {
    for(NSString *name in @[@"NSSelfExpression",@"NSConstantValueExpression",@"NSVariableExpression",@"NSKeyPathExpression",@"NSKeyPathSpecifierExpression"])[u setClass:MineCDArchivedExpression.class forClassName:name];
    for(NSString *name in @[@"NSComparisonPredicateOperator",@"NSEqualityPredicateOperator"])[u setClass:MineCDArchivedOperator.class forClassName:name];
    [u setClass:MineCDArchivedComparisonPredicate.class forClassName:@"NSComparisonPredicate"];
    [u setClass:MineCDArchivedCompoundPredicate.class forClassName:@"NSCompoundPredicate"];
}
static NSManagedObjectModel *decodeModel(NSData *data) {
    NSError *error=nil;NSKeyedUnarchiver *u=[[NSKeyedUnarchiver alloc] initForReadingFromData:data error:&error];
    if(!u)return nil;
    NSManagedObjectModel *model=nil;
    @try {
        u.requiresSecureCoding=NO;
        registerModelAliases(u);
        id root=[u decodeTopLevelObjectForKey:NSKeyedArchiveRootObjectKey error:&error];
        if([root isKindOfClass:NSManagedObjectModel.class])model=[root retain];
        [u finishDecoding];
    } @catch(NSException *e){(void)e;[model release];model=nil;}
    @finally {[u release];}
    return [model autorelease];
}

@implementation NSPropertyDescription
- (instancetype)init {if((self=[super init]))_optional=YES;return self;}
- (NSString *)name {return _name;}
- (void)setName:(NSString *)name {
    canEdit(_entity?_entity->_model:nil);requireName(name);
    if(class_getInstanceMethod(NSManagedObject.class,NSSelectorFromString(name)))badModel(@"A property cannot shadow an NSObject or NSManagedObject method");
    for(NSPropertyDescription *p in _entity.properties)if(p!=self&&[p.name isEqualToString:name])badModel(@"Duplicate property name");
    NSString *s=[name copy];[_name release];_name=s;
}
- (BOOL)isOptional {return _optional;}
- (void)setOptional:(BOOL)b {canEdit(_entity?_entity->_model:nil);_optional=b;}
- (BOOL)isTransient {return _transient;}
- (void)setTransient:(BOOL)b {canEdit(_entity?_entity->_model:nil);_transient=b;}
- (BOOL)isIndexed {return _indexed;}
- (void)setIndexed:(BOOL)b {canEdit(_entity?_entity->_model:nil);_indexed=b;}
- (NSEntityDescription *)entity {return _entity;}
#define CD_COPY_PROPERTY(TYPE,GET,SET,IVAR) - (TYPE)GET{return IVAR;} - (void)SET:(TYPE)v{canEdit(_entity?_entity->_model:nil);id n=[v copy];[IVAR release];IVAR=n;}
CD_COPY_PROPERTY(NSDictionary *,userInfo,setUserInfo,_userInfo)
CD_COPY_PROPERTY(NSString *,renamingIdentifier,setRenamingIdentifier,_renamingIdentifier)
CD_COPY_PROPERTY(NSString *,versionHashModifier,setVersionHashModifier,_versionHashModifier)
- (NSArray *)validationPredicates {return _validationPredicates?:@[];}
- (NSArray *)validationWarnings {return _validationWarnings?:@[];}
- (void)setValidationPredicates:(NSArray *)p withValidationWarnings:(NSArray *)w {
    canEdit(_entity?_entity->_model:nil);if(p.count!=w.count)badModel(@"Validation predicates and warnings must have equal counts");
    for(id v in p)if(![v isKindOfClass:NSPredicate.class])badModel(@"Invalid validation predicate");
    id np=[p copy],nw=[w copy];[_validationPredicates release];[_validationWarnings release];_validationPredicates=np;_validationWarnings=nw;
}
- (instancetype)initWithCoder:(NSCoder *)c {
    if((self=[self init])) {
        [self setName:[c decodeObjectForKey:@"NSPropertyName"]];_optional=[c decodeBoolForKey:@"NSIsOptional"];
        _transient=[c decodeBoolForKey:@"NSIsTransient"];_indexed=[c decodeBoolForKey:@"NSIsIndexed"];
        _renamingIdentifier=[[c decodeObjectForKey:@"NSRenamingIdentifier"] copy];_versionHashModifier=[[c decodeObjectForKey:@"NSVersionHashModifier"] copy];
        _userInfo=[[c decodeObjectForKey:@"NSUserInfo"] copy];_entity=[c decodeObjectForKey:@"NSEntity"];
        [self setValidationPredicates:[c decodeObjectForKey:@"NSValidationPredicates"] withValidationWarnings:[c decodeObjectForKey:@"NSValidationWarnings"]];
    }return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
    [c encodeObject:_name forKey:@"NSPropertyName"];[c encodeBool:_optional forKey:@"NSIsOptional"];[c encodeBool:_transient forKey:@"NSIsTransient"];[c encodeBool:_indexed forKey:@"NSIsIndexed"];
    [c encodeObject:_entity forKey:@"NSEntity"];[c encodeObject:_renamingIdentifier forKey:@"NSRenamingIdentifier"];[c encodeObject:_versionHashModifier forKey:@"NSVersionHashModifier"];[c encodeObject:_userInfo forKey:@"NSUserInfo"];[c encodeObject:_validationPredicates forKey:@"NSValidationPredicates"];[c encodeObject:_validationWarnings forKey:@"NSValidationWarnings"];
}
- (void)dealloc {[_name release];[_renamingIdentifier release];[_versionHashModifier release];[_userInfo release];[_validationPredicates release];[_validationWarnings release];[super dealloc];}
@end
@implementation NSAttributeDescription
- (NSAttributeType)attributeType {return _type;}
- (void)setAttributeType:(NSAttributeType)t {canEdit(_entity?_entity->_model:nil);_type=t;}
- (id)defaultValue {return _defaultValue;}
- (void)setDefaultValue:(id)v {canEdit(_entity?_entity->_model:nil);[v retain];[_defaultValue release];_defaultValue=v;}
CD_COPY_PROPERTY(NSString *,attributeValueClassName,setAttributeValueClassName,_attributeClassName)
CD_COPY_PROPERTY(NSString *,valueTransformerName,setValueTransformerName,_transformerName)
- (instancetype)initWithCoder:(NSCoder *)c {if((self=[super initWithCoder:c])){_type=[c decodeIntegerForKey:@"NSAttributeType"];_defaultValue=[[c decodeObjectForKey:@"NSDefaultValue"] retain];_attributeClassName=[[c decodeObjectForKey:@"NSAttributeValueClassName"] copy];_transformerName=[[c decodeObjectForKey:@"NSValueTransformerName"] copy];}return self;}
- (void)encodeWithCoder:(NSCoder *)c {[super encodeWithCoder:c];[c encodeInteger:_type forKey:@"NSAttributeType"];[c encodeObject:_defaultValue forKey:@"NSDefaultValue"];[c encodeObject:_attributeClassName forKey:@"NSAttributeValueClassName"];[c encodeObject:_transformerName forKey:@"NSValueTransformerName"];}
- (void)dealloc {[_defaultValue release];[_attributeClassName release];[_transformerName release];[super dealloc];}
@end
@implementation NSRelationshipDescription
- (instancetype)init {if((self=[super init])){_maxCount=1;_deleteRule=NSNullifyDeleteRule;}return self;}
- (NSEntityDescription *)destinationEntity {return _destination;}
- (void)setDestinationEntity:(NSEntityDescription *)v {canEdit(_entity?_entity->_model:nil);_destination=v;}
- (NSRelationshipDescription *)inverseRelationship {return _inverse;}
- (void)setInverseRelationship:(NSRelationshipDescription *)v {canEdit(_entity?_entity->_model:nil);_inverse=v;}
- (NSUInteger)minCount {return _minCount;}
- (void)setMinCount:(NSUInteger)n {canEdit(_entity?_entity->_model:nil);_minCount=n;}
- (NSUInteger)maxCount {return _maxCount;}
- (void)setMaxCount:(NSUInteger)n {canEdit(_entity?_entity->_model:nil);_maxCount=n;}
- (NSDeleteRule)deleteRule {return _deleteRule;}
- (void)setDeleteRule:(NSDeleteRule)n {canEdit(_entity?_entity->_model:nil);if(n>3)badModel(@"Invalid delete rule");_deleteRule=n;}
- (BOOL)isToMany {return _maxCount!=1;}
- (BOOL)isOrdered {return _ordered;}
- (void)setOrdered:(BOOL)b {canEdit(_entity?_entity->_model:nil);_ordered=b;}
- (instancetype)initWithCoder:(NSCoder *)c {if((self=[super initWithCoder:c])){_minCount=[c decodeIntegerForKey:@"NSMinCount"];_maxCount=[c decodeIntegerForKey:@"NSMaxCount"];_deleteRule=[c decodeIntegerForKey:@"NSDeleteRule"];_ordered=[c decodeBoolForKey:@"NSIsOrdered"];_destination=[c decodeObjectForKey:@"NSDestinationEntity"];_inverse=[c decodeObjectForKey:@"NSInverseRelationship"];}return self;}
- (void)encodeWithCoder:(NSCoder *)c {[super encodeWithCoder:c];[c encodeInteger:_minCount forKey:@"NSMinCount"];[c encodeInteger:_maxCount forKey:@"NSMaxCount"];[c encodeInteger:_deleteRule forKey:@"NSDeleteRule"];[c encodeBool:_ordered forKey:@"NSIsOrdered"];[c encodeObject:_destination forKey:@"NSDestinationEntity"];[c encodeObject:_inverse forKey:@"NSInverseRelationship"];}
@end
@implementation NSFetchIndexElementDescription
- (instancetype)initWithProperty:(NSPropertyDescription *)p collationType:(NSFetchIndexElementType)t {if(![p isKindOfClass:NSPropertyDescription.class]||t>1)badModel(@"Invalid index property/type");if((self=[super init])){_property=[p retain];_propertyName=[p.name copy];_collationType=t;_ascending=YES;}return self;}
- (NSPropertyDescription *)property {return _property;}
- (NSString *)propertyName {return _propertyName;}
- (NSFetchIndexElementType)collationType {return _collationType;}
- (BOOL)isAscending {return _ascending;}
- (void)setAscending:(BOOL)b {canEdit(_index&&_index->_indexEntity?_index->_indexEntity->_model:nil);_ascending=b;}
- (NSFetchIndexDescription *)indexDescription {return _index;}
- (instancetype)initWithCoder:(NSCoder *)c {if((self=[super init])){_propertyName=[[c decodeObjectForKey:@"NSPropertyName"] copy];requireName(_propertyName);_collationType=[c decodeIntegerForKey:@"NSFetchIndexElementType"];_ascending=[c decodeBoolForKey:@"NSAscending"];_index=[c decodeObjectForKey:@"NSFetchIndexDescription"];if(_collationType>1)badModel(@"Unknown index collation type");}return self;}
- (void)encodeWithCoder:(NSCoder *)c {[c encodeObject:_propertyName forKey:@"NSPropertyName"];[c encodeInteger:_collationType forKey:@"NSFetchIndexElementType"];[c encodeBool:_ascending forKey:@"NSAscending"];[c encodeObject:_index forKey:@"NSFetchIndexDescription"];}
- (void)dealloc {[_property release];[_propertyName release];[super dealloc];}
@end
@implementation NSFetchIndexDescription
- (instancetype)initWithName:(NSString *)n elements:(NSArray *)a {if((self=[super init])){[self setName:n];[self setElements:a];}return self;}
- (NSString *)name {return _indexName;}
- (void)setName:(NSString *)n {canEdit(_indexEntity?_indexEntity->_model:nil);requireName(n);id s=[n copy];[_indexName release];_indexName=s;}
- (NSArray *)elements {return _elements;}
- (void)setElements:(NSArray *)a {canEdit(_indexEntity?_indexEntity->_model:nil);for(id v in a)if(![v isKindOfClass:NSFetchIndexElementDescription.class])badModel(@"Invalid index element");id n=[a copy]?:[@[] copy];for(NSFetchIndexElementDescription *old in _elements)if(old->_index==self)old->_index=nil;[_elements release];_elements=n;for(NSFetchIndexElementDescription *e in _elements)e->_index=self;}
- (NSPredicate *)partialIndexPredicate {return _partial;}
- (void)setPartialIndexPredicate:(NSPredicate *)p {canEdit(_indexEntity?_indexEntity->_model:nil);[p retain];[_partial release];_partial=p;}
- (NSEntityDescription *)entity {return _indexEntity;}
- (instancetype)initWithCoder:(NSCoder *)c {if((self=[super init])){[self setName:[c decodeObjectForKey:@"NSIndexName"]];[self setElements:[c decodeObjectForKey:@"NSIndexElements"]];_partial=[[c decodeObjectForKey:@"NSPartialIndexPredicate"] retain];_indexEntity=[c decodeObjectForKey:@"NSEntity"];}return self;}
- (void)encodeWithCoder:(NSCoder *)c {[c encodeObject:_indexName forKey:@"NSIndexName"];[c encodeObject:_elements forKey:@"NSIndexElements"];[c encodeObject:_partial forKey:@"NSPartialIndexPredicate"];[c encodeObject:_indexEntity forKey:@"NSEntity"];}
- (void)dealloc {for(NSFetchIndexElementDescription *e in _elements)if(e->_index==self)e->_index=nil;[_indexName release];[_elements release];[_partial release];[super dealloc];}
@end

/* A used model is immutable. Cache its descriptor maps once per entity instead
 * of allocating and scanning every field on each managed property access. */
static NSDictionary *entityPropertyMap(NSEntityDescription *entity,unsigned kind) {
    static char keys[3];BOOL frozen=entity->_model&&entity->_model->_used;
    @synchronized(entity) {
        NSDictionary *cached=frozen?objc_getAssociatedObject(entity,&keys[kind]):nil;
        if(cached)return cached;
        NSMutableDictionary *map=[NSMutableDictionary dictionary];
        if(!kind) {
            if(entity->_superentity)[map addEntriesFromDictionary:entity->_superentity.propertiesByName];
            for(NSPropertyDescription *property in entity->_properties)map[property.name]=property;
        } else {
            for(NSPropertyDescription *property in entity.propertiesByName.allValues)
                if(kind==1?[property isKindOfClass:NSAttributeDescription.class]:[property isKindOfClass:NSRelationshipDescription.class])map[property.name]=property;
        }
        NSDictionary *result=[[map copy]autorelease];
        if(frozen)objc_setAssociatedObject(entity,&keys[kind],result,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return result;
    }
}
@implementation NSEntityDescription
- (instancetype)init {if((self=[super init])){_properties=[@[] copy];_indexes=[@[] copy];_subentities=[@[] copy];_className=[@"NSManagedObject" copy];}return self;}
- (NSString *)name {return _name;}
- (void)setName:(NSString *)name {canEdit(_model);requireName(name);for(NSEntityDescription *e in _model.entities)if(e!=self&&[e.name isEqualToString:name])badModel(@"Duplicate entity name");id n=[name copy];[_name release];_name=n;}
- (NSString *)managedObjectClassName {return _className;}
- (void)setManagedObjectClassName:(NSString *)n {canEdit(_model);requireName(n);id s=[n copy];[_className release];_className=s;}
- (NSArray *)properties {return _properties;}
- (void)setProperties:(NSArray *)a {
    canEdit(_model);NSMutableSet *names=[NSMutableSet set];
    for(NSPropertyDescription *p in a){if(![p isKindOfClass:NSAttributeDescription.class]&&![p isKindOfClass:NSRelationshipDescription.class])badModel(@"Unsupported model property kind");requireName(p.name);if([names containsObject:p.name]||(p->_entity&&p->_entity!=self))badModel(@"Duplicate or already-owned property");[names addObject:p.name];}
    id copy=[a copy]?:[@[] copy];for(NSPropertyDescription *p in _properties)if(p->_entity==self)p->_entity=nil;[_properties release];_properties=copy;for(NSPropertyDescription *p in _properties)p->_entity=self;
}
- (NSDictionary *)propertiesByName {return entityPropertyMap(self,0);}
- (NSDictionary *)attributesByName {return entityPropertyMap(self,1);}
- (NSDictionary *)relationshipsByName {return entityPropertyMap(self,2);}
- (NSArray *)indexes {return _indexes;}
- (void)setIndexes:(NSArray *)a {canEdit(_model);NSMutableSet *names=[NSMutableSet set];for(NSFetchIndexDescription *i in a){if(![i isKindOfClass:NSFetchIndexDescription.class]||[names containsObject:i.name]||(i->_indexEntity&&i->_indexEntity!=self))badModel(@"Duplicate or already-owned index");[names addObject:i.name];}id c=[a copy]?:[@[] copy];for(NSFetchIndexDescription *i in _indexes)if(i->_indexEntity==self)i->_indexEntity=nil;[_indexes release];_indexes=c;for(NSFetchIndexDescription *i in _indexes)i->_indexEntity=self;}
- (NSDictionary *)userInfo {return _userInfo;}
- (void)setUserInfo:(NSDictionary *)v {canEdit(_model);id n=[v copy];[_userInfo release];_userInfo=n;}
- (NSString *)renamingIdentifier {return _renamingIdentifier;}
- (void)setRenamingIdentifier:(NSString *)v {canEdit(_model);id n=[v copy];[_renamingIdentifier release];_renamingIdentifier=n;}
- (NSString *)versionHashModifier {return _versionHashModifier;}
- (void)setVersionHashModifier:(NSString *)v {canEdit(_model);id n=[v copy];[_versionHashModifier release];_versionHashModifier=n;}
- (NSEntityDescription *)superentity {return _superentity;}
- (NSArray *)subentities {return _subentities;}
- (void)setSubentities:(NSArray *)a {canEdit(_model);for(NSEntityDescription *e in a)if(![e isKindOfClass:NSEntityDescription.class]||e==self||(e->_superentity&&e->_superentity!=self))badModel(@"Invalid subentity");for(NSEntityDescription *e=self;e;e=e->_superentity)if([a containsObject:e])badModel(@"Cyclic entity inheritance");id n=[a copy]?:[@[] copy];for(NSEntityDescription *e in _subentities)if(e->_superentity==self)e->_superentity=nil;[_subentities release];_subentities=n;for(NSEntityDescription *e in _subentities)e->_superentity=self;}
- (NSManagedObjectModel *)managedObjectModel {return _model;}
- (instancetype)initWithCoder:(NSCoder *)c {
    if((self=[self init])){
        [self setName:[c decodeObjectForKey:@"NSEntityName"]];NSString *cls=[c decodeObjectForKey:@"NSClassNameForEntity"];if(cls)[self setManagedObjectClassName:cls];
        _renamingIdentifier=[[c decodeObjectForKey:@"NSRenamingIdentifier"] copy];_versionHashModifier=[[c decodeObjectForKey:@"NSVersionHashModifier"] copy];_userInfo=[[c decodeObjectForKey:@"NSUserInfo"] copy];
        [self setProperties:arrayValues([c decodeObjectForKey:@"NSProperties"])];[self setIndexes:[c decodeObjectForKey:@"NSFetchIndexDescriptions"]];
        [self setSubentities:arrayValues([c decodeObjectForKey:@"NSSubentities"])];_superentity=[c decodeObjectForKey:@"NSSuperentity"];
        _model=[c decodeObjectForKey:@"NSManagedObjectModel"];
    }return self;
}
- (void)encodeWithCoder:(NSCoder *)c {[c encodeObject:_name forKey:@"NSEntityName"];[c encodeObject:_className forKey:@"NSClassNameForEntity"];[c encodeObject:_renamingIdentifier forKey:@"NSRenamingIdentifier"];[c encodeObject:_versionHashModifier forKey:@"NSVersionHashModifier"];[c encodeObject:_userInfo forKey:@"NSUserInfo"];[c encodeObject:self.propertiesByName forKey:@"NSProperties"];[c encodeObject:_indexes forKey:@"NSFetchIndexDescriptions"];[c encodeObject:_subentities forKey:@"NSSubentities"];[c encodeObject:_superentity forKey:@"NSSuperentity"];[c encodeObject:_model forKey:@"NSManagedObjectModel"];}
+ (NSEntityDescription *)entityForName:(NSString *)n inManagedObjectContext:(NSManagedObjectContext *)c {return [c.persistentStoreCoordinator.managedObjectModel.entitiesByName objectForKey:n];}
+ (NSManagedObject *)insertNewObjectForEntityForName:(NSString *)n inManagedObjectContext:(NSManagedObjectContext *)c {NSEntityDescription *e=[self entityForName:n inManagedObjectContext:c];Class cls=NSClassFromString(e.managedObjectClassName);if(!e||!cls||![cls isSubclassOfClass:NSManagedObject.class])badModel(@"Invalid entity or managed object class");return [[[cls alloc]initWithEntity:e insertIntoManagedObjectContext:c]autorelease];}
- (void)dealloc {for(NSPropertyDescription *p in _properties)if(p->_entity==self)p->_entity=nil;for(NSFetchIndexDescription *i in _indexes)if(i->_indexEntity==self)i->_indexEntity=nil;for(NSEntityDescription *e in _subentities)if(e->_superentity==self)e->_superentity=nil;[_name release];[_className release];[_properties release];[_indexes release];[_subentities release];[_userInfo release];[_renamingIdentifier release];[_versionHashModifier release];[super dealloc];}
@end

static void validateModel(NSManagedObjectModel *m) {
    for(NSEntityDescription *e in m.entities){
        NSMutableSet *visited=[NSMutableSet set];for(NSEntityDescription *s=e;s;s=s.superentity){if([visited containsObject:s])badModel(@"Cyclic model inheritance");[visited addObject:s];}
        for(NSRelationshipDescription *r in e.relationshipsByName.allValues){if(!r.destinationEntity||r.destinationEntity.managedObjectModel!=m||r.deleteRule>3||(r.maxCount&&r.minCount>r.maxCount))badModel(@"Invalid model relationship destination/cardinality");if(r.inverseRelationship&&(r.inverseRelationship.destinationEntity!=e||r.inverseRelationship.entity!=r.destinationEntity||r.inverseRelationship.inverseRelationship!=r))badModel(@"Invalid model inverse relationship");}
        for(NSFetchIndexDescription *i in e.indexes)for(NSFetchIndexElementDescription *el in i.elements){NSPropertyDescription *p=[e.propertiesByName objectForKey:el.propertyName];if(!p)badModel(@"Index property is absent from entity");[p retain];[el->_property release];el->_property=p;}
    }
    for(NSFetchRequest *r in m->_templates.allValues){if(!r.entity&&r.entityName)r.entity=[m.entitiesByName objectForKey:r.entityName];if(r.entity.managedObjectModel!=m)badModel(@"Fetch template entity is not in model");}
}
@implementation NSManagedObjectModel
- (instancetype)init {if((self=[super init])){_entities=[@[] copy];_templates=[NSMutableDictionary new];_versionIdentifiers=[NSSet new];}return self;}
- (NSArray *)entities {return _entities;}
- (void)setEntities:(NSArray *)a {canEdit(self);NSMutableSet *names=[NSMutableSet set];for(NSEntityDescription *e in a){if(![e isKindOfClass:NSEntityDescription.class])badModel(@"Invalid model entity");requireName(e.name);if([names containsObject:e.name]||(e->_model&&e->_model!=self))badModel(@"Duplicate or already-owned entity");[names addObject:e.name];}id n=[a copy]?:[@[] copy];for(NSEntityDescription *e in _entities)if(e->_model==self)e->_model=nil;[_entities release];_entities=n;for(NSEntityDescription *e in _entities)e->_model=self;}
- (NSDictionary *)entitiesByName {NSMutableDictionary *d=[NSMutableDictionary dictionary];for(NSEntityDescription *e in _entities)[d setObject:e forKey:e.name];return d;}
- (NSSet *)versionIdentifiers {return _versionIdentifiers;}
- (void)setVersionIdentifiers:(NSSet *)v {canEdit(self);if(v&&![v isKindOfClass:NSSet.class])badModel(@"Invalid model version identifiers");id n=[v copy]?:[NSSet new];[_versionIdentifiers release];_versionIdentifiers=n;}
- (NSDictionary *)fetchRequestTemplatesByName {return [[_templates copy] autorelease];}
- (void)setFetchRequestTemplate:(NSFetchRequest *)r forName:(NSString *)n {canEdit(self);requireName(n);if(r&&![r isKindOfClass:NSFetchRequest.class])badModel(@"Invalid fetch request template");if(r)[_templates setObject:r forKey:n];else [_templates removeObjectForKey:n];}
- (NSFetchRequest *)fetchRequestTemplateForName:(NSString *)n {return [_templates objectForKey:n];}
- (NSFetchRequest *)fetchRequestFromTemplateWithName:(NSString *)n substitutionVariables:(NSDictionary *)v {NSFetchRequest *t=[self fetchRequestTemplateForName:n];if(!t)return nil;NSFetchRequest *r=[[t copy] autorelease];if(r.predicate)r.predicate=[r.predicate predicateWithSubstitutionVariables:v];return r;}
- (instancetype)initWithCoder:(NSCoder *)c {if((self=[self init])){if([c isKindOfClass:NSKeyedUnarchiver.class])registerModelAliases((id)c);[self setEntities:arrayValues([c decodeObjectForKey:@"NSEntities"])];[self setVersionIdentifiers:[c decodeObjectForKey:@"NSVersionIdentifiers"]];NSDictionary *ts=[c decodeObjectForKey:@"NSFetchRequestTemplates"];if(ts&&! [ts isKindOfClass:NSDictionary.class])badModel(@"Invalid fetch templates");for(NSString *n in ts)[self setFetchRequestTemplate:[ts objectForKey:n] forName:n];validateModel(self);}return self;}
- (void)encodeWithCoder:(NSCoder *)c {[c encodeObject:self.entitiesByName forKey:@"NSEntities"];[c encodeObject:_versionIdentifiers forKey:@"NSVersionIdentifiers"];[c encodeObject:_templates forKey:@"NSFetchRequestTemplates"];}
- (instancetype)initWithContentsOfURL:(NSURL *)url {
    if(!url.isFileURL){[self release];return nil;}NSString *path=url.path;BOOL directory=NO;
    if(![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&directory]){[self release];return nil;}
    if(directory){NSDictionary *info=[NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"VersionInfo.plist"]];NSString *version=[info objectForKey:@"NSManagedObjectModel_CurrentVersionName"];if(![version isKindOfClass:NSString.class]||[version rangeOfString:@"/"].location!=NSNotFound){[self release];return nil;}path=[path stringByAppendingPathComponent:version];if(![path.pathExtension isEqualToString:@"mom"])path=[path stringByAppendingPathExtension:@"mom"];}
    NSData *data=[NSData dataWithContentsOfFile:path];NSManagedObjectModel *model=data?[decodeModel(data) retain]:nil;[self release];return model;
}
- (id)copyWithZone:(NSZone *)z {(void)z;NSData *data=[NSKeyedArchiver archivedDataWithRootObject:self];return [decodeModel(data) retain];}
+ (NSManagedObjectModel *)modelByMergingModels:(NSArray *)models {
    if(!models.count)return nil;NSManagedObjectModel *m=[[[self alloc]init]autorelease];NSMutableArray *entities=[NSMutableArray array];NSMutableSet *versions=[NSMutableSet set];
    for(NSManagedObjectModel *input in models){if(![input isKindOfClass:NSManagedObjectModel.class])badModel(@"Invalid merge model");NSManagedObjectModel *copy=[[input copy]autorelease];if(!copy)return nil;for(NSEntityDescription *e in copy.entities){e->_model=nil;[entities addObject:e];}for(id v in copy.versionIdentifiers)[versions addObject:v];for(NSString *n in copy->_templates){if([m->_templates objectForKey:n])badModel(@"Duplicate fetch template in merged models");[m->_templates setObject:[copy->_templates objectForKey:n]forKey:n];}}
    [m setEntities:entities];[m setVersionIdentifiers:versions];validateModel(m);return m;
}
+ (NSManagedObjectModel *)mergedModelFromBundles:(NSArray *)bundles {
    NSMutableArray *models=[NSMutableArray array];NSMutableSet *paths=[NSMutableSet set];
    for(NSBundle *bundle in bundles?:@[[NSBundle mainBundle]]){
        for(NSString *path in [bundle pathsForResourcesOfType:@"momd" inDirectory:nil]){NSManagedObjectModel *m=[[[self alloc]initWithContentsOfURL:[NSURL fileURLWithPath:path]]autorelease];if(!m)return nil;[models addObject:m];[paths addObject:path];}
        for(NSString *path in [bundle pathsForResourcesOfType:@"mom" inDirectory:nil]){if([path rangeOfString:@".momd/"].location!=NSNotFound||[paths containsObject:path])continue;NSManagedObjectModel *m=[[[self alloc]initWithContentsOfURL:[NSURL fileURLWithPath:path]]autorelease];if(!m)return nil;[models addObject:m];[paths addObject:path];}
    }return [self modelByMergingModels:models];
}
- (void)dealloc {for(NSEntityDescription *e in _entities)if(e->_model==self)e->_model=nil;[_entities release];[_templates release];[_versionIdentifiers release];[super dealloc];}
@end
@implementation NSFetchRequest
+ (instancetype)fetchRequestWithEntityName:(NSString *)n {return [[[self alloc]initWithEntityName:n]autorelease];}
- (instancetype)init {if((self=[super init])){self.requestType=NSFetchRequestType;_returnsObjectsAsFaults=YES;_prefetch=[@[] retain];}return self;}
- (instancetype)initWithEntityName:(NSString *)n {if((self=[self init])){requireName(n);_entityName=[n copy];}return self;}
- (NSString *)entityName {return _entity?_entity.name:_entityName;}
- (NSEntityDescription *)entity {return _entity;}
- (void)setEntity:(NSEntityDescription *)e {[e retain];[_entity release];_entity=e;}
- (NSPredicate *)predicate {return _predicate;}
- (void)setPredicate:(NSPredicate *)p {[p retain];[_predicate release];_predicate=p;}
- (NSArray *)sortDescriptors {return _sort;}
- (void)setSortDescriptors:(NSArray *)a {id n=[a copy];[_sort release];_sort=n;}
- (NSUInteger)fetchLimit {return _limit;}
- (void)setFetchLimit:(NSUInteger)n {_limit=n;}
- (NSUInteger)fetchOffset {return _offset;}
- (void)setFetchOffset:(NSUInteger)n {_offset=n;}
- (NSUInteger)fetchBatchSize {return _batchSize;}
- (void)setFetchBatchSize:(NSUInteger)n {_batchSize=n;}
- (NSArray *)relationshipKeyPathsForPrefetching {return _prefetch;}
- (void)setRelationshipKeyPathsForPrefetching:(NSArray *)paths {
    if(paths && ![paths isKindOfClass:NSArray.class])badModel(@"Prefetch relationship key paths require an array");
    for(id path in paths)if(![path isKindOfClass:NSString.class]||![path length])badModel(@"Prefetch relationship key paths require nonempty strings");
    NSArray *copy=[paths copy];[_prefetch release];_prefetch=copy;
}
- (BOOL)returnsObjectsAsFaults {return _returnsObjectsAsFaults;}
- (void)setReturnsObjectsAsFaults:(BOOL)value {_returnsObjectsAsFaults=value;}
- (NSUInteger)resultType {return _resultType;}
- (void)setResultType:(NSUInteger)n {_resultType=n;}
- (instancetype)initWithCoder:(NSCoder *)c {if((self=[self init])){_entityName=[[c decodeObjectForKey:@"NSEntityName"]copy];_entity=[[c decodeObjectForKey:@"NSEntity"]retain];_predicate=[[c decodeObjectForKey:@"NSPredicate"]retain];_sort=[[c decodeObjectForKey:@"NSSortDescriptors"]copy];_limit=[c decodeIntegerForKey:@"NSFetchLimit"];_offset=[c decodeIntegerForKey:@"NSFetchOffset"];_batchSize=[c decodeIntegerForKey:@"NSBatchSize"];_resultType=[c decodeIntegerForKey:@"NSResultType"];if([c containsValueForKey:@"NSRelationshipKeyPathsForPrefetching"])self.relationshipKeyPathsForPrefetching=[c decodeObjectForKey:@"NSRelationshipKeyPathsForPrefetching"];if([c containsValueForKey:@"NSReturnsObjectsAsFaults"])_returnsObjectsAsFaults=[c decodeBoolForKey:@"NSReturnsObjectsAsFaults"];}return self;}
- (void)encodeWithCoder:(NSCoder *)c {[c encodeObject:_entityName forKey:@"NSEntityName"];[c encodeObject:_entity forKey:@"NSEntity"];[c encodeObject:_predicate forKey:@"NSPredicate"];[c encodeObject:_sort forKey:@"NSSortDescriptors"];[c encodeInteger:_limit forKey:@"NSFetchLimit"];[c encodeInteger:_offset forKey:@"NSFetchOffset"];[c encodeInteger:_batchSize forKey:@"NSBatchSize"];[c encodeInteger:_resultType forKey:@"NSResultType"];[c encodeBool:_returnsObjectsAsFaults forKey:@"NSReturnsObjectsAsFaults"];[c encodeObject:_prefetch forKey:@"NSRelationshipKeyPathsForPrefetching"];}
- (id)copyWithZone:(NSZone *)z {(void)z;NSFetchRequest *r=[[NSFetchRequest alloc]init];r->_entityName=[_entityName copy];r.entity=_entity;r.predicate=_predicate;r.sortDescriptors=_sort;r.fetchLimit=_limit;r.fetchOffset=_offset;r.fetchBatchSize=_batchSize;r.returnsObjectsAsFaults=_returnsObjectsAsFaults;r.relationshipKeyPathsForPrefetching=_prefetch;r.resultType=_resultType;r.affectedStores=self.affectedStores;return r;}
- (void)dealloc {[_entityName release];[_entity release];[_predicate release];[_sort release];[_prefetch release];[super dealloc];}
@end
