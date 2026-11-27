/* SPDX-License-Identifier: MIT -- shared genuine CoreData metadata state. */
#import <CoreData/CoreData.h>
@interface NSPropertyDescription () {@public NSString *_name,*_renamingIdentifier,*_versionHashModifier;BOOL _optional,_transient,_indexed;NSEntityDescription *_entity;NSDictionary *_userInfo;NSArray *_validationPredicates,*_validationWarnings;}
@end
@interface NSAttributeDescription () {@public NSAttributeType _type;id _defaultValue;NSString *_attributeClassName,*_transformerName;}
@end
@interface NSRelationshipDescription () {@public __weak NSEntityDescription *_destination;__weak NSRelationshipDescription *_inverse;NSUInteger _minCount,_maxCount;NSDeleteRule _deleteRule;BOOL _ordered;}
@end
@interface NSFetchIndexElementDescription () {@public NSPropertyDescription *_property;NSString *_propertyName;NSFetchIndexElementType _collationType;BOOL _ascending;NSFetchIndexDescription *_index;}
@end
@interface NSFetchIndexDescription () {@public NSString *_indexName;NSArray *_elements;NSPredicate *_partial;NSEntityDescription *_indexEntity;}
@end
@interface NSEntityDescription () {@public NSString *_name,*_className,*_renamingIdentifier,*_versionHashModifier;NSArray *_properties,*_indexes,*_subentities;NSDictionary *_userInfo;NSEntityDescription *_superentity;NSManagedObjectModel *_model;}
@end
@interface NSManagedObjectModel () {@public NSArray *_entities;BOOL _used;NSSet *_versionIdentifiers;NSMutableDictionary *_templates;}
@end
@interface NSFetchRequest () {@public NSString *_entityName;NSEntityDescription *_entity;NSPredicate *_predicate;NSArray *_sort,*_prefetch;NSUInteger _limit,_offset,_batchSize,_resultType;BOOL _returnsObjectsAsFaults;}
@end
