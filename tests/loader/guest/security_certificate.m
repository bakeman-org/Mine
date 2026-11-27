/* SPDX-License-Identifier: MIT -- ordinary public objects/ownership and failures. */
#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#import <Security/Security.h>
#include <string.h>
#include <stdlib.h>
#include <stdio.h>
#include "security-certificate-der.h"
static int checks,failed;
#define CHECK(x) do {checks++;if(!(x)){failed++;fprintf(stderr,"failed %d: %s\n",__LINE__,#x);}} while(0)
static int item(const unsigned char **cursor,const unsigned char *end,unsigned char tag,
                const unsigned char **bytes,size_t *size) {
    const unsigned char *p=*cursor;
    if(p>=end || *p++!=tag || p>=end)return 0;
    size_t n=*p++;
    if(n&128){unsigned count=n&127;n=0;if(!count||count>sizeof(n)||(size_t)(end-p)<count)return 0;while(count--)n=(n<<8)|*p++;}
    if(n>(size_t)(end-p))return 0;
    *bytes=p;*size=n;*cursor=p+n;return 1;
}
int main(void){@autoreleasepool{
    CHECK(sizeof(CSSM_X509_NAME)==16 && sizeof(CSSM_X509_RDN)==16 && sizeof(CSSM_X509_TYPE_VALUE_PAIR)==40);
    unsigned char *owned=malloc(sizeof(certificate_der));memcpy(owned,certificate_der,sizeof(certificate_der));
    CSSM_DATA der={sizeof(certificate_der),owned};SecCertificateRef certificate=NULL,duplicate=NULL;
    CHECK(SecCertificateCreateFromData(&der,3,2,&certificate)==0 && certificate);free(owned);
    der=(CSSM_DATA){sizeof(certificate_der),(uint8_t *)certificate_der};
    CHECK(SecCertificateCreateFromData(&der,3,3,&duplicate)==0 && duplicate);
    if(!certificate||!duplicate)return 1;
    CHECK(CFGetTypeID(certificate)==SecCertificateGetTypeID());
    CHECK(CFEqual(certificate,duplicate) && [(id)certificate hash]==[(id)duplicate hash]);
    CHECK(!CFEqual(certificate,CFSTR("other")));
    CSSM_DATA borrowed={0,NULL};CHECK(SecCertificateGetData(certificate,&borrowed)==0 && borrowed.Length==sizeof(certificate_der) && !memcmp(borrowed.Data,certificate_der,sizeof(certificate_der)));
    CFDataRef copy=SecCertificateCopyData(certificate);CHECK(copy && CFGetTypeID(copy)==CFDataGetTypeID() && CFDataGetLength(copy)==sizeof(certificate_der));
    const CSSM_X509_NAME *subject=NULL;
    CHECK(SecCertificateGetSubject(certificate,&subject)==0 && subject && subject->numberOfRDNs==1);
    CHECK(subject->RelativeDistinguishedName[0].numberOfPairs==1);
    const CSSM_X509_TYPE_VALUE_PAIR *pair=subject->RelativeDistinguishedName[0].AttributeTypeAndValue;
    const unsigned char common_name[]={0x55,4,3};
    CHECK(pair->type.Length==3 && !memcmp(pair->type.Data,common_name,3));
    CHECK(pair->value.Length==strlen("Mine CSSM source fixture") && !memcmp(pair->value.Data,"Mine CSSM source fixture",pair->value.Length));
    CSSM_CL_HANDLE cl=0;CHECK(SecCertificateGetCLHandle(certificate,&cl)==0 && cl);
    CSSM_HANDLE cached=0;CHECK(CSSM_CL_CertCache(cl,&borrowed,&cached)==0 && cached);CHECK(CSSM_CL_CertAbortCache(cl,cached)==0);
    CFErrorRef error=NULL;CFDataRef issuer=SecCertificateCopyNormalizedIssuerContent(certificate,&error);
    CHECK(issuer && !error);
    if(issuer){
        const unsigned char *p=CFDataGetBytePtr(issuer),*end=p+CFDataGetLength(issuer),*set,*sequence,*oid,*value;size_t ns,nq,no,nv;
        CHECK(item(&p,end,0x31,&set,&ns) && p==end);
        p=set;CHECK(item(&p,set+ns,0x30,&sequence,&nq) && p==set+ns);
        p=sequence;CHECK(item(&p,sequence+nq,6,&oid,&no) && no==3 && !memcmp(oid,common_name,3));
        CHECK(item(&p,sequence+nq,12,&value,&nv) && p==sequence+nq && nv==strlen("MINE CSSM SOURCE FIXTURE") && !memcmp(value,"MINE CSSM SOURCE FIXTURE",nv));
        CFRelease(issuer);
    }
    error=NULL;CHECK(!SecCertificateCopyNormalizedIssuerContent(NULL,&error) && error && CFGetTypeID(error)==CFErrorGetTypeID() && [(NSError *)error code]==errSecInvalidCertificateRef);if(error)CFRelease(error);
    SecCertificateRef bad=(void *)1;CSSM_DATA truncated={sizeof(certificate_der)-1,(uint8_t *)certificate_der};
    CHECK(SecCertificateCreateFromData(&truncated,3,3,&bad)==errSecDecode && !bad);
    CHECK(SecCertificateCreateFromData(&der,99,3,&bad)==errSecUnknownFormat && !bad);
    CHECK(SecCertificateCreateFromData(&der,3,99,&bad)==errSecUnknownFormat && !bad);
    CHECK(SecCertificateGetData(NULL,&borrowed)==errSecInvalidCertificateRef && !borrowed.Data && !borrowed.Length);
    CHECK(SecCertificateGetSubject(NULL,&subject)==errSecInvalidCertificateRef && !subject);
    CHECK(SecCertificateGetCLHandle(NULL,&cl)==errSecInvalidCertificateRef && !cl);
    CFRetain(certificate);CFRelease(certificate);CFDataRef retainedCopy=SecCertificateCopyData(certificate);CHECK(retainedCopy!=NULL);if(retainedCopy)CFRelease(retainedCopy);
    CFRelease(certificate);CFRelease(duplicate);CHECK(!memcmp(CFDataGetBytePtr(copy),certificate_der,sizeof(certificate_der)));CFRelease(copy);
    const struct {CFStringRef key;const char *value;} keys[]={
        {kSecAttrSubject,"subj"},{kSecClass,"class"},{kSecClassCertificate,"cert"},{kSecMatchLimit,"m_Limit"},
        {kSecMatchLimitAll,"m_LimitAll"},{kSecMatchSearchList,"m_SearchList"},{kSecReturnRef,"r_Ref"},
        {kSecPolicyOid,"SecPolicyOid"},{kSecPolicyAppleSSL,"1.2.840.113635.100.1.3"}
    };
    for(unsigned i=0;i<sizeof(keys)/sizeof(keys[0]);i++)CHECK(CFGetTypeID(keys[i].key)==CFStringGetTypeID() && [(id)keys[i].key isEqual:[NSString stringWithUTF8String:keys[i].value]]);
    NSMutableString *host=[NSMutableString stringWithString:@"example.test"];
    SecPolicyRef policy=SecPolicyCreateSSL(YES,(CFStringRef)host);[host setString:@"changed.test"];
    CHECK(policy && CFGetTypeID(policy)==SecPolicyGetTypeID());
    CFDictionaryRef properties=SecPolicyCopyProperties(policy);
    CHECK(properties && [[(NSDictionary *)properties objectForKey:(id)kSecPolicyOid]isEqual:(id)kSecPolicyAppleSSL]);
    CHECK([[(NSDictionary *)properties objectForKey:@"SecPolicyName"]isEqual:@"example.test"] && ![[(NSDictionary *)properties objectForKey:@"SecPolicyClient"]boolValue]);CFRelease(properties);CFRelease(policy);
    policy=SecPolicyCreateRevocation(19);properties=SecPolicyCopyProperties(policy);
    CHECK(policy && [[(NSDictionary *)properties objectForKey:@"SecPolicyRevocationFlags"]unsignedLongValue]==19);CFRelease(properties);CFRelease(policy);
    CHECK(!SecPolicyCreateRevocation((CFOptionFlags)1<<20));
    SecPolicySearchRef search=NULL;CSSM_DATA options={4,(uint8_t *)"test"};
    CHECK(SecPolicySearchCreate(3,&CSSMOID_APPLE_TP_REVOCATION_CRL,&options,&search)==0 && search);
    policy=NULL;CHECK(SecPolicySearchCopyNext(search,&policy)==0 && policy);
    SecPolicyRef exhausted=(void *)1;CHECK(SecPolicySearchCopyNext(search,&exhausted)==errSecPolicyNotFound && !exhausted);
    CFRelease(search);properties=SecPolicyCopyProperties(policy);CHECK([[(NSDictionary *)properties objectForKey:(id)kSecPolicyOid]isEqual:@"1.2.840.113635.100.1.6"]);CFRelease(properties);CFRelease(policy);
    CHECK(SecPolicySearchCreate(3,&CSSMOID_MD5WithRSA,NULL,&search)==errSecPolicyNotFound && !search);
    CFTypeRef result=(void *)1;CHECK(SecItemCopyMatching((CFDictionaryRef)@{(id)kSecClass:(id)kSecClassCertificate},&result)==errSecUnimplemented && !result);
    CHECK(SecItemCopyMatching((CFDictionaryRef)CFSTR("bad"),&result)==errSecParam && !result);
    CFArrayRef list=(void *)1;CHECK(SecKeychainCopySearchList(&list)==errSecUnimplemented && !list);
    SecKeychainRef keychain=(void *)1;CHECK(SecKeychainOpen("/tmp/mine-no-keychain",&keychain)==errSecNoSuchKeychain && !keychain);
    SecTrustRef trust=(void *)1;CHECK(SecTrustCreateWithCertificates(CFSTR("not-a-certificate"),NULL,&trust)==errSecParam && !trust);
    SecCertificateRef trustCertificate=NULL;CHECK(SecCertificateCreateFromData(&der,3,3,&trustCertificate)==0);CHECK(SecTrustCreateWithCertificates(trustCertificate,NULL,&trust)==0 && trust);CFRelease(trustCertificate);
    CHECK(SecTrustGetCertificateCount(trust)==1);CFRelease(trust);
    SecTrustResultType verdict=1;CHECK(SecTrustEvaluate(NULL,&verdict)==errSecParam && verdict==kSecTrustResultInvalid);
    list=(void *)1;CHECK(SecTrustSettingsCopyCertificates(0,&list)==errSecNoTrustSettings && !list);
    CHECK(SecTrustSettingsCopyCertificates(99,&list)==errSecParam && !list);
    printf("Security certificate/policy: checks=%d failed=%d\n",checks,failed);return failed?1:0;
}}
