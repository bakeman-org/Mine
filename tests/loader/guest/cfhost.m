/* SPDX-License-Identifier: MIT -- real localhost DNS and Darwin sockaddr ownership. */
#import <CFNetwork/CFNetwork.h>
#import <Foundation/Foundation.h>
#include <netinet/in.h>
#include <errno.h>
#include <stdio.h>
static unsigned checks;
#define CHECK(x) do { ++checks; if (!(x)) { fprintf(stderr,"cfhost:%d %s\n",__LINE__,#x); return 1; } } while(0)
int main(void) { @autoreleasepool {
    CHECK(!CFHostCreateWithName(NULL,NULL));
    CHECK(!CFHostCreateWithName(NULL,CFSTR("")));
    CHECK(!CFHostCreateWithAddress(NULL,(CFDataRef)[NSData dataWithBytes:"x" length:1]));
    CFHostRef host=CFHostCreateWithName(NULL,CFSTR("localhost"));
    CHECK(host && CFGetTypeID(host)==CFHostGetTypeID());
    Boolean resolved=1;
    CHECK(!CFHostGetAddressing(host,&resolved) && !resolved);
    CFStreamError error={99,99};
    CHECK(CFHostStartInfoResolution(host,kCFHostAddresses,&error));
    CHECK(!error.domain && !error.error);
    NSArray *addresses=(NSArray *)CFHostGetAddressing(host,&resolved);
    CHECK(resolved && addresses.count);
    BOOL loopback=NO;
    for (NSData *data in addresses) {
        const struct sockaddr *address=data.bytes;
        CHECK(data.length>=sizeof(*address) && address->sa_len==data.length);
        if (address->sa_family==AF_INET) {
            CHECK(data.length==sizeof(struct sockaddr_in));
            const struct sockaddr_in *v4=(const void *)address;
            loopback|=((const unsigned char *)&v4->sin_addr)[0]==127;
        } else if (address->sa_family==AF_INET6) {
            CHECK(data.length==sizeof(struct sockaddr_in6));
            loopback|=IN6_IS_ADDR_LOOPBACK(&((const struct sockaddr_in6 *)address)->sin6_addr);
        } else CHECK(0);
    }
    CHECK(loopback);
    CFHostRef copy=CFHostCreateCopy(NULL,host);
    CHECK(copy && copy!=host && [(id)CFHostGetAddressing(copy,NULL) isEqual:addresses]);
    CFHostRef addressHost=CFHostCreateWithAddress(NULL,(CFDataRef)addresses.firstObject);
    CHECK(addressHost && CFHostStartInfoResolution(addressHost,kCFHostAddresses,&error));
    CFRelease(host);
    CHECK([(id)CFHostGetAddressing(copy,NULL) count]>0);
    CHECK(CFHostStartInfoResolution(addressHost,kCFHostNames,&error));
    CHECK([(id)CFHostGetNames(addressHost,&resolved) count]>0 && resolved);
    CHECK(!CFHostStartInfoResolution(copy,kCFHostReachability,&error));
    CHECK(error.domain==kCFStreamErrorDomainPOSIX && error.error==ENOTSUP);
    CFHostCancelInfoResolution(copy,kCFHostAddresses);
    CFRelease(copy); CFRelease(addressHost);
    host=CFHostCreateWithName(NULL,CFSTR("invalid host/name"));
    CHECK(!CFHostStartInfoResolution(host,kCFHostAddresses,&error));
    CHECK(error.domain==kCFStreamErrorDomainNetDB && error.error);
    CHECK(!CFHostGetAddressing(host,&resolved) && !resolved);
    CFRelease(host);
    CHECK([(id)kCFStreamSSLPeerName isEqual:@"kCFStreamSSLPeerName"]);
    CHECK([(id)kCFStreamSocketSecurityLevelNegotiatedSSL isEqual:@"kCFStreamSocketSecurityLevelNegotiatedSSL"]);
    printf("cfhost: %u checks, actual DNS addresses, reverse lookup, ownership and resolver errors\n",checks);
    return 0;
} }
