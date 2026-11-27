/* SPDX-License-Identifier: MIT -- typed managed accessors over real KVC/storage/KVO.
 * Block IMPs capture the schema key once; the ordinary runtime dispatch path does
 * not allocate NSInvocation objects or parse selectors on each property access.
 */
#import "CoreDataStorePrivate.h"
#import "CoreDataAccessors.h"
#import <objc/runtime.h>
#include <string.h>
#include <stdlib.h>
static char managedKeysKey,installedEntitiesKey,entityClassesKey,copyAttributeKeysKey;
static unsigned long long managedClassSequence;
static NSMutableSet *generatedImplementations;
static void invalid(NSString *reason) {@throw[NSException exceptionWithName:NSInvalidArgumentException reason:reason userInfo:nil];}
static void checkKey(NSManagedObject *object,NSString *key) {
    if(!object.entity.propertiesByName[key])
        @throw[NSException exceptionWithName:NSUndefinedKeyException reason:@"Managed accessor is not defined by this object's entity" userInfo:@{NSUnknownUserInfoKey:key}];
}
static id readValue(NSManagedObject *object,NSString *key,BOOL primitive) {checkKey(object,key);return primitive?[object primitiveValueForKey:key]:[object valueForKey:key];}
static void writeValue(NSManagedObject *object,NSString *key,id value,BOOL primitive) {checkKey(object,key);if(primitive)[object setPrimitiveValue:value forKey:key];else[object setValue:value forKey:key];}
static IMP makeGetter(NSString *key,char type,BOOL primitive) {
#define GET(TYPE,ENCODING,CONVERSION) case ENCODING:return imp_implementationWithBlock(^TYPE(NSManagedObject *object){return[readValue(object,key,primitive) CONVERSION];});
    switch(type) {
    case '@':return imp_implementationWithBlock(^id(NSManagedObject *object){return readValue(object,key,primitive);});
    GET(signed char,'c',charValue) GET(unsigned char,'C',unsignedCharValue)
    GET(short,'s',shortValue) GET(unsigned short,'S',unsignedShortValue)
    GET(int,'i',intValue) GET(unsigned int,'I',unsignedIntValue)
    GET(long,'l',longValue) GET(unsigned long,'L',unsignedLongValue)
    GET(long long,'q',longLongValue) GET(unsigned long long,'Q',unsignedLongLongValue)
    GET(float,'f',floatValue) GET(double,'d',doubleValue) GET(BOOL,'B',boolValue)
    default:invalid(@"Managed property getter has an unsupported Objective-C type");return NULL;
    }
#undef GET
}
static IMP makeSetter(NSString *key,char type,BOOL primitive) {
#define SET(TYPE,ENCODING,CONSTRUCTOR) case ENCODING:return imp_implementationWithBlock(^(NSManagedObject *object,TYPE value){writeValue(object,key,[NSNumber CONSTRUCTOR:value],primitive);});
    switch(type) {
    case '@':return imp_implementationWithBlock(^(NSManagedObject *object,id value){writeValue(object,key,value,primitive);});
    SET(signed char,'c',numberWithChar) SET(unsigned char,'C',numberWithUnsignedChar)
    SET(short,'s',numberWithShort) SET(unsigned short,'S',numberWithUnsignedShort)
    SET(int,'i',numberWithInt) SET(unsigned int,'I',numberWithUnsignedInt)
    SET(long,'l',numberWithLong) SET(unsigned long,'L',numberWithUnsignedLong)
    SET(long long,'q',numberWithLongLong) SET(unsigned long long,'Q',numberWithUnsignedLongLong)
    SET(float,'f',numberWithFloat) SET(double,'d',numberWithDouble) SET(BOOL,'B',numberWithBool)
    default:invalid(@"Managed property setter has an unsupported Objective-C type");return NULL;
    }
#undef SET
}
static NSNumber *implementationKey(IMP imp) {return[NSNumber numberWithUnsignedLongLong:(unsigned long long)(uintptr_t)imp];}
static BOOL needsMethod(Class cls,SEL selector,const char *types) {
    Method method=class_getInstanceMethod(cls,selector);
    if(!method)return YES;
    return[generatedImplementations containsObject:implementationKey(method_getImplementation(method))]&&strcmp(method_getTypeEncoding(method),types);
}
static void install(Class cls,SEL selector,IMP imp,const char *types) {
    if(!imp)invalid(@"Managed accessor block allocation failed");
    if(class_addMethod(cls,selector,imp,types))[generatedImplementations addObject:implementationKey(imp)];
    else imp_removeBlock(imp);
}
static NSString *capitalizedKey(NSString *key) {return[[key substringToIndex:1].uppercaseString stringByAppendingString:[key substringFromIndex:1]];}
BOOL MineCDAttributeUsesCopy(NSManagedObject *object,NSString *key) {
    /* Cache ownership with the generated class. KVO may add a subclass above
     * it; walking to that cache avoids property parsing on every assignment. */
    for(Class cls=object_getClass(object);cls&&cls!=NSObject.class;cls=class_getSuperclass(cls)){
        NSSet *keys=objc_getAssociatedObject(cls,&copyAttributeKeysKey);
        if(keys)return[keys containsObject:key];
    }
    return NO;
}
void MineCDInstallAccessors(NSManagedObject *object,NSEntityDescription *entity) {
    Class base=[object class];
    @synchronized(NSManagedObject.class) {
        NSString *className=NSStringFromClass(base);
        NSMutableDictionary *classes=objc_getAssociatedObject(entity,&entityClassesKey);
        Class cls=(Class)classes[className];
        if(!cls) {
            NSString *name=[NSString stringWithFormat:@"MineManaged_%llu_%@",++managedClassSequence,className];
            cls=objc_allocateClassPair(base,name.UTF8String,0);
            if(!cls)invalid(@"Unable to allocate a managed accessor class");
            IMP apparent=imp_implementationWithBlock(^Class(id receiver){(void)receiver;return base;});
            if(!apparent||!class_addMethod(cls,@selector(class),apparent,"#@:"))invalid(@"Unable to preserve the managed object's public class");
            objc_registerClassPair(cls);
            if(!classes){classes=[NSMutableDictionary dictionary];objc_setAssociatedObject(entity,&entityClassesKey,classes,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
            classes[className]=cls;
        }
        NSMutableSet *done=objc_getAssociatedObject(entity,&installedEntitiesKey);
        if(entity->_model&&entity->_model->_used&&[done containsObject:className]){object_setClass(object,cls);return;}
        if(!generatedImplementations)generatedImplementations=[NSMutableSet new];
        NSMutableSet *keys=[NSMutableSet setWithSet:objc_getAssociatedObject(cls,&managedKeysKey)?:[NSSet set]];
        NSMutableSet *copyAttributes=[NSMutableSet set];
        for(NSPropertyDescription *description in entity.propertiesByName.allValues) {
            NSString *key=[[description.name copy]autorelease];[keys addObject:key];
            objc_property_t property=class_getProperty(cls,key.UTF8String);
            char *encoding=property?property_copyAttributeValue(property,"T"):NULL;
            char type=encoding?encoding[0]:'@';
            if(!strchr("@cCsSiIlLqQfdB",type)){free(encoding);invalid(@"Managed property has an unsupported Objective-C ABI type");}
            char *customGetter=property?property_copyAttributeValue(property,"G"):NULL;
            char *customSetter=property?property_copyAttributeValue(property,"S"):NULL;
            char *readonly=property?property_copyAttributeValue(property,"R"):NULL;
            char *copy=property?property_copyAttributeValue(property,"C"):NULL;
            if(copy&&type=='@'&&[description isKindOfClass:NSAttributeDescription.class])[copyAttributes addObject:key];
            SEL getter=sel_registerName(customGetter?:key.UTF8String);
            NSString *setterName=customSetter?[NSString stringWithUTF8String:customSetter]:[NSString stringWithFormat:@"set%@:",capitalizedKey(key)];
            SEL setter=NSSelectorFromString(setterName);char getterTypes[]={type,'@',':',0},setterTypes[]={'v','@',':',type,0};
            if(needsMethod(cls,getter,getterTypes))install(cls,getter,makeGetter(key,type,NO),getterTypes);
            if(!readonly&&needsMethod(cls,setter,setterTypes))install(cls,setter,makeSetter(key,type,NO),setterTypes);
            NSString *capital=capitalizedKey(key);
            SEL primitiveGetter=NSSelectorFromString([@"primitive" stringByAppendingString:capital]);
            SEL primitiveSetter=NSSelectorFromString([NSString stringWithFormat:@"setPrimitive%@:",capital]);
            if(needsMethod(cls,primitiveGetter,getterTypes))install(cls,primitiveGetter,makeGetter(key,type,YES),getterTypes);
            if(needsMethod(cls,primitiveSetter,setterTypes))install(cls,primitiveSetter,makeSetter(key,type,YES),setterTypes);
            free(encoding);free(customGetter);free(customSetter);free(readonly);free(copy);
            if([description isKindOfClass:NSRelationshipDescription.class]&&[(NSRelationshipDescription *)description isToMany]&&![(NSRelationshipDescription *)description isOrdered]) {
                NSString *capital=capitalizedKey(key);SEL add=NSSelectorFromString([NSString stringWithFormat:@"add%@Object:",capital]),remove=NSSelectorFromString([NSString stringWithFormat:@"remove%@Object:",capital]);
                SEL addMany=NSSelectorFromString([NSString stringWithFormat:@"add%@:",capital]),removeMany=NSSelectorFromString([NSString stringWithFormat:@"remove%@:",capital]);
                if(needsMethod(cls,add,"v@:@"))install(cls,add,imp_implementationWithBlock(^(NSManagedObject *o,id value){checkKey(o,key);[[o mutableSetValueForKey:key]addObject:value];}),"v@:@");
                if(needsMethod(cls,remove,"v@:@"))install(cls,remove,imp_implementationWithBlock(^(NSManagedObject *o,id value){checkKey(o,key);[[o mutableSetValueForKey:key]removeObject:value];}),"v@:@");
                if(needsMethod(cls,addMany,"v@:@"))install(cls,addMany,imp_implementationWithBlock(^(NSManagedObject *o,NSSet *value){checkKey(o,key);[[o mutableSetValueForKey:key]unionSet:value];}),"v@:@");
                if(needsMethod(cls,removeMany,"v@:@"))install(cls,removeMany,imp_implementationWithBlock(^(NSManagedObject *o,NSSet *value){checkKey(o,key);[[o mutableSetValueForKey:key]minusSet:value];}),"v@:@");
            }
            if([description isKindOfClass:NSRelationshipDescription.class]&&[(NSRelationshipDescription *)description isToMany]&&[(NSRelationshipDescription *)description isOrdered]) {
                NSString *capital=capitalizedKey(key);
                SEL insert=NSSelectorFromString([NSString stringWithFormat:@"insertObject:in%@AtIndex:",capital]);
                SEL removeAt=NSSelectorFromString([NSString stringWithFormat:@"removeObjectFrom%@AtIndex:",capital]);
                SEL replace=NSSelectorFromString([NSString stringWithFormat:@"replaceObjectIn%@AtIndex:withObject:",capital]);
                char indexCode=@encode(NSUInteger)[0];
                char insertTypes[]={'v','@',':','@',indexCode,0},removeTypes[]={'v','@',':',indexCode,0},replaceTypes[]={'v','@',':',indexCode,'@',0};
                if(needsMethod(cls,insert,insertTypes))install(cls,insert,imp_implementationWithBlock(^(NSManagedObject *o,id value,NSUInteger index){checkKey(o,key);[[o mutableOrderedSetValueForKey:key] insertObject:value atIndex:index];}),insertTypes);
                if(needsMethod(cls,removeAt,removeTypes))install(cls,removeAt,imp_implementationWithBlock(^(NSManagedObject *o,NSUInteger index){checkKey(o,key);[[o mutableOrderedSetValueForKey:key] removeObjectAtIndex:index];}),removeTypes);
                if(needsMethod(cls,replace,replaceTypes))install(cls,replace,imp_implementationWithBlock(^(NSManagedObject *o,NSUInteger index,id value){checkKey(o,key);[[o mutableOrderedSetValueForKey:key] replaceObjectAtIndex:index withObject:value];}),replaceTypes);
            }
        }
        objc_setAssociatedObject(cls,&managedKeysKey,[NSSet setWithSet:keys],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(cls,&copyAttributeKeysKey,[NSSet setWithSet:copyAttributes],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if(entity->_model&&entity->_model->_used){if(!done){done=[NSMutableSet set];objc_setAssociatedObject(entity,&installedEntitiesKey,done,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}[done addObject:className];}
        object_setClass(object,cls);
    }
}
@implementation NSManagedObject (MineDynamicAccessorObservation)
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key {
    @synchronized(NSManagedObject.class) {for(Class cls=self;cls&&cls!=NSObject.class;cls=class_getSuperclass(cls))if([objc_getAssociatedObject(cls,&managedKeysKey)containsObject:key])return NO;}
    return[super automaticallyNotifiesObserversForKey:key];
}
@end
