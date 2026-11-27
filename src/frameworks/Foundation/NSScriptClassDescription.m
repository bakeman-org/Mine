/* SPDX-License-Identifier: MIT */
#import "FoundationPrivate.h"
#import <Foundation/Foundation.h>
#import <Foundation/NSScriptClassDescription.h>
#include <dispatch/dispatch.h>
#include <objc/runtime.h>

NSNotificationName NSClassDescriptionNeededForClassNotification = @"NSClassDescriptionNeededForClassNotification";

static NSMutableDictionary *classDescriptions;

@implementation NSClassDescription
+ (void)registerClassDescription:(NSClassDescription *)description forClass:(Class)describedClass {
    if (!description || !describedClass) return;
    @synchronized (NSClassDescription.class) {
        if (!classDescriptions) classDescriptions = [NSMutableDictionary new];
        classDescriptions[NSStringFromClass(describedClass)] = description;
    }
}
+ (void)invalidateClassDescriptionCache {
    @synchronized (NSClassDescription.class) { [classDescriptions removeAllObjects]; }
}
+ (NSClassDescription *)classDescriptionForClass:(Class)describedClass {
    if (!describedClass) return nil;
    NSString *name = NSStringFromClass(describedClass);
    @synchronized (NSClassDescription.class) {
        NSClassDescription *description = classDescriptions[name];
        if (description) return [[description retain] autorelease];
    }
    [NSNotificationCenter.defaultCenter postNotificationName:NSClassDescriptionNeededForClassNotification object:describedClass];
    @synchronized (NSClassDescription.class) { return [[classDescriptions[name] retain] autorelease]; }
}
- (NSArray *)attributeKeys { return @[]; }
- (NSArray *)toOneRelationshipKeys { return @[]; }
- (NSArray *)toManyRelationshipKeys { return @[]; }
- (NSString *)inverseForRelationshipKey:(NSString *)key { return nil; }
@end

@implementation NSObject (NSClassDescriptionPrimitives)
- (NSClassDescription *)classDescription { return [NSClassDescription classDescriptionForClass:self.class]; }
- (NSArray *)attributeKeys { return self.classDescription.attributeKeys; }
- (NSArray *)toOneRelationshipKeys { return self.classDescription.toOneRelationshipKeys; }
- (NSArray *)toManyRelationshipKeys { return self.classDescription.toManyRelationshipKeys; }
- (NSString *)inverseForRelationshipKey:(NSString *)key { return [self.classDescription inverseForRelationshipKey:key]; }
@end

static NSString *stringValue(id value) { return [value isKindOfClass:NSString.class] ? value : nil; }
static NSDictionary *dictionaryValue(id value) { return [value isKindOfClass:NSDictionary.class] ? value : nil; }
static uint32_t codeAt(NSString *string, NSUInteger offset) {
    if (!string || offset > string.length || string.length - offset < 4) return 0;
    uint32_t value = 0;
    for (NSUInteger index=offset; index<offset+4; ++index) {
        unichar unit = [string characterAtIndex:index];
        if (unit > 0xff) return 0;
        value = (value << 8) | unit;
    }
    return value;
}
static uint32_t eventCode(id value) {
    if ([value isKindOfClass:NSNumber.class]) return [value unsignedIntValue];
    return codeAt(stringValue(value),0);
}

static NSMutableDictionary *scriptsByType, *scriptsByClass;
static NSMutableSet *scriptBundles;

@interface NSScriptClassDescription ()
- (NSDictionary *)mineDeclaration;
@end

static void registerScriptDescription(NSScriptClassDescription *description) {
    if (!description) return;
    @synchronized (NSScriptClassDescription.class) {
        if (!scriptsByType) { scriptsByType = [NSMutableDictionary new]; scriptsByClass = [NSMutableDictionary new]; }
        if (description.className.length) scriptsByType[description.className] = description;
        if (description.implementationClassName.length) scriptsByClass[description.implementationClassName] = description;
    }
}
static NSScriptClassDescription *findScriptType(NSString *name) {
    if (!name.length) return nil;
    @synchronized (NSScriptClassDescription.class) { return [[(scriptsByType[name] ?: scriptsByClass[name]) retain] autorelease]; }
}

static NSString *xmlAttribute(NSXMLElement *node, NSString *name) { return [node attributeForName:name].stringValue; }
static NSString *camelCaseKey(NSString *name) {
    NSArray *words = [name componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSMutableString *result = [NSMutableString string];
    for (NSString *part in words) {
        if (!part.length) continue;
        if (!result.length) [result appendString:part];
        else [result appendString:[[[part substringToIndex:1] uppercaseString] stringByAppendingString:[part substringFromIndex:1]]];
    }
    return result;
}
static NSString *scriptPlural(NSString *type, NSDictionary *plurals) {
    NSString *known = plurals[type];
    if (known) return known;
    return [type stringByAppendingString:@"s"];
}
static void loadScriptDefinition(NSURL *url) {
    NSXMLDocument *document = [[[NSXMLDocument alloc] initWithContentsOfURL:url options:NSXMLNodeLoadExternalEntitiesNever error:NULL] autorelease];
    NSArray *suites = [document.rootElement elementsForName:@"suite"];
    NSMutableDictionary *codes = [NSMutableDictionary dictionary], *plurals = [NSMutableDictionary dictionary];
    codes[@"application"] = @"capp";
    for (NSXMLElement *suite in suites) {
        for (NSXMLElement *definition in [suite elementsForName:@"class"]) {
            NSString *name = xmlAttribute(definition,@"name"), *code = xmlAttribute(definition,@"code");
            if (!name.length) continue;
            if (code.length) codes[name] = code;
            NSString *plural = xmlAttribute(definition,@"plural");
            if (plural.length) plurals[name] = plural;
        }
    }
    for (NSXMLElement *suite in suites) {
        NSString *suiteName = xmlAttribute(suite,@"name");
        for (NSXMLElement *definition in [[suite elementsForName:@"class"] arrayByAddingObjectsFromArray:[suite elementsForName:@"class-extension"]]) {
            BOOL extending = [definition.name isEqual:@"class-extension"];
            NSString *name = xmlAttribute(definition,extending ? @"extends" : @"name");
            if (!name.length) continue;
            NSScriptClassDescription *base = extending ? findScriptType(name) : nil;
            NSMutableDictionary *fields = [[[base mineDeclaration] mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
            NSString *implementation = xmlAttribute([definition elementsForName:@"cocoa"].firstObject,@"class");
            fields[@"ImplementationClass"] = implementation ?: base.implementationClassName ?: name;
            fields[@"AppleEventCode"] = xmlAttribute(definition,@"code") ?: codes[name] ?: @0;
            NSString *parent = xmlAttribute(definition,@"inherits");
            if (parent) fields[@"Superclass"] = parent;
            NSMutableDictionary *attributes = [[fields[@"Attributes"] mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
            for (NSXMLElement *property in [definition elementsForName:@"property"]) {
                NSString *key = xmlAttribute([property elementsForName:@"cocoa"].firstObject,@"key") ?: camelCaseKey(xmlAttribute(property,@"name"));
                if (!key.length) continue;
                attributes[key] = @{@"Type":xmlAttribute(property,@"type") ?: @"any",
                    @"AppleEventCode":xmlAttribute(property,@"code") ?: @0,
                    @"Access":xmlAttribute(property,@"access") ?: @"rw"};
            }
            NSMutableDictionary *elements = [[fields[@"ToManyRelationships"] mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
            for (NSXMLElement *element in [definition elementsForName:@"element"]) {
                NSString *type = xmlAttribute(element,@"type");
                if (!type.length) continue;
                NSString *key = xmlAttribute([element elementsForName:@"cocoa"].firstObject,@"key") ?: camelCaseKey(scriptPlural(type,plurals));
                if (!key.length) continue;
                elements[key] = @{@"Type":type, @"AppleEventCode":codes[type] ?: @0,
                                  @"Access":xmlAttribute(element,@"access") ?: @"rw"};
            }
            NSMutableDictionary *commands = [[fields[@"SupportedCommands"] mutableCopy] autorelease] ?: [NSMutableDictionary dictionary];
            for (NSXMLElement *entry in [definition elementsForName:@"responds-to"]) {
                NSString *name = xmlAttribute(entry,@"command"), *selector = xmlAttribute([entry elementsForName:@"cocoa"].firstObject,@"method");
                if (name.length) commands[name] = selector ?: @YES;
            }
            fields[@"Attributes"] = attributes; fields[@"ToManyRelationships"] = elements; fields[@"SupportedCommands"] = commands;
            NSScriptClassDescription *entry = [[NSScriptClassDescription alloc] initWithSuiteName:suiteName className:name dictionary:fields];
            registerScriptDescription(entry); [entry release];
        }
    }
}

static void loadScriptBundle(NSBundle *bundle) {
    if (!bundle.bundlePath.length) return;
    @synchronized (NSScriptClassDescription.class) {
        if (!scriptBundles) scriptBundles = [NSMutableSet new];
        if ([scriptBundles containsObject:bundle.bundlePath]) return;
        NSString *definition = stringValue([bundle objectForInfoDictionaryKey:@"OSAScriptingDefinition"]);
        NSString *base = definition.stringByDeletingPathExtension;
        if (base.length) {
            NSURL *url = [bundle URLForResource:base withExtension:definition.pathExtension.length ? definition.pathExtension : @"sdef"];
            if (url) loadScriptDefinition(url);
        }
        for (NSString *path in [bundle pathsForResourcesOfType:@"scriptSuite" inDirectory:nil]) {
            NSData *data = [NSData dataWithContentsOfFile:path];
            NSDictionary *fields = dictionaryValue([NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL]);
            NSString *suite = stringValue(fields[@"Name"]) ?: path.lastPathComponent.stringByDeletingPathExtension;
            NSDictionary *classes = dictionaryValue(fields[@"Classes"]);
            for (NSString *name in classes) {
                NSScriptClassDescription *entry = [[NSScriptClassDescription alloc] initWithSuiteName:suite className:name dictionary:classes[name]];
                registerScriptDescription(entry); [entry release];
            }
        }
        [scriptBundles addObject:bundle.bundlePath];
    }
}

@implementation NSScriptClassDescription {
    NSDictionary *_declaration;
}
+ (NSScriptClassDescription *)classDescriptionForClass:(Class)describedClass {
    if (!describedClass) return nil;
    loadScriptBundle(NSBundle.mainBundle);
    for (Class candidate=describedClass; candidate; candidate=class_getSuperclass(candidate)) {
        NSClassDescription *registered = [super classDescriptionForClass:candidate];
        if ([registered isKindOfClass:self]) return (NSScriptClassDescription *)registered;
        loadScriptBundle([NSBundle bundleForClass:candidate]);
        NSString *name = NSStringFromClass(candidate);
        NSScriptClassDescription *description;
        @synchronized (NSScriptClassDescription.class) { description = [[scriptsByClass[name] retain] autorelease]; }
        if (description) return description;
    }
    return nil;
}
- (instancetype)initWithSuiteName:(NSString *)suiteName className:(NSString *)className dictionary:(NSDictionary *)declaration {
    if (!className.length || !dictionaryValue(declaration)) { [self release]; return nil; }
    if ((self = [super init])) { _suiteName=[suiteName copy]; _className=[className copy]; _declaration=[declaration copy]; }
    return self;
}
- (NSDictionary *)mineDeclaration { return _declaration; }
- (NSString *)implementationClassName { return stringValue(_declaration[@"ImplementationClass"]) ?: _className; }
- (NSString *)defaultSubcontainerAttributeKey {
    for (NSScriptClassDescription *entry in [self mineAncestors]) {
        NSString *key = stringValue(entry->_declaration[@"DefaultSubcontainerAttribute"]);
        if (key) return key;
    }
    return nil;
}
- (NSScriptClassDescription *)superclassDescription {
    NSScriptClassDescription *parent = findScriptType(stringValue(_declaration[@"Superclass"]));
    if (parent != self) return parent;
    return nil;
}
- (NSArray *)mineAncestors {
    NSMutableArray *parents = [NSMutableArray array];
    for (NSScriptClassDescription *entry = self; entry && ![parents containsObject:entry]; entry = entry.superclassDescription)
        [parents addObject:entry];
    return parents;
}
- (uint32_t)appleEventCode { return eventCode(_declaration[@"AppleEventCode"]); }
- (BOOL)matchesAppleEventCode:(uint32_t)code {
    if (!code) return NO;
    for (NSScriptClassDescription *entry in [self mineAncestors]) if (entry.appleEventCode == code) return YES;
    return NO;
}
- (NSArray *)mineKeys:(NSString *)section {
    NSMutableArray *keys = [NSMutableArray array];
    for (NSScriptClassDescription *entry in [self mineAncestors]) {
        NSDictionary *fields = dictionaryValue(entry->_declaration[section]);
        for (NSString *key in fields) if (![keys containsObject:key]) [keys addObject:key];
    }
    return [[keys copy] autorelease];
}
- (NSDictionary *)mineProperty:(NSString *)key {
    if (!key.length) return nil;
    for (NSScriptClassDescription *entry in [self mineAncestors])
        for (NSString *section in @[@"Attributes",@"ToOneRelationships",@"ToManyRelationships"]) {
            NSDictionary *property = dictionaryValue(dictionaryValue(entry->_declaration[section])[key]);
            if (property) return property;
        }
    return nil;
}
- (NSArray *)attributeKeys { return [self mineKeys:@"Attributes"]; }
- (NSArray *)toOneRelationshipKeys { return [self mineKeys:@"ToOneRelationships"]; }
- (NSArray *)toManyRelationshipKeys { return [self mineKeys:@"ToManyRelationships"]; }
- (NSString *)inverseForRelationshipKey:(NSString *)key { return stringValue([self mineProperty:key][@"InverseRelationship"]); }
- (NSString *)typeForKey:(NSString *)key { return stringValue([self mineProperty:key][@"Type"]); }
- (NSScriptClassDescription *)classDescriptionForKey:(NSString *)key { return findScriptType([self typeForKey:key]); }
- (uint32_t)appleEventCodeForKey:(NSString *)key {
    return eventCode([self mineProperty:key][@"AppleEventCode"]) ?: [self classDescriptionForKey:key].appleEventCode;
}
- (NSString *)keyWithAppleEventCode:(uint32_t)code {
    if (!code) return nil;
    NSArray *keys = [[self.attributeKeys arrayByAddingObjectsFromArray:self.toOneRelationshipKeys] arrayByAddingObjectsFromArray:self.toManyRelationshipKeys];
    for (NSString *key in keys) if ([self appleEventCodeForKey:key] == code) return key;
    return nil;
}
- (BOOL)isLocationRequiredToCreateForKey:(NSString *)key { return [[self mineProperty:key][@"LocationRequiredToCreate"] boolValue]; }
- (BOOL)hasPropertyForKey:(NSString *)key { return [self mineProperty:key] != nil; }
- (BOOL)hasOrderedToManyRelationshipForKey:(NSString *)key {
    return [self.toManyRelationshipKeys containsObject:key] && ![[self mineProperty:key][@"Unordered"] boolValue];
}
- (BOOL)hasReadablePropertyForKey:(NSString *)key {
    NSDictionary *property = [self mineProperty:key];
    NSString *access = stringValue(property[@"Access"]);
    return property && (!access || [access containsString:@"r"]) && ![property[@"WriteOnly"] boolValue];
}
- (BOOL)hasWritablePropertyForKey:(NSString *)key {
    NSDictionary *property = [self mineProperty:key];
    NSString *access = stringValue(property[@"Access"]);
    return property && (!access || [access containsString:@"w"]) && ![property[@"ReadOnly"] boolValue];
}
- (BOOL)isReadOnlyKey:(NSString *)key { return [self hasPropertyForKey:key] && ![self hasWritablePropertyForKey:key]; }
- (id)mineHandlerForCommand:(NSScriptCommandDescription *)command {
    if (![command respondsToSelector:@selector(commandName)]) return nil;
    NSString *name = [command valueForKey:@"commandName"], *suite = [command valueForKey:@"suiteName"];
    if (!name.length) return nil;
    NSString *qualified = suite.length ? [NSString stringWithFormat:@"%@.%@",suite,name] : name;
    for (NSScriptClassDescription *entry in [self mineAncestors]) {
        NSDictionary *commands = dictionaryValue(entry->_declaration[@"SupportedCommands"]);
        id result = commands[qualified] ?: commands[name];
        if (result) return result;
    }
    return nil;
}
- (BOOL)supportsCommand:(NSScriptCommandDescription *)command { return [self mineHandlerForCommand:command] != nil; }
- (SEL)selectorForCommand:(NSScriptCommandDescription *)command {
    id handler = [self mineHandlerForCommand:command];
    NSString *name = stringValue(handler) ?: stringValue(dictionaryValue(handler)[@"Method"]);
    return name.length ? NSSelectorFromString(name) : NULL;
}
- (void)dealloc { [_suiteName release]; [_className release]; [_declaration release]; [super dealloc]; }
@end

@implementation NSObject (NSScriptClassDescription)
- (uint32_t)classCode { return [NSScriptClassDescription classDescriptionForClass:self.class].appleEventCode; }
@end
