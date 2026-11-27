/* SPDX-License-Identifier: MIT */
#pragma once
#import <Foundation/NSArray.h>
#import <Foundation/NSString.h>
typedef NSString *NSValueTransformerName;
FOUNDATION_EXPORT NSValueTransformerName const NSNegateBooleanTransformerName,
    NSIsNilTransformerName, NSIsNotNilTransformerName, NSSecureUnarchiveFromDataTransformerName;
@interface NSValueTransformer : NSObject
+ (void)setValueTransformer:(NSValueTransformer *)transformer forName:(NSValueTransformerName)name;
+ (NSValueTransformer *)valueTransformerForName:(NSValueTransformerName)name;
+ (NSArray<NSValueTransformerName> *)valueTransformerNames;
+ (Class)transformedValueClass;
+ (BOOL)allowsReverseTransformation;
- (id)transformedValue:(id)value;
- (id)reverseTransformedValue:(id)value;
@end
@interface NSSecureUnarchiveFromDataTransformer : NSValueTransformer
@property(class,readonly,copy) NSArray<Class> *allowedTopLevelClasses;
@end
