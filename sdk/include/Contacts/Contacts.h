/* SPDX-License-Identifier: MIT -- Contacts public interface. */
#pragma once
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSErrorDomain const CNErrorDomain;
FOUNDATION_EXPORT NSString *const CNContactIdentifierKey;
FOUNDATION_EXPORT NSString *const CNContactGivenNameKey;
FOUNDATION_EXPORT NSString *const CNContactFamilyNameKey;
FOUNDATION_EXPORT NSString *const CNContactOrganizationNameKey;
FOUNDATION_EXPORT NSString *const CNContactEmailAddressesKey;
FOUNDATION_EXPORT NSString *const CNContactPhoneNumbersKey;

typedef NS_ENUM(NSInteger, CNEntityType) { CNEntityTypeContacts = 0 };
typedef NS_ENUM(NSInteger, CNAuthorizationStatus) {
    CNAuthorizationStatusNotDetermined = 0, CNAuthorizationStatusRestricted = 1,
    CNAuthorizationStatusDenied = 2, CNAuthorizationStatusAuthorized = 3,
};
typedef NS_ENUM(NSInteger, CNContactType) { CNContactTypePerson = 0, CNContactTypeOrganization = 1 };

@interface CNLabeledValue : NSObject <NSCopying>
@property(readonly, copy) NSString *identifier;
@property(readonly, copy) NSString *label;
@property(readonly, copy) id value;
+ (instancetype)labeledValueWithLabel:(NSString *)label value:(id)value;
- (instancetype)initWithLabel:(NSString *)label value:(id)value;
@end

@interface CNPhoneNumber : NSObject <NSCopying>
@property(readonly, copy) NSString *stringValue;
+ (instancetype)phoneNumberWithStringValue:(NSString *)stringValue;
- (instancetype)initWithStringValue:(NSString *)stringValue;
@end

@interface CNContact : NSObject <NSCopying, NSMutableCopying>
@property(readonly, copy) NSString *identifier;
@property(readonly) CNContactType contactType;
@property(readonly, copy) NSString *givenName;
@property(readonly, copy) NSString *familyName;
@property(readonly, copy) NSString *organizationName;
@property(readonly, copy) NSArray<CNLabeledValue *> *emailAddresses;
@property(readonly, copy) NSArray<CNLabeledValue *> *phoneNumbers;
+ (NSPredicate *)predicateForContactsMatchingName:(NSString *)name;
+ (NSPredicate *)predicateForContactsWithIdentifiers:(NSArray<NSString *> *)identifiers;
@end

@interface CNMutableContact : CNContact
@property(nonatomic) CNContactType contactType;
@property(nonatomic, copy) NSString *givenName;
@property(nonatomic, copy) NSString *familyName;
@property(nonatomic, copy) NSString *organizationName;
@property(nonatomic, copy) NSArray<CNLabeledValue *> *emailAddresses;
@property(nonatomic, copy) NSArray<CNLabeledValue *> *phoneNumbers;
@end

@interface CNContactFetchRequest : NSObject
@property(nonatomic, copy) NSPredicate *predicate;
@property(nonatomic, copy) NSArray *keysToFetch;
- (instancetype)initWithKeysToFetch:(NSArray *)keysToFetch;
@end

@interface CNSaveRequest : NSObject
- (void)addContact:(CNMutableContact *)contact toContainerWithIdentifier:(NSString *)identifier;
- (void)updateContact:(CNMutableContact *)contact;
- (void)deleteContact:(CNMutableContact *)contact;
@end

@interface CNContactStore : NSObject
+ (CNAuthorizationStatus)authorizationStatusForEntityType:(CNEntityType)entityType;
- (void)requestAccessForEntityType:(CNEntityType)entityType completionHandler:(void (^)(BOOL granted, NSError *error))completionHandler;
- (NSArray<CNContact *> *)unifiedContactsMatchingPredicate:(NSPredicate *)predicate keysToFetch:(NSArray *)keys error:(NSError **)error;
- (CNContact *)unifiedContactWithIdentifier:(NSString *)identifier keysToFetch:(NSArray *)keys error:(NSError **)error;
- (BOOL)enumerateContactsWithFetchRequest:(CNContactFetchRequest *)fetchRequest error:(NSError **)error usingBlock:(void (^)(CNContact *contact, BOOL *stop))block;
- (BOOL)executeSaveRequest:(CNSaveRequest *)saveRequest error:(NSError **)error;
@end
