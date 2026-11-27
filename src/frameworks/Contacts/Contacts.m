/* SPDX-License-Identifier: MIT -- Contacts backed by persistent SQLite3 database. */
#import <Contacts/Contacts.h>
#include <dispatch/dispatch.h>
#include <sqlite3.h>
#include <stdlib.h>

NSErrorDomain const CNErrorDomain = @"CNErrorDomain";
NSString *const CNContactIdentifierKey = @"identifier";
NSString *const CNContactGivenNameKey = @"givenName";
NSString *const CNContactFamilyNameKey = @"familyName";
NSString *const CNContactOrganizationNameKey = @"organizationName";
NSString *const CNContactEmailAddressesKey = @"emailAddresses";
NSString *const CNContactPhoneNumbersKey = @"phoneNumbers";

static NSString *contactsDatabasePath(void) {
    const char *state = getenv("XDG_STATE_HOME");
    NSString *dir = nil;
    if (state && *state) {
        dir = [[NSString stringWithUTF8String:state] stringByAppendingPathComponent:@"mine"];
    } else {
        dir = [NSHomeDirectory() stringByAppendingPathComponent:@".local/state/mine"];
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    return [dir stringByAppendingPathComponent:@"contacts.sqlite"];
}

static NSString *colStr(sqlite3_stmt *st, int col) {
    const unsigned char *t = sqlite3_column_text(st, col);
    return t ? [NSString stringWithUTF8String:(const char *)t] : @"";
}

static NSString *encodeLabeledValues(NSArray<CNLabeledValue *> *items, BOOL phone) {
    NSMutableArray *arr = [NSMutableArray array];
    for (CNLabeledValue *lv in items) {
        NSString *val = phone && [lv.value isKindOfClass:CNPhoneNumber.class] ? [(CNPhoneNumber *)lv.value stringValue]
                                                                               : ([lv.value isKindOfClass:NSString.class] ? lv.value : @"");
        [arr addObject:@{@"label": lv.label ?: @"", @"value": val ?: @""}];
    }
    NSData *data = [NSJSONSerialization dataWithJSONObject:arr options:0 error:NULL];
    return data ? [[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] autorelease] : @"[]";
}

static NSArray<CNLabeledValue *> *decodeLabeledValues(NSString *json, BOOL phone) {
    if (!json.length) return @[];
    id parsed = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
    if (![parsed isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id item in (NSArray *)parsed) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *label = item[@"label"] ?: @"";
        NSString *val = item[@"value"] ?: @"";
        id boxed = phone ? (id)[CNPhoneNumber phoneNumberWithStringValue:val] : (id)val;
        [out addObject:[CNLabeledValue labeledValueWithLabel:label value:boxed]];
    }
    return out;
}

@implementation CNLabeledValue { NSString *_identifier, *_label; id _value; }
@synthesize identifier = _identifier, label = _label, value = _value;
+ (instancetype)labeledValueWithLabel:(NSString *)label value:(id)value {
    return [[[self alloc] initWithLabel:label value:value] autorelease];
}
- (instancetype)initWithLabel:(NSString *)label value:(id)value {
    if ((self = [super init])) {
        _identifier = [[[NSUUID UUID] UUIDString] copy];
        _label = [label copy];
        _value = [value copy];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc { [_identifier release]; [_label release]; [_value release]; [super dealloc]; }
@end

@implementation CNPhoneNumber { NSString *_stringValue; }
@synthesize stringValue = _stringValue;
+ (instancetype)phoneNumberWithStringValue:(NSString *)stringValue {
    return [[[self alloc] initWithStringValue:stringValue] autorelease];
}
- (instancetype)initWithStringValue:(NSString *)stringValue {
    if ((self = [super init])) _stringValue = [stringValue copy] ?: [@"" copy];
    return self;
}
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
- (void)dealloc { [_stringValue release]; [super dealloc]; }
@end

@interface CNContact () {
@public
    NSString *_identifier, *_givenName, *_familyName, *_organizationName;
    CNContactType _contactType;
    NSArray<CNLabeledValue *> *_emailAddresses, *_phoneNumbers;
}
@end
@implementation CNContact
@synthesize identifier = _identifier, contactType = _contactType, givenName = _givenName,
            familyName = _familyName, organizationName = _organizationName,
            emailAddresses = _emailAddresses, phoneNumbers = _phoneNumbers;
- (instancetype)init {
    if ((self = [super init])) {
        _identifier = [[[NSUUID UUID] UUIDString] copy];
        _givenName = [@"" copy]; _familyName = [@"" copy]; _organizationName = [@"" copy];
        _emailAddresses = [[NSArray alloc] init]; _phoneNumbers = [[NSArray alloc] init];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    CNContact *copy = [[CNContact allocWithZone:zone] init];
    [copy->_identifier release]; copy->_identifier = [_identifier copy];
    copy->_contactType = _contactType;
    [copy->_givenName release]; copy->_givenName = [_givenName copy];
    [copy->_familyName release]; copy->_familyName = [_familyName copy];
    [copy->_organizationName release]; copy->_organizationName = [_organizationName copy];
    [copy->_emailAddresses release]; copy->_emailAddresses = [_emailAddresses copy];
    [copy->_phoneNumbers release]; copy->_phoneNumbers = [_phoneNumbers copy];
    return copy;
}
- (id)mutableCopyWithZone:(NSZone *)zone {
    CNMutableContact *copy = [[CNMutableContact allocWithZone:zone] init];
    [copy->_identifier release]; copy->_identifier = [_identifier copy];
    copy.contactType = _contactType; copy.givenName = _givenName; copy.familyName = _familyName;
    copy.organizationName = _organizationName; copy.emailAddresses = _emailAddresses; copy.phoneNumbers = _phoneNumbers;
    return copy;
}
+ (NSPredicate *)predicateForContactsMatchingName:(NSString *)name {
    NSString *needle = [name copy] ?: @"";
    NSPredicate *pred = [NSPredicate predicateWithBlock:^BOOL(id obj, NSDictionary *bindings) {
        (void)bindings;
        if (![obj isKindOfClass:CNContact.class]) return NO;
        CNContact *c = (CNContact *)obj;
        if (!needle.length) return YES;
        return [c.givenName rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound ||
               [c.familyName rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound ||
               [c.organizationName rangeOfString:needle options:NSCaseInsensitiveSearch].location != NSNotFound;
    }];
    [needle release];
    return pred;
}
+ (NSPredicate *)predicateForContactsWithIdentifiers:(NSArray<NSString *> *)identifiers {
    NSSet *wanted = [NSSet setWithArray:identifiers ?: @[]];
    return [NSPredicate predicateWithBlock:^BOOL(id obj, NSDictionary *bindings) {
        (void)bindings;
        return [obj isKindOfClass:CNContact.class] && [wanted containsObject:[(CNContact *)obj identifier]];
    }];
}
- (void)dealloc {
    [_identifier release]; [_givenName release]; [_familyName release];
    [_organizationName release]; [_emailAddresses release]; [_phoneNumbers release];
    [super dealloc];
}
@end

@implementation CNMutableContact
- (void)setContactType:(CNContactType)t { _contactType = t; }
- (void)setGivenName:(NSString *)v { id n = [v copy]; [_givenName release]; _givenName = n ?: [@"" copy]; }
- (void)setFamilyName:(NSString *)v { id n = [v copy]; [_familyName release]; _familyName = n ?: [@"" copy]; }
- (void)setOrganizationName:(NSString *)v { id n = [v copy]; [_organizationName release]; _organizationName = n ?: [@"" copy]; }
- (void)setEmailAddresses:(NSArray<CNLabeledValue *> *)v { id n = [v copy]; [_emailAddresses release]; _emailAddresses = n ?: [[NSArray alloc] init]; }
- (void)setPhoneNumbers:(NSArray<CNLabeledValue *> *)v { id n = [v copy]; [_phoneNumbers release]; _phoneNumbers = n ?: [[NSArray alloc] init]; }
@end

@implementation CNContactFetchRequest { NSPredicate *_predicate; NSArray *_keysToFetch; }
@synthesize predicate = _predicate, keysToFetch = _keysToFetch;
- (instancetype)initWithKeysToFetch:(NSArray *)keysToFetch {
    if ((self = [super init])) _keysToFetch = [keysToFetch copy] ?: [[NSArray alloc] init];
    return self;
}
- (void)dealloc { [_predicate release]; [_keysToFetch release]; [super dealloc]; }
@end

@interface CNSaveRequest () { @public NSMutableArray *_added, *_updated, *_deleted; }
@end
@implementation CNSaveRequest
- (instancetype)init {
    if ((self = [super init])) {
        _added = [NSMutableArray new]; _updated = [NSMutableArray new]; _deleted = [NSMutableArray new];
    }
    return self;
}
- (void)addContact:(CNMutableContact *)contact toContainerWithIdentifier:(NSString *)identifier {
    (void)identifier; if (contact) [_added addObject:contact];
}
- (void)updateContact:(CNMutableContact *)contact { if (contact) [_updated addObject:contact]; }
- (void)deleteContact:(CNMutableContact *)contact { if (contact) [_deleted addObject:contact]; }
- (void)dealloc { [_added release]; [_updated release]; [_deleted release]; [super dealloc]; }
@end

@implementation CNContactStore { sqlite3 *_db; }
- (instancetype)init {
    if ((self = [super init])) {
        NSString *path = contactsDatabasePath();
        if (sqlite3_open(path.UTF8String, &_db) == SQLITE_OK) {
            sqlite3_exec(_db,
                "PRAGMA journal_mode=WAL;"
                "CREATE TABLE IF NOT EXISTS contacts ("
                "id TEXT PRIMARY KEY, type INTEGER, given_name TEXT, family_name TEXT, org_name TEXT, emails TEXT, phones TEXT);",
                NULL, NULL, NULL);
        } else if (_db) {
            sqlite3_close(_db); _db = NULL;
        }
    }
    return self;
}
+ (CNAuthorizationStatus)authorizationStatusForEntityType:(CNEntityType)entityType {
    (void)entityType; return CNAuthorizationStatusAuthorized;
}
- (void)requestAccessForEntityType:(CNEntityType)entityType completionHandler:(void (^)(BOOL, NSError *))completionHandler {
    (void)entityType;
    if (!completionHandler) return;
    void (^cb)(BOOL, NSError *) = [completionHandler copy];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool { cb(YES, nil); }
        [cb release];
    });
}
- (CNContact *)mineContactFromStatement:(sqlite3_stmt *)st {
    CNContact *c = [[[CNContact alloc] init] autorelease];
    [c->_identifier release]; c->_identifier = [colStr(st, 0) copy];
    c->_contactType = (CNContactType)sqlite3_column_int(st, 1);
    [c->_givenName release]; c->_givenName = [colStr(st, 2) copy];
    [c->_familyName release]; c->_familyName = [colStr(st, 3) copy];
    [c->_organizationName release]; c->_organizationName = [colStr(st, 4) copy];
    [c->_emailAddresses release]; c->_emailAddresses = [decodeLabeledValues(colStr(st, 5), NO) copy];
    [c->_phoneNumbers release]; c->_phoneNumbers = [decodeLabeledValues(colStr(st, 6), YES) copy];
    return c;
}
- (NSArray<CNContact *> *)unifiedContactsMatchingPredicate:(NSPredicate *)predicate keysToFetch:(NSArray *)keys error:(NSError **)error {
    (void)keys; if (error) *error = nil;
    NSMutableArray *all = [NSMutableArray array];
    @synchronized(self) {
        sqlite3_stmt *st = NULL;
        if (_db && sqlite3_prepare_v2(_db, "SELECT id, type, given_name, family_name, org_name, emails, phones FROM contacts;", -1, &st, NULL) == SQLITE_OK) {
            while (sqlite3_step(st) == SQLITE_ROW) {
                CNContact *c = [self mineContactFromStatement:st];
                if (!predicate || [predicate evaluateWithObject:c]) [all addObject:c];
            }
            sqlite3_finalize(st);
        }
    }
    return all;
}
- (CNContact *)unifiedContactWithIdentifier:(NSString *)identifier keysToFetch:(NSArray *)keys error:(NSError **)error {
    (void)keys; if (error) *error = nil;
    if (!identifier || !_db) return nil;
    @synchronized(self) {
        sqlite3_stmt *st = NULL;
        if (sqlite3_prepare_v2(_db, "SELECT id, type, given_name, family_name, org_name, emails, phones FROM contacts WHERE id = ?1;", -1, &st, NULL) != SQLITE_OK) return nil;
        sqlite3_bind_text(st, 1, identifier.UTF8String, -1, SQLITE_TRANSIENT);
        CNContact *c = sqlite3_step(st) == SQLITE_ROW ? [self mineContactFromStatement:st] : nil;
        sqlite3_finalize(st);
        return c;
    }
}
- (BOOL)enumerateContactsWithFetchRequest:(CNContactFetchRequest *)fetchRequest error:(NSError **)error usingBlock:(void (^)(CNContact *, BOOL *))block {
    if (error) *error = nil;
    if (!block) return YES;
    NSArray<CNContact *> *items = [self unifiedContactsMatchingPredicate:fetchRequest.predicate keysToFetch:fetchRequest.keysToFetch error:error];
    BOOL stop = NO;
    for (CNContact *c in items) { block(c, &stop); if (stop) break; }
    return YES;
}
- (BOOL)executeSaveRequest:(CNSaveRequest *)saveRequest error:(NSError **)error {
    if (error) *error = nil;
    if (!saveRequest || !_db) return NO;
    @synchronized(self) {
        sqlite3_exec(_db, "BEGIN IMMEDIATE;", NULL, NULL, NULL);
        sqlite3_stmt *upsert = NULL;
        sqlite3_prepare_v2(_db,
            "INSERT OR REPLACE INTO contacts (id, type, given_name, family_name, org_name, emails, phones) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7);",
            -1, &upsert, NULL);
        for (NSArray *batch in @[saveRequest->_added, saveRequest->_updated]) {
            for (CNMutableContact *c in batch) {
                sqlite3_reset(upsert);
                sqlite3_bind_text(upsert, 1, c.identifier.UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_int(upsert, 2, (int)c.contactType);
                sqlite3_bind_text(upsert, 3, (c.givenName ?: @"").UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_text(upsert, 4, (c.familyName ?: @"").UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_text(upsert, 5, (c.organizationName ?: @"").UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_text(upsert, 6, encodeLabeledValues(c.emailAddresses, NO).UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_bind_text(upsert, 7, encodeLabeledValues(c.phoneNumbers, YES).UTF8String, -1, SQLITE_TRANSIENT);
                sqlite3_step(upsert);
            }
        }
        sqlite3_finalize(upsert);
        sqlite3_stmt *del = NULL;
        sqlite3_prepare_v2(_db, "DELETE FROM contacts WHERE id = ?1;", -1, &del, NULL);
        for (CNMutableContact *c in saveRequest->_deleted) {
            sqlite3_reset(del);
            sqlite3_bind_text(del, 1, c.identifier.UTF8String, -1, SQLITE_TRANSIENT);
            sqlite3_step(del);
        }
        sqlite3_finalize(del);
        sqlite3_exec(_db, "COMMIT;", NULL, NULL, NULL);
    }
    return YES;
}
- (void)dealloc { if (_db) sqlite3_close(_db); [super dealloc]; }
@end
