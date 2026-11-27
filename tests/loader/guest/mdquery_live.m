/* SPDX-License-Identifier: MIT */
#include "cocoa_check.h"
#import <Foundation/Foundation.h>
#include <CoreServices/Metadata.h>
#include <fcntl.h>
#include <pthread.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
    pthread_t owner;
    NSUInteger finished, updates, added, changed, removed;
} QueryEvents;

static void note(CFNotificationCenterRef center, void *info, CFStringRef name,
                 const void *query, CFDictionaryRef details) {
    QueryEvents *events = info;
    CHECK(pthread_equal(events->owner,pthread_self()));
    if (CFEqual(name,kMDQueryDidFinishNotification)) {
        CHECK(MDQueryIsGatheringComplete((MDQueryRef)query));
        ++events->finished;
        return;
    }
    CHECK(events->finished == 1);
    ++events->updates;
    NSArray *added = [(NSDictionary *)details objectForKey:(NSString *)kMDQueryUpdateAddedItems];
    NSArray *changed = [(NSDictionary *)details objectForKey:(NSString *)kMDQueryUpdateChangedItems];
    NSArray *removed = [(NSDictionary *)details objectForKey:(NSString *)kMDQueryUpdateRemovedItems];
    events->added += added.count;
    events->changed += changed.count;
    events->removed += removed.count;
    for (NSArray *group in @[added,changed,removed])
        for (id item in group) CHECK(CFGetTypeID(item)==MDItemGetTypeID());
}

static void pump(NSTimeInterval duration) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:duration];
    do {
        @autoreleasepool {
            CFRunLoopRunInMode(kCFRunLoopDefaultMode,.01,YES);
            usleep(1000);
        }
    } while (limit.timeIntervalSinceNow>0);
}

static void waitFor(BOOL (^condition)(void)) {
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:4];
    while (!condition() && limit.timeIntervalSinceNow > 0) pump(.01);
    CHECK(condition());
}

static void writeText(NSString *path,const char *bytes) {
    int fd=open(path.fileSystemRepresentation,O_WRONLY|O_CREAT|O_TRUNC,0600);
    CHECK(fd>=0);
    CHECK(write(fd,bytes,strlen(bytes))==(ssize_t)strlen(bytes));
    CHECK(!close(fd));
}

static NSString *nameAt(MDQueryRef query, CFIndex index) {
    MDItemRef item=(MDItemRef)MDQueryGetResultAtIndex(query,index);
    return item ? [(id)MDItemCopyAttribute(item,kMDItemFSName) autorelease] : nil;
}

static MDQueryRef makeQuery(NSString *directory) {
    NSArray *keys=@[(NSString *)kMDItemFSName];
    MDQueryRef query=MDQueryCreate(NULL, CFSTR("kMDItemFSName == '*.match'"), (CFArrayRef)keys,(CFArrayRef)keys);
    CHECK(query);
    MDQuerySetSearchScope(query,(CFArrayRef)@[directory],0);
    return query;
}

int main(void) {
    @autoreleasepool {
        char directory[]="/tmp/mine-mdquery-XXXXXX";
        CHECK(mkdtemp(directory));
        NSString *root=[NSString stringWithUTF8String:directory];
        NSString *first=[root stringByAppendingPathComponent:@"initial.match"];
        NSString *next=[root stringByAppendingPathComponent:@"added.match"];
        NSString *renamed=[root stringByAppendingPathComponent:@"added.txt"];
        writeText(first,"base");
        writeText([root stringByAppendingPathComponent:@".hidden.match"],"hidden");
        __block QueryEvents events={.owner=pthread_self()};
        CFNotificationCenterRef center=CFNotificationCenterGetLocalCenter();
        MDQueryRef query=makeQuery(root);
        CFNotificationCenterAddObserver(center,&events,note,kMDQueryDidFinishNotification,query,0);
        CFNotificationCenterAddObserver(center,&events,note,kMDQueryDidUpdateNotification,query,0);
        CHECK(MDQueryExecute(query,kMDQueryWantsUpdates));
        waitFor(^BOOL{ return events.finished==1; });
        CHECK(MDQueryGetResultCount(query)==1 && [nameAt(query,0) isEqual:@"initial.match"]);
        CFTypeRef preserved=CFRetain(MDQueryGetResultAtIndex(query,0));
        writeText(next,"new");
        waitFor(^BOOL{ return events.added>=1 && MDQueryGetResultCount(query)==2; });
        CHECK([nameAt(query,0) isEqual:@"added.match"] && MDQueryGetResultAtIndex(query,1)==preserved);
        NSArray *values=[(id)MDQueryCopyValuesOfAttribute(query,kMDItemFSName) autorelease];
        CHECK(values.count==2 && [values containsObject:@"added.match"]);
        writeText(next,"contents changed");
        waitFor(^BOOL{ return events.changed>=1; });
        MDItemRef modified=(MDItemRef)MDQueryGetResultAtIndex(query,0);
        NSNumber *size=[(id)MDItemCopyAttribute(modified,kMDItemFSSize) autorelease];
        CHECK(size.integerValue==(NSInteger)strlen("contents changed"));
        CHECK(MDQueryGetResultAtIndex(query,1)==preserved);
        CFRelease(preserved);

        MDQueryDisableUpdates(query);
        MDQueryDisableUpdates(query);
        CHECK(!rename(next.fileSystemRepresentation,renamed.fileSystemRepresentation));
        NSUInteger updates=events.updates;
        pump(.2);
        CHECK(events.updates==updates&&MDQueryGetResultCount(query)==2);
        MDQueryEnableUpdates(query);
        pump(.15);
        CHECK(events.updates==updates&&MDQueryGetResultCount(query)==2);
        MDQueryEnableUpdates(query);
        waitFor(^BOOL{ return events.removed>=1 && MDQueryGetResultCount(query)==1; });

        NSString *outside=[root stringByAppendingPathComponent:@"tree-start"];
        NSString *inside=[root stringByAppendingPathComponent:@"tree-end"];
        CHECK(!mkdir(outside.fileSystemRepresentation,0700));
        writeText([outside stringByAppendingPathComponent:@"tree.match"],"tree");
        CHECK(!rename(outside.fileSystemRepresentation,inside.fileSystemRepresentation));
        waitFor(^BOOL{ return MDQueryGetResultCount(query)==2; });
        CHECK([nameAt(query,1) isEqual:@"tree.match"]);
        CHECK(unlink([inside stringByAppendingPathComponent:@"tree.match"].fileSystemRepresentation)==0);
        CHECK(!rmdir(inside.fileSystemRepresentation));
        waitFor(^BOOL{ return MDQueryGetResultCount(query)==1; });

        MDQueryStop(query);
        updates=events.updates;
        writeText(next,"ignored after stop");
        pump(.15);
        CHECK(MDQueryGetResultCount(query)==1&&events.updates==updates);
        CHECK(!MDQueryExecute(query,kMDQueryWantsUpdates));
        CFNotificationCenterRemoveObserver(center,&events,NULL,query);
        CFRelease(query);

        query=makeQuery(root);
        CHECK(MDQueryExecute(query,kMDQuerySynchronous|kMDQueryWantsUpdates));
        CHECK(MDQueryIsGatheringComplete(query)&&MDQueryGetResultCount(query)==2);
        CHECK(!unlink(next.fileSystemRepresentation));
        waitFor(^BOOL{ return MDQueryGetResultCount(query)==1; });
        CFRelease(query);
        CHECK([NSFileManager.defaultManager removeItemAtPath:root error:NULL]);
        puts("MDQuery delivered live file and directory changes, stable results, nested update suppression and stop");

        CHECK(!mkdir(root.fileSystemRepresentation,0700));
        NSString *text = [root stringByAppendingPathComponent:@"notes.txt"];
        writeText(text,"empty payload");
        query = MDQueryCreate(NULL,CFSTR("kMDItemTextContent == '*payload42*'"),NULL,NULL);
        CHECK(query);
        MDQuerySetSearchScope(query,(CFArrayRef)@[root],0);
        CHECK(MDQueryExecute(query,kMDQuerySynchronous|kMDQueryWantsUpdates));
        CHECK(MDQueryGetResultCount(query)==0);
        writeText(text,"new payload42");
        waitFor(^BOOL{ return MDQueryGetResultCount(query)==1; });
        CHECK([nameAt(query,0) isEqual:@"notes.txt"]);
        CHECK(!MDItemCopyAttribute((MDItemRef)MDQueryGetResultAtIndex(query,0),kMDItemTextContent));
        writeText(text,"new payload43");
        waitFor(^BOOL{ return MDQueryGetResultCount(query)==0; });
        writeText(text,"old payload42");
        waitFor(^BOOL{ return MDQueryGetResultCount(query)==1; });
        CHECK(!unlink(text.fileSystemRepresentation));
        waitFor(^BOOL{ return MDQueryGetResultCount(query)==0; });
        CFRelease(query);
        CHECK([NSFileManager.defaultManager removeItemAtPath:root error:NULL]);
        puts("MDQuery delivered live results as the searchable text changed");
    }
    return 0;
}
