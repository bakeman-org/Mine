/* SPDX-License-Identifier: MIT -- real CF typed parameter/result conversion. */
#import <Foundation/Foundation.h>
#import "MineSecItemPacket.h"
#include <CoreFoundation/CoreFoundation.h>
#include <Security/SecKeychainItem.h>
#include <limits.h>
#include <string.h>

OSStatus mineSecHostStatus(int32_t status){
    switch(status){case MINE_SECRET_OK:return errSecSuccess;case MINE_SECRET_PARAM:return errSecParam;
    case MINE_SECRET_UNAVAILABLE:return errSecNotAvailable;case MINE_SECRET_LOCKED:return errSecInteractionNotAllowed;
    case MINE_SECRET_NOT_FOUND:return errSecItemNotFound;case MINE_SECRET_DUPLICATE:return errSecDuplicateItem;
    case MINE_SECRET_UNSUPPORTED:return errSecUnimplemented;case MINE_SECRET_ENTITLEMENT:return errSecMissingEntitlement;
    case MINE_SECRET_DECODE:return errSecDecode;case MINE_SECRET_ALLOCATE:return errSecAllocate;default:return errSecNotAvailable;}
}
static void u32(NSMutableData *b,uint32_t n){uint8_t bytes[4];for(unsigned i=0;i<4;i++)bytes[i]=n>>(8*i);[b appendBytes:bytes length:4];}
static void u64(NSMutableData *b,uint64_t n){uint8_t bytes[8];for(unsigned i=0;i<8;i++)bytes[i]=n>>(8*i);[b appendBytes:bytes length:8];}
static uint32_t get32(const uint8_t *p){return (uint32_t)p[0]|((uint32_t)p[1]<<8)|((uint32_t)p[2]<<16)|((uint32_t)p[3]<<24);}
static uint64_t get64(const uint8_t *p){return get32(p)|((uint64_t)get32(p+4)<<32);}

@interface MinePasswordItem : NSObject {
@public
    NSData *persistentReference;
}
@end

@implementation MinePasswordItem
- (void)dealloc {
    [persistentReference release];
    [super dealloc];
}
@end

CFTypeID SecKeychainItemGetTypeID(void) {
    return (CFTypeID)MinePasswordItem.class;
}

OSStatus SecKeychainItemCreatePersistentReference(SecKeychainItemRef item, CFDataRef *result) {
    if (result) *result = NULL;
    if (!result || ![(id)item isKindOfClass:MinePasswordItem.class]) return errSecParam;
    NSData *reference = ((MinePasswordItem *)item)->persistentReference;
    return SecItemCopyMatching((CFDictionaryRef)@{
        (id)kSecValuePersistentRef: reference,
        (id)kSecReturnPersistentRef: @YES,
        (id)kSecUseDataProtectionKeychain: @NO,
    }, (CFTypeRef *)result);
}

OSStatus SecKeychainItemCopyFromPersistentReference(CFDataRef reference, SecKeychainItemRef *result) {
    if (result) *result = NULL;
    if (!result || ![(id)reference isKindOfClass:NSData.class]) return errSecParam;
    return SecItemCopyMatching((CFDictionaryRef)@{
        (id)kSecValuePersistentRef: (id)reference,
        (id)kSecReturnRef: @YES,
        (id)kSecUseDataProtectionKeychain: @NO,
    }, (CFTypeRef *)result);
}

static CFStringRef attributeName(unsigned key) {
    switch (key) {
        case MINE_SECRET_ACCOUNT: return kSecAttrAccount;
        case MINE_SECRET_SERVICE: return kSecAttrService;
        case MINE_SECRET_GENERIC: return kSecAttrGeneric;
        case MINE_SECRET_DATA: return kSecValueData;
        case MINE_SECRET_ACCESSIBLE: return kSecAttrAccessible;
        case MINE_SECRET_SYNCHRONIZABLE: return kSecAttrSynchronizable;
        case MINE_SECRET_SERVER: return kSecAttrServer;
        case MINE_SECRET_SECURITY_DOMAIN: return kSecAttrSecurityDomain;
        case MINE_SECRET_PROTOCOL: return kSecAttrProtocol;
        case MINE_SECRET_AUTHENTICATION: return kSecAttrAuthenticationType;
        case MINE_SECRET_PORT: return kSecAttrPort;
        case MINE_SECRET_PATH: return kSecAttrPath;
        case MINE_SECRET_LABEL: return kSecAttrLabel;
        case MINE_SECRET_PERSISTENT_REF: return kSecValuePersistentRef;
        default: return NULL;
    }
}
static unsigned attributeKind(unsigned key) {
    switch (key) {
        case MINE_SECRET_GENERIC:
        case MINE_SECRET_DATA:
        case MINE_SECRET_PERSISTENT_REF:
        case MINE_SECRET_MATCH_GENERIC: return MINE_SECRET_BYTES;
        case MINE_SECRET_SYNCHRONIZABLE: return MINE_SECRET_BOOLEAN;
        case MINE_SECRET_PORT: return MINE_SECRET_UINT16;
        default: return MINE_SECRET_UTF8;
    }
}
static BOOL attributeMatchesClass(unsigned key, BOOL internet) {
    if (key == MINE_SECRET_LABEL || key == MINE_SECRET_PERSISTENT_REF) return YES;
    if (key >= MINE_SECRET_SERVER)
        return internet;
    return !internet || (key != MINE_SECRET_SERVICE && key != MINE_SECRET_GENERIC);
}
static OSStatus field(NSMutableDictionary *fields,unsigned key,unsigned kind,id value){
    NSData *data=nil;
    if(kind==MINE_SECRET_UTF8){if(![value isKindOfClass:NSString.class])return errSecParam;data=[value dataUsingEncoding:NSUTF8StringEncoding];if(!data)return errSecParam;}
    else if(kind==MINE_SECRET_BYTES){if(![value isKindOfClass:NSData.class])return errSecParam;data=value;}
    else if (kind == MINE_SECRET_UINT16) {
        if (CFGetTypeID((CFTypeRef)value) != CFNumberGetTypeID()) return errSecParam;
        double number = [value doubleValue];
        if (!(number >= 0 && number <= UINT16_MAX) || (uint16_t)number != number) return errSecParam;
        uint16_t port = (uint16_t)number;
        uint8_t bytes[] = {port & 255, port >> 8};
        data = [NSData dataWithBytes:bytes length:sizeof(bytes)];
    }
    else{if(CFGetTypeID((CFTypeRef)value)!=CFBooleanGetTypeID())return errSecParam;uint8_t byte=[value boolValue];data=[NSData dataWithBytes:&byte length:1];}
    fields[@(key)]=@{@"kind":@(kind),@"bytes":data};return errSecSuccess;
}
static BOOL same(id a,CFStringRef b){return a&&[(id)a isEqual:(id)b];}

static OSStatus encodeReferences(NSDictionary *query, uint32_t op, id *itemClass,
                                 NSMutableDictionary *fields, uint32_t *options) {
    id list = query[(id)kSecMatchItemList];
    id value = query[(id)kSecValuePersistentRef];
    id item = query[(id)kSecValueRef];
    if (!list && !value && !item) return errSecSuccess;
    if (op == MINE_SECRET_ADD || (!!list + !!value + !!item != 1)) return errSecParam;
    if (value && ![value isKindOfClass:NSData.class]) return errSecParam;
    if (item && ![item isKindOfClass:MinePasswordItem.class]) return errSecUnimplemented;
    if (!list) list = @[value ?: item];
    if (![list isKindOfClass:NSArray.class]) return errSecParam;

    NSMutableData *tokens = [NSMutableData data];
    id referenceClass = nil;
    uint32_t referenceTag = 0;
    for (id entry in list) {
        NSData *token;
        if ([entry isKindOfClass:NSData.class])
            token = entry;
        else if ([entry isKindOfClass:MinePasswordItem.class])
            token = ((MinePasswordItem *)entry)->persistentReference;
        else
            return errSecParam;
        if (token.length != MINE_SECRET_REF_SIZE) continue;
        uint32_t tag = get32(token.bytes);
        uint32_t classTag = tag & ~MINE_SECRET_REF_PROTECTED;
        id tokenClass = classTag == MINE_SECRET_REF_GENERIC ? (id)kSecClassGenericPassword :
                        classTag == MINE_SECRET_REF_INTERNET ? (id)kSecClassInternetPassword : nil;
        if (!tokenClass) continue;
        if (referenceTag && referenceTag != tag) return errSecParam;
        referenceClass = tokenClass;
        referenceTag = tag;
        [tokens appendData:token];
    }
    if (!referenceClass || (*itemClass && ![*itemClass isEqual:referenceClass]))
        return errSecItemNotFound;
    BOOL protected = (referenceTag & MINE_SECRET_REF_PROTECTED) != 0;
    id selected = query[(id)kSecUseDataProtectionKeychain];
    if (selected && protected != [selected boolValue]) return errSecItemNotFound;
    if (protected) *options |= MINE_SECRET_DATA_PROTECTION;
    *itemClass = referenceClass;
    return field(fields, MINE_SECRET_PERSISTENT_REF, MINE_SECRET_BYTES, tokens);
}

static uint32_t returnFlag(id key) {
    if (same(key, kSecReturnData)) return MINE_SECRET_RETURN_DATA;
    if (same(key, kSecReturnAttributes)) return MINE_SECRET_RETURN_ATTRIBUTES;
    if (same(key, kSecReturnPersistentRef)) return MINE_SECRET_RETURN_PERSISTENT_REF;
    if (same(key, kSecReturnRef)) return MINE_SECRET_RETURN_REF;
    return 0;
}

static OSStatus encodeDictionary(NSDictionary *dictionary,BOOL update,uint32_t op,NSMutableDictionary *fields,uint32_t *flags){
    BOOL internet = (*flags & MINE_SECRET_CLASS_INTERNET) != 0;
    for(id key in dictionary){
        if(![key isKindOfClass:NSString.class])return errSecParam;id value=dictionary[key];
        if(same(key,kSecClass)){
            if(update)return errSecUnimplemented;
        }else if(same(key,kSecMatchItemList)||same(key,kSecValuePersistentRef)||same(key,kSecValueRef)){
            if(update)return errSecParam;
        }else if(same(key,kSecAttrAccount)||same(key,kSecAttrService)){
            unsigned attribute = same(key,kSecAttrAccount) ? MINE_SECRET_ACCOUNT : MINE_SECRET_SERVICE;
            if (!attributeMatchesClass(attribute, internet)) return errSecParam;
            if (update)
                attribute = attribute == MINE_SECRET_ACCOUNT ? MINE_SECRET_UPDATE_ACCOUNT : MINE_SECRET_UPDATE_SERVICE;
            OSStatus e=field(fields,attribute,MINE_SECRET_UTF8,value);if(e)return e;
        }else if(same(key,kSecAttrGeneric)){
            if (internet) return errSecParam;
            OSStatus e=field(fields,(op==MINE_SECRET_UPDATE&&!update)?MINE_SECRET_MATCH_GENERIC:MINE_SECRET_GENERIC,MINE_SECRET_BYTES,value);if(e)return e;
        }else if(same(key,kSecAttrLabel)){
            OSStatus e=field(fields,(op==MINE_SECRET_UPDATE&&!update)?MINE_SECRET_MATCH_LABEL:MINE_SECRET_LABEL,MINE_SECRET_UTF8,value);if(e)return e;
        }else if(same(key,kSecValueData)){
            if(!update&&op!=MINE_SECRET_ADD)return errSecParam;OSStatus e=field(fields,MINE_SECRET_DATA,MINE_SECRET_BYTES,value);if(e)return e;
        }else if(same(key,kSecAttrAccessible)){
            OSStatus e=field(fields,MINE_SECRET_ACCESSIBLE,MINE_SECRET_UTF8,value);if(e)return e;if(!same(value,kSecAttrAccessibleWhenUnlocked))return errSecUnimplemented;
        }else if(same(key,kSecAttrSynchronizable)){
            OSStatus e=field(fields,MINE_SECRET_SYNCHRONIZABLE,MINE_SECRET_BOOLEAN,value);if(e)return e;if([value boolValue])return errSecUnimplemented;
        }else if(same(key,kSecUseDataProtectionKeychain)){
            if(update||CFGetTypeID((CFTypeRef)value)!=CFBooleanGetTypeID())return errSecParam;
        }else if(same(key,kSecAttrAccessGroup)){
            if(![value isKindOfClass:NSString.class])return errSecParam;return errSecMissingEntitlement;
        }else if(returnFlag(key)){
            if(update||CFGetTypeID((CFTypeRef)value)!=CFBooleanGetTypeID())return errSecParam;
            if([value boolValue])*flags|=returnFlag(key);
        }else if(same(key,kSecMatchLimit)){
            if(update||![value isKindOfClass:NSString.class])return errSecParam;
            if(same(value,kSecMatchLimitAll))*flags|=MINE_SECRET_MATCH_ALL;else if(!same(value,kSecMatchLimitOne))return errSecParam;
        } else {
            unsigned attribute = MINE_SECRET_SERVER;
            while (attribute <= MINE_SECRET_PATH && !same(key, attributeName(attribute)))
                ++attribute;
            if (attribute > MINE_SECRET_PATH) return errSecUnimplemented;
            if (!internet) return errSecParam;
            unsigned kind = attributeKind(attribute);
            if (update)
                attribute += MINE_SECRET_UPDATE_SERVER - MINE_SECRET_SERVER;
            OSStatus status = field(fields, attribute, kind, value);
            if (status) return status;
        }
    }
    return errSecSuccess;
}
OSStatus mineSecEncodeRequest(uint32_t op,CFDictionaryRef query,CFDictionaryRef updates,CFDataRef *output,uint32_t *flags){
    if(output)*output=NULL;if(flags)*flags=0;if(!output||!flags||op<1||op>4)return errSecParam;
    if(![(id)query isKindOfClass:NSDictionary.class])return errSecParam;
    id type=[(NSDictionary *)query objectForKey:(id)kSecClass];
    if(type && ![type isKindOfClass:NSString.class])return errSecParam;
    id protection=[(NSDictionary *)query objectForKey:(id)kSecUseDataProtectionKeychain];
    if(protection && CFGetTypeID((CFTypeRef)protection)!=CFBooleanGetTypeID())return errSecParam;
    uint32_t options = [protection boolValue] ? MINE_SECRET_DATA_PROTECTION : 0;
    NSMutableDictionary *fields=[NSMutableDictionary dictionary];
    OSStatus status=encodeReferences((id)query,op,&type,fields,&options);if(status)return status;
    if(![type isKindOfClass:NSString.class])return errSecParam;
    if (same(type,kSecClassInternetPassword)) options |= MINE_SECRET_CLASS_INTERNET;
    else if (!same(type,kSecClassGenericPassword)) return errSecUnimplemented;
    if(op==MINE_SECRET_UPDATE&&(![(id)updates isKindOfClass:NSDictionary.class]||![(NSDictionary *)updates count]))return errSecParam;
    status=encodeDictionary((id)query,NO,op,fields,&options);if(status)return status;
    if(op==MINE_SECRET_UPDATE){status=encodeDictionary((id)updates,YES,op,fields,&options);if(status)return status;}
    NSMutableData *packet=[NSMutableData data];u32(packet,0x4d534931);u32(packet,op);u32(packet,options);u32(packet,(uint32_t)fields.count);
    for(NSNumber *key in fields){NSDictionary *f=fields[key];NSData *data=f[@"bytes"];u32(packet,key.unsignedIntValue);u32(packet,[f[@"kind"]unsignedIntValue]);u64(packet,data.length);[packet appendData:data];}
    *output=(CFDataRef)[packet copy];*flags=options;return errSecSuccess;
}
OSStatus mineSecDecodeResult(CFDataRef value,uint32_t flags,CFTypeRef *result){
    if(result)*result=NULL;if(![(id)value isKindOfClass:NSData.class]||flags&~MINE_SECRET_FLAGS_MASK)return errSecDecode;
    BOOL internet = (flags & MINE_SECRET_CLASS_INTERNET) != 0;
    const uint8_t *p=[(NSData *)value bytes];NSUInteger size=[(NSData *)value length];
    if(size<8||get32(p)!=0x4d535231)return errSecDecode;
    uint32_t count=get32(p+4);p+=8;size-=8;if(!count||count>size/12)return errSecDecode;
    NSMutableArray *rows=[NSMutableArray array];
    for(uint32_t i=0;i<count;i++){
        if(size<8)return errSecDecode;uint64_t length=get64(p);p+=8;size-=8;if(length<4||length>size)return errSecDecode;
        const uint8_t *end=p+length;uint32_t nf=get32(p);p+=4;NSMutableDictionary *row=[NSMutableDictionary dictionary];
        if(flags&MINE_SECRET_RETURN_ATTRIBUTES)row[(id)kSecClass]=(id)(internet ? kSecClassInternetPassword : kSecClassGenericPassword);
        unsigned seen=0;
        for(uint32_t j=0;j<nf;j++){
            if(end-p<16)return errSecDecode;unsigned key=get32(p),kind=get32(p+4);uint64_t n=get64(p+8);p+=16;
            CFStringRef name = attributeName(key);
            if (!name || !attributeMatchesClass(key, internet) || kind != attributeKind(key) ||
                n > (uint64_t)(end-p) || (seen & (1u<<key))) return errSecDecode;
            seen |= 1u << key;
            id decoded = nil;
            if(kind==MINE_SECRET_UTF8){decoded=[[[NSString alloc]initWithBytes:p length:(NSUInteger)n encoding:NSUTF8StringEncoding]autorelease];if(!decoded)return errSecDecode;}
            else if(kind==MINE_SECRET_BYTES){
                if(key==MINE_SECRET_PERSISTENT_REF &&
                    (n!=MINE_SECRET_REF_SIZE || get32(p)!=mine_secret_reference_tag(flags)))
                    return errSecDecode;
                decoded=[NSData dataWithBytes:p length:(NSUInteger)n];
            }
            else if(kind==MINE_SECRET_BOOLEAN&&n==1&&p[0]<2)decoded=p[0]?@YES:@NO;
            else if(kind==MINE_SECRET_UINT16&&n==2)decoded=@((unsigned short)(p[0] | ((uint16_t)p[1]<<8)));
            else return errSecDecode;
            row[(id)name]=decoded;p+=n;
        }
        if(p!=end)return errSecDecode;size-=length;
        if((flags&MINE_SECRET_RETURN_DATA)&&!row[(id)kSecValueData])return errSecDecode;
        NSData *reference = row[(id)kSecValuePersistentRef];
        if ((flags & (MINE_SECRET_RETURN_PERSISTENT_REF | MINE_SECRET_RETURN_REF)) && !reference)
            return errSecDecode;
        if (flags & MINE_SECRET_RETURN_REF) {
            MinePasswordItem *item = [[[MinePasswordItem alloc] init] autorelease];
            item->persistentReference = [reference retain];
            row[(id)kSecValueRef] = item;
        }
        if (!(flags & MINE_SECRET_RETURN_PERSISTENT_REF)) [row removeObjectForKey:(id)kSecValuePersistentRef];
        uint32_t types = flags & MINE_SECRET_RETURN_MASK;
        if ((types & MINE_SECRET_RETURN_ATTRIBUTES) &&
            (!row[(id)kSecAttrAccount] || !row[(id)(internet ? kSecAttrServer : kSecAttrService)]))
            return errSecDecode;
        if ((types & MINE_SECRET_RETURN_ATTRIBUTES) || (types & (types - 1))) [rows addObject:row];
        else if (types == MINE_SECRET_RETURN_DATA) [rows addObject:row[(id)kSecValueData]];
        else if (types == MINE_SECRET_RETURN_PERSISTENT_REF) [rows addObject:reference];
        else if (types == MINE_SECRET_RETURN_REF) [rows addObject:row[(id)kSecValueRef]];
        else return errSecDecode;
    }
    if(size||(!(flags&MINE_SECRET_MATCH_ALL)&&rows.count!=1))return errSecDecode;
    if(result)*result=(CFTypeRef)((flags&MINE_SECRET_MATCH_ALL)?[rows copy]:[[rows objectAtIndex:0]retain]);return errSecSuccess;
}
