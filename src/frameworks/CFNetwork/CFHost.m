/* SPDX-License-Identifier: MIT -- actual Darwin socket-address DNS resolution.
 * Sync name/address resolution and cancellation generations; no invented reachability. */
#import <CFNetwork/CFHost.h>
#import <Foundation/Foundation.h>
#include <netdb.h>
#include <errno.h>
#include <string.h>
const SInt32 kCFStreamErrorDomainNetDB=12;
@interface MineCFHost : NSObject {
@public NSString *name;NSArray *addresses,*names;BOOL resolving;uint64_t generation;CFHostInfoType resolvingType;
}
@end
@implementation MineCFHost
- (void)dealloc {[name release];[addresses release];[names release];[super dealloc];}
@end
CFTypeID CFHostGetTypeID(void) {return (CFTypeID)MineCFHost.class;}
CFHostRef CFHostCreateWithName(CFAllocatorRef allocator,CFStringRef value) {
    (void)allocator;
    if(![(id)value isKindOfClass:NSString.class]||![(NSString *)value length])return NULL;
    MineCFHost *host=[MineCFHost new];host->name=[(NSString *)value copy];host->names=[@[host->name]retain];return (CFHostRef)host;
}
CFHostRef CFHostCreateWithAddress(CFAllocatorRef allocator,CFDataRef value) {
    (void)allocator;
    if(![(id)value isKindOfClass:NSData.class])return NULL;
    const struct sockaddr *address=[(NSData *)value bytes];NSUInteger size=[(NSData *)value length];
    if(size<sizeof(struct sockaddr)||address->sa_len>size||address->sa_len<sizeof(struct sockaddr))return NULL;
    MineCFHost *host=[MineCFHost new];NSData *copy=[(NSData *)value copy];host->addresses=[@[copy]copy];[copy release];return (CFHostRef)host;
}
CFHostRef CFHostCreateCopy(CFAllocatorRef allocator,CFHostRef reference) {
    (void)allocator;if(![(id)reference isKindOfClass:MineCFHost.class])return NULL;
    MineCFHost *source=(MineCFHost *)reference,*host=[MineCFHost new];
    @synchronized(source){host->name=[source->name copy];host->addresses=[source->addresses copy];host->names=[source->names copy];}return (CFHostRef)host;
}
Boolean CFHostStartInfoResolution(CFHostRef reference,CFHostInfoType type,CFStreamError *error) {
    if(error)*error=(CFStreamError){0,0};
    if(![(id)reference isKindOfClass:MineCFHost.class]||(type!=kCFHostAddresses&&type!=kCFHostNames)){
        if(error)*error=(CFStreamError){kCFStreamErrorDomainPOSIX,type==kCFHostReachability?ENOTSUP:EINVAL};return 0;
    }
    MineCFHost *host=(MineCFHost *)reference;uint64_t generation;NSString *query=nil;NSData *address=nil;
    @synchronized(host){
        if(host->resolving){if(error)*error=(CFStreamError){kCFStreamErrorDomainPOSIX,EBUSY};return 0;}
        host->resolving=YES;host->resolvingType=type;generation=++host->generation;query=[host->name retain];address=[[host->addresses firstObject]retain];
    }
    NSMutableArray *result=[NSMutableArray array];int status=0,systemError=0;
    if(type==kCFHostAddresses) {
        if(!query){if(address)[result addObject:address];else status=EAI_NONAME;}
        else {
            struct addrinfo hints={0},*list=NULL;hints.ai_family=AF_UNSPEC;hints.ai_socktype=SOCK_STREAM;
            status=getaddrinfo(query.UTF8String,NULL,&hints,&list);if(status==EAI_SYSTEM)systemError=errno;
            if(!status)for(struct addrinfo *entry=list;entry;entry=entry->ai_next){
                if(!entry->ai_addr||!entry->ai_addrlen)continue;
                NSData *data=[NSData dataWithBytes:entry->ai_addr length:entry->ai_addrlen];if(![result containsObject:data])[result addObject:data];
            }
            if(list)freeaddrinfo(list);
        }
    } else if(query) [result addObject:query];
    else if(address) {
        char buffer[1025];status=getnameinfo(address.bytes,(socklen_t)address.length,buffer,sizeof(buffer),NULL,0,NI_NAMEREQD);if(status==EAI_SYSTEM)systemError=errno;
        if(!status){NSString *resolved=[NSString stringWithUTF8String:buffer];if(resolved)[result addObject:resolved];else status=EAI_FAIL;}
    } else status=EAI_NONAME;
    [query release];[address release];BOOL success=!status&&result.count;
    @synchronized(host){
        if(host->generation!=generation){if(error)*error=(CFStreamError){kCFStreamErrorDomainPOSIX,ECANCELED};return 0;}
        host->resolving=NO;
        NSArray **slot=type==kCFHostAddresses?&host->addresses:&host->names;
        [*slot release];*slot=success?[result copy]:nil;
    }
    if(!success&&error)*error=(CFStreamError){status==EAI_SYSTEM?kCFStreamErrorDomainPOSIX:kCFStreamErrorDomainNetDB,status==EAI_SYSTEM?systemError:status?:EAI_NODATA};
    return success;
}
void CFHostCancelInfoResolution(CFHostRef reference,CFHostInfoType type) {
    if(![(id)reference isKindOfClass:MineCFHost.class])return;MineCFHost *host=(MineCFHost *)reference;
    @synchronized(host){if(host->resolving&&host->resolvingType==type){++host->generation;host->resolving=NO;}}
}
CFArrayRef CFHostGetAddressing(CFHostRef reference,Boolean *resolved) {
    if(resolved)*resolved=0;if(![(id)reference isKindOfClass:MineCFHost.class])return NULL;MineCFHost *host=(MineCFHost *)reference;
    @synchronized(host){if(resolved)*resolved=host->addresses!=nil;return (CFArrayRef)host->addresses;}
}
CFArrayRef CFHostGetNames(CFHostRef reference,Boolean *resolved) {
    if(resolved)*resolved=0;if(![(id)reference isKindOfClass:MineCFHost.class])return NULL;MineCFHost *host=(MineCFHost *)reference;
    @synchronized(host){if(resolved)*resolved=host->names!=nil;return (CFArrayRef)host->names;}
}
