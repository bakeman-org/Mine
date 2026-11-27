/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <CoreServices/Metadata.h>
#include <string.h>

int main(int argc, char **argv) {
    CHECK(argc == 4);
    @autoreleasepool {
        NSString *kind = [NSString stringWithUTF8String:argv[1]];
        NSString *path = [NSString stringWithUTF8String:argv[2]];
        NSString *predicate = [NSString stringWithUTF8String:argv[3]];
        NSArray *scope;
        if ([kind isEqual:@"explicit"]) scope = @[path];
        else if ([kind isEqual:@"local"]) scope = @[(NSString *)kMDQueryScopeComputerIndexed];
        else if ([kind isEqual:@"network"]) scope = @[(NSString *)kMDQueryScopeNetworkIndexed];
        else scope = @[(NSString *)kMDQueryScopeAllIndexed];
        NSArray *sorting = @[(NSString *)kMDItemPath];
        MDQueryRef query = MDQueryCreate(NULL,(CFStringRef)predicate,NULL,(CFArrayRef)sorting);
        CHECK(query);
        MDQuerySetSearchScope(query,(CFArrayRef)scope,0);
        CHECK(MDQueryExecute(query,kMDQuerySynchronous));
        CHECK(MDQueryIsGatheringComplete(query));
        for (CFIndex i = 0; i < MDQueryGetResultCount(query); ++i) {
            MDItemRef item = (MDItemRef)MDQueryGetResultAtIndex(query,i);
            CHECK(!MDItemCopyAttribute(item,kMDItemTextContent));
            NSString *candidate = [(id)MDItemCopyAttribute(item,kMDItemPath) autorelease];
            NSNumber *size = [(id)MDItemCopyAttribute(item,kMDItemFSSize) autorelease];
            printf("%s\t%llu\n",candidate.UTF8String,size.unsignedLongLongValue);
        }
        CFRelease(query);
    }
    return 0;
}
