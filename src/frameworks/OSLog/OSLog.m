/* SPDX-License-Identifier: MIT -- OSLog framework backed by Mine's process os_log ring buffer. */
#import <OSLog/OSLog.h>
#include <stdlib.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <unistd.h>

typedef struct {
    double wallTime;
    uint64_t activityID;
    uint64_t threadID;
    uint8_t logType;
    char subsystem[128];
    char category[128];
    char message[512];
} MineOSLogRecord;

extern size_t mine_os_log_copy_records(void *outBuffer, size_t maxRecords);

NSErrorDomain const OSLogErrorDomain = @"OSLogErrorDomain";

static OSLogEntryLogLevel mapLogLevel(uint8_t t) {
    switch (t) {
    case 2: return OSLogEntryLogLevelDebug;
    case 1: return OSLogEntryLogLevelInfo;
    case 0: return OSLogEntryLogLevelNotice;
    case 16: return OSLogEntryLogLevelError;
    case 17: return OSLogEntryLogLevelFault;
    default: return OSLogEntryLogLevelUndefined;
    }
}

static NSString *copyLogString(const char *text) {
    return [[NSString alloc] initWithUTF8String:text] ?: [@"�" retain];
}

@interface OSLogPosition () {
@public
    NSDate *_date;
}
- (instancetype)initWithDate:(NSDate *)date;
@end

@implementation OSLogPosition
- (instancetype)initWithDate:(NSDate *)date {
    if ((self = [super init])) _date = [date retain];
    return self;
}
- (void)dealloc { [_date release]; [super dealloc]; }
@end

@interface OSLogEntry () {
@public
    NSString *_composedMessage;
    NSDate *_date;
    OSLogEntryStoreCategory _storeCategory;
}
@end
@implementation OSLogEntry
@synthesize composedMessage = _composedMessage, date = _date, storeCategory = _storeCategory;
- (void)dealloc { [_composedMessage release]; [_date release]; [super dealloc]; }
@end

@interface OSLogEntryLog () {
@public
    os_activity_id_t _activityIdentifier;
    NSString *_process;
    pid_t _processIdentifier;
    NSString *_sender;
    uint64_t _threadIdentifier;
    NSString *_category;
    NSString *_subsystem;
    OSLogEntryLogLevel _level;
}
@end
@implementation OSLogEntryLog
@synthesize activityIdentifier = _activityIdentifier, process = _process,
            processIdentifier = _processIdentifier, sender = _sender,
            threadIdentifier = _threadIdentifier, category = _category,
            subsystem = _subsystem, level = _level;
- (void)dealloc {
    [_process release]; [_sender release]; [_category release]; [_subsystem release];
    [super dealloc];
}
@end

@implementation OSLogEnumerator {
    NSArray *_entries;
    NSUInteger _index;
}
- (instancetype)initWithEntries:(NSArray *)entries {
    if ((self = [super init])) _entries = [entries copy] ?: [[NSArray alloc] init];
    return self;
}
- (id)nextObject {
    if (_index >= _entries.count) return nil;
    return [_entries objectAtIndex:_index++];
}
- (void)dealloc { [_entries release]; [super dealloc]; }
@end

static OSLogStore *unsupportedStore(NSError **error, NSString *description) {
    if (error) *error = [NSError errorWithDomain:OSLogErrorDomain code:2
                                       userInfo:@{NSLocalizedDescriptionKey: description}];
    return nil;
}

@implementation OSLogStore
+ (instancetype)localStoreAndReturnError:(NSError **)error {
    return unsupportedStore(error, @"Mine only supports the current process log store.");
}
+ (instancetype)storeWithScope:(OSLogStoreScope)scope error:(NSError **)error {
    if (scope != OSLogStoreCurrentProcessIdentifier)
        return unsupportedStore(error, @"Mine only supports the current process log store.");
    if (error) *error = nil;
    return [[[self alloc] init] autorelease];
}
+ (instancetype)storeWithURL:(NSURL *)url error:(NSError **)error {
    if (error) *error = nil;
    if (![url isKindOfClass:NSURL.class]) {
        if (error) {
            *error = [NSError errorWithDomain:OSLogErrorDomain code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"Invalid OSLog store URL."}];
        }
        return nil;
    }
    return unsupportedStore(error, @"Mine does not support reading log archives.");
}
- (OSLogEnumerator *)entriesEnumeratorWithOptions:(OSLogEnumeratorOptions)options
                                         position:(OSLogPosition *)position
                                        predicate:(NSPredicate *)predicate
                                            error:(NSError **)error {
    if (error) *error = nil;
    size_t count = mine_os_log_copy_records(NULL, 0);
    NSMutableArray *entries = [NSMutableArray arrayWithCapacity:count];
    if (count > 0) {
        MineOSLogRecord *buf = (MineOSLogRecord *)calloc(count, sizeof(MineOSLogRecord));
        if (buf) {
            size_t got = mine_os_log_copy_records(buf, count);
            NSString *procName = [[NSProcessInfo processInfo] processName] ?: @"";
            pid_t pid = getpid();
            NSTimeInterval cutoff = position && position->_date ? [position->_date timeIntervalSince1970] : -1e18;
            BOOL reverse = (options & OSLogEnumeratorReverse) != 0;
            for (size_t i = 0; i < got; ++i) {
                const MineOSLogRecord *r = &buf[reverse ? (got - 1 - i) : i];
                if (position && position->_date) {
                    if (!reverse && r->wallTime < cutoff) continue;
                    if (reverse && r->wallTime > cutoff) continue;
                }
                OSLogEntryLog *entry = [[OSLogEntryLog alloc] init];
                entry->_composedMessage = copyLogString(r->message);
                entry->_date = [[NSDate alloc] initWithTimeIntervalSince1970:r->wallTime];
                entry->_storeCategory = OSLogEntryStoreCategoryShortTerm;
                entry->_activityIdentifier = r->activityID;
                entry->_process = [procName copy];
                entry->_processIdentifier = pid;
                entry->_sender = [procName copy];
                entry->_threadIdentifier = r->threadID;
                entry->_subsystem = copyLogString(r->subsystem);
                entry->_category = copyLogString(r->category);
                entry->_level = mapLogLevel(r->logType);
                if (!predicate || [predicate evaluateWithObject:entry])
                    [entries addObject:entry];
                [entry release];
            }
            free(buf);
        }
    }
    return [[[OSLogEnumerator alloc] initWithEntries:entries] autorelease];
}
- (OSLogEnumerator *)entriesEnumeratorAndReturnError:(NSError **)error {
    return [self entriesEnumeratorWithOptions:0 position:nil predicate:nil error:error];
}
- (OSLogPosition *)positionWithDate:(NSDate *)date {
    return [[[OSLogPosition alloc] initWithDate:date ?: [NSDate date]] autorelease];
}
- (OSLogPosition *)positionWithTimeIntervalSinceEnd:(NSTimeInterval)seconds {
    MineOSLogRecord last = {0};
    NSTimeInterval end = mine_os_log_copy_records(&last, 1) ? last.wallTime : [[NSDate date] timeIntervalSince1970];
    return [self positionWithDate:[NSDate dateWithTimeIntervalSince1970:end + seconds]];
}
- (OSLogPosition *)positionWithTimeIntervalSinceLatestBoot:(NSTimeInterval)seconds {
    struct timeval boot = {0};
    size_t size = sizeof(boot);
    NSTimeInterval startup;
    if (sysctlbyname("kern.boottime", &boot, &size, NULL, 0) == 0)
        startup = (NSTimeInterval)boot.tv_sec + (NSTimeInterval)boot.tv_usec / 1000000;
    else
        startup = [[NSDate date] timeIntervalSince1970] - [NSProcessInfo processInfo].systemUptime;
    return [self positionWithDate:[NSDate dateWithTimeIntervalSince1970:startup + seconds]];
}
@end
