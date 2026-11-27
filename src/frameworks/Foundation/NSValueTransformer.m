/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/NSData.h>
#import <Foundation/NSDate.h>
#import <Foundation/NSDictionary.h>
#import <Foundation/NSKeyValueCoding.h>
#import <Foundation/NSKeyedArchiver.h>
#import <Foundation/NSNumber.h>
#import <Foundation/NSNull.h>
#import <Foundation/NSSet.h>
#import <Foundation/NSURL.h>
#import <Foundation/NSUUID.h>
#import <Foundation/NSValueTransformer.h>
NSValueTransformerName const NSNegateBooleanTransformerName = @"NSNegateBoolean",
                             NSIsNilTransformerName = @"NSIsNil",
                             NSIsNotNilTransformerName = @"NSIsNotNil",
                             NSSecureUnarchiveFromDataTransformerName = @"NSSecureUnarchiveFromData";
@interface MineNegation : NSValueTransformer
@end
@interface MineIsNil : NSValueTransformer
@end
@interface MineIsNotNil : NSValueTransformer
@end
static NSMutableDictionary *registry;
@implementation NSValueTransformer
+ (void)initialize {
    if (self == [NSValueTransformer class]) {
        registry = [NSMutableDictionary new];
        registry[NSNegateBooleanTransformerName] = [[MineNegation new] autorelease];
        registry[NSIsNilTransformerName] = [[MineIsNil new] autorelease];
        registry[NSIsNotNilTransformerName] = [[MineIsNotNil new] autorelease];
        registry[NSSecureUnarchiveFromDataTransformerName] =
            [[NSSecureUnarchiveFromDataTransformer new] autorelease];
    }
}
+ (void)setValueTransformer:(NSValueTransformer *)transformer forName:(NSString *)name {
    if (!name)
        mineRaise(NSInvalidArgumentException, @"Missing transformer name");
    @synchronized(registry) {
        registry[name] = transformer;
    }
}
+ (NSValueTransformer *)valueTransformerForName:(NSString *)name {
    if (!name)
        return nil;
    @synchronized(registry) {
        NSValueTransformer *transformer = registry[name];
        if (!transformer) {
            Class cls = NSClassFromString(name);
            if (cls && [cls isSubclassOfClass:[NSValueTransformer class]]) {
                transformer = [[[cls alloc] init] autorelease];
                registry[name] = transformer;
            }
        }
        return [[transformer retain] autorelease];
    }
}
+ (NSArray *)valueTransformerNames {
    @synchronized(registry) {
        return registry.allKeys;
    }
}
+ (Class)transformedValueClass {
    return [NSObject class];
}
+ (BOOL)allowsReverseTransformation {
    return YES;
}
- (id)transformedValue:(id)value {
    return value;
}
- (id)reverseTransformedValue:(id)value {
    if (![[self class] allowsReverseTransformation])
        mineRaise(NSInternalInconsistencyException, @"Transformer has no inverse");
    return [self transformedValue:value];
}
@end
@implementation NSSecureUnarchiveFromDataTransformer
+ (Class)transformedValueClass { return Nil; }
+ (NSArray<Class> *)allowedTopLevelClasses {
    Class type = self.transformedValueClass;
    return type ? @[type] : @[NSArray.class, NSDictionary.class, NSSet.class, NSString.class,
        NSNumber.class, NSDate.class, NSData.class, NSURL.class, NSUUID.class, NSNull.class];
}
- (id)transformedValue:(id)value {
    if (!value) return nil;
    if (![value isKindOfClass:NSData.class])
        mineRaise(NSInvalidArgumentException, @"Expected keyed archive data");
    return [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithArray:[[self class] allowedTopLevelClasses]]
                                              fromData:value error:NULL];
}
- (id)reverseTransformedValue:(id)value {
    if (!value) return nil;
    if (![[self class] allowsReverseTransformation])
        mineRaise(NSInternalInconsistencyException, @"Transformer has no inverse");
    for (Class type in [[self class] allowedTopLevelClasses]) {
        if ([value isKindOfClass:type])
            return [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:NULL];
    }
    mineRaise(NSInvalidArgumentException, @"Value is outside the transformer's allowed top-level classes");
    return nil;
}
@end
@implementation MineNegation
+ (Class)transformedValueClass {
    return [NSNumber class];
}
- (id)transformedValue:(id)v {
    return [NSNumber numberWithBool:![v boolValue]];
}
@end
@implementation MineIsNil
+ (Class)transformedValueClass {
    return [NSNumber class];
}
+ (BOOL)allowsReverseTransformation {
    return NO;
}
- (id)transformedValue:(id)v {
    return [NSNumber numberWithBool:v == nil];
}
@end
@implementation MineIsNotNil
+ (Class)transformedValueClass {
    return [NSNumber class];
}
+ (BOOL)allowsReverseTransformation {
    return NO;
}
- (id)transformedValue:(id)v {
    return [NSNumber numberWithBool:v != nil];
}
@end
