/* SPDX-License-Identifier: MIT -- independently authored policy value objects.
 * Construction, parameter ownership and enumeration do not evaluate trust.
 */
#import <Foundation/Foundation.h>
#import <Security/SecPolicy.h>
#include <Security/oidsalg.h>
#include <Security/cssmapplePriv.h>
#include <string.h>
@interface MineSecPolicy : NSObject {
@public NSString *identifier,*hostname; BOOL server; CFOptionFlags flags;
    NSData *legacy; NSLock *lock;
}
@end
@implementation MineSecPolicy
- (id)init {if((self=[super init]))lock=[[NSLock alloc]init];return self;}
- (void)dealloc {[identifier release];[hostname release];[legacy release];[lock release];[super dealloc];}
@end
@interface MineSecPolicySearch : NSObject {
@public NSArray *policies; NSUInteger index; NSLock *lock;
}
@end
@implementation MineSecPolicySearch
- (id)init {if((self=[super init]))lock=[[NSLock alloc]init];return self;}
- (void)dealloc {[policies release];[lock release];[super dealloc];}
@end
static MineSecPolicy *policy_object(SecPolicyRef reference) {
    id value=(id)reference;
    return value && [value isKindOfClass:MineSecPolicy.class] ? value : nil;
}
static MineSecPolicy *new_policy(NSString *identifier) {
    MineSecPolicy *value=[[MineSecPolicy alloc]init];
    if (!value) return nil;
    value->identifier=[identifier copy];
    if([identifier isEqual:@"1.2.840.113635.100.1.7"])value->flags=1;
    return value;
}
CFTypeID SecPolicyGetTypeID(void) {return (CFTypeID)MineSecPolicy.class;}
SecPolicyRef SecPolicyCreateBasicX509(void) {
    return (SecPolicyRef)new_policy(@"1.2.840.113635.100.1.2");
}
SecPolicyRef SecPolicyCreateSSL(Boolean server,CFStringRef host) {
    if (host && ![(id)host isKindOfClass:NSString.class]) return NULL;
    MineSecPolicy *value=new_policy((id)kSecPolicyAppleSSL);
    if (!value) return NULL;
    value->server=!!server;
    value->hostname=[(id)host copy];
    return (SecPolicyRef)value;
}
SecPolicyRef SecPolicyCreateRevocation(CFOptionFlags options) {
    if (options&~(CFOptionFlags)31) return NULL;
    MineSecPolicy *value=new_policy(@"1.2.840.113635.100.1.21");
    if (!value) return NULL;
    value->flags=options;
    return (SecPolicyRef)value;
}
CFDictionaryRef SecPolicyCopyProperties(SecPolicyRef reference) {
    MineSecPolicy *value=policy_object(reference);
    if (!value) return NULL;
    @autoreleasepool {
        [value->lock lock];
        NSMutableDictionary *properties=[NSMutableDictionary dictionaryWithObject:value->identifier forKey:(id)kSecPolicyOid];
        if ([value->identifier isEqual:(id)kSecPolicyAppleSSL]) {
            [properties setObject:[NSNumber numberWithBool:!value->server] forKey:@"SecPolicyClient"];
            if (value->hostname) [properties setObject:value->hostname forKey:@"SecPolicyName"];
        } else if ([value->identifier isEqual:@"1.2.840.113635.100.1.21"] ||
                   [value->identifier isEqual:@"1.2.840.113635.100.1.7"]) {
            [properties setObject:[NSNumber numberWithUnsignedLong:value->flags] forKey:@"SecPolicyRevocationFlags"];
        }
        CFDictionaryRef result=(CFDictionaryRef)[properties copy];
        [value->lock unlock];
        return result;
    }
}
OSStatus SecPolicySetValue(SecPolicyRef reference,const CSSM_DATA *input) {
    MineSecPolicy *value=policy_object(reference);
    if (!value || !input || (input->Length && !input->Data)) return errSecParam;
    NSString *hostname=nil;
    BOOL ssl=[value->identifier isEqual:(id)kSecPolicyAppleSSL],server=value->server;
    BOOL ocsp=[value->identifier isEqual:@"1.2.840.113635.100.1.7"];
    CFOptionFlags revocation=0;
    if (ssl) {
        struct SSLOptions {uint32_t version,length;const char *name;uint32_t flags;} options={0};
        if (input->Length<offsetof(struct SSLOptions,flags)) return errSecParam;
        memcpy(&options,input->Data,input->Length<sizeof(options)?input->Length:sizeof(options));
        if (options.version>1 || (options.version==1 && input->Length<20) ||
            (options.length && !options.name)) return errSecParam;
        if (options.flags&~1U) return errSecUnimplemented;
        if (options.version==1) server=!(options.flags&1U);
        size_t length=options.length;
        if (length && !options.name[length-1]) --length;
        if (length) {
            if (memchr(options.name,0,length)) return errSecParam;
            hostname=[[NSString alloc]initWithBytes:options.name length:length encoding:NSUTF8StringEncoding];
            if (!hostname) return errSecParam;
        }
    } else if(ocsp) {
        CSSM_APPLE_TP_OCSP_OPTIONS options;
        if(input->Length!=sizeof(options))return errSecParam;
        memcpy(&options,input->Data,sizeof(options));
        if(options.Version!=CSSM_APPLE_TP_OCSP_OPTS_VERSION || (options.Flags&~255U))return errSecParam;
        // Optional responders and nonce transactions need an online OCSP
        // provider. The implemented path verifies supplied signed responses.
        if(options.LocalResponder || options.LocalResponderCert ||
           (options.Flags&(CSSM_TP_ACTION_OCSP_REQUIRE_IF_RESP_PRESENT|CSSM_TP_OCSP_GEN_NONCE|CSSM_TP_OCSP_REQUIRE_RESP_NONCE)))
            return errSecUnimplemented;
        revocation=1;
        if(options.Flags&CSSM_TP_ACTION_OCSP_REQUIRE_PER_CERT)revocation|=8;
        if(options.Flags&CSSM_TP_ACTION_OCSP_DISABLE_NET)revocation|=16;
        // This provider keeps no OCSP cache, so disabled cache reads/writes
        // already hold. OCSP_SUFFICIENT is honored by positive OCSP results.
    }
    NSData *copy=[[NSData alloc]initWithBytes:input->Data length:input->Length];
    if (!copy) {[hostname release];return errSecAllocate;}
    [value->lock lock];
    [value->legacy release];value->legacy=copy;
    if (ssl) {[value->hostname release];value->hostname=hostname;value->server=server;}
    if (ocsp)value->flags=revocation;
    [value->lock unlock];
    return errSecSuccess;
}
static BOOL oid_equal(const CSSM_OID *a,const CSSM_OID *b) {
    return a && a->Data && a->Length==b->Length && !memcmp(a->Data,b->Data,a->Length);
}
OSStatus SecPolicySearchCreate(CSSM_CERT_TYPE type,const CSSM_OID *oid,
    const CSSM_DATA *options,SecPolicySearchRef *result) {
    if (!result) return errSecParam;
    *result=NULL;
    if (type<1 || type>3 || (oid && (!oid->Data || !oid->Length)) ||
        (options && options->Length && !options->Data)) return errSecParam;
    @autoreleasepool {
        NSMutableArray *policies=[NSMutableArray array];
        const struct {const CSSM_OID *oid;NSString *identifier;} choices[]={
            {&CSSMOID_APPLE_TP_REVOCATION_CRL,@"1.2.840.113635.100.1.6"},
            {&CSSMOID_APPLE_TP_REVOCATION_OCSP,@"1.2.840.113635.100.1.7"}
        };
        for (unsigned i=0;i<2;i++) if (!oid || oid_equal(oid,choices[i].oid)) {
            MineSecPolicy *value=new_policy(choices[i].identifier);
            if (!value) return errSecAllocate;
            if (options) {
                OSStatus status=SecPolicySetValue((SecPolicyRef)value,options);
                if (status) {[value release];return status;}
            }
            [policies addObject:value];[value release];
        }
        if (!policies.count) return errSecPolicyNotFound;
        MineSecPolicySearch *search=[[MineSecPolicySearch alloc]init];
        if (!search) return errSecAllocate;
        search->policies=[policies copy];
        *result=(SecPolicySearchRef)search;
        return errSecSuccess;
    }
}
OSStatus SecPolicySearchCopyNext(SecPolicySearchRef reference,SecPolicyRef *result) {
    if (!result) return errSecParam;
    *result=NULL;
    id object=(id)reference;
    if (!object || ![object isKindOfClass:MineSecPolicySearch.class]) return errSecInvalidSearchRef;
    MineSecPolicySearch *search=object;
    [search->lock lock];
    if (search->index>=search->policies.count) {[search->lock unlock];return errSecPolicyNotFound;}
    *result=(SecPolicyRef)[[search->policies objectAtIndex:search->index++]retain];
    [search->lock unlock];
    return errSecSuccess;
}

const CFStringRef kSecPolicyClient=CFSTR("SecPolicyClient");
