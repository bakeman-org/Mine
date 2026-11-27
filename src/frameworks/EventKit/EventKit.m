/* SPDX-License-Identifier: MIT -- EventKit backed by persistent SQLite3 database. */
#import <EventKit/EventKit.h>
#include <dispatch/dispatch.h>
#include <sqlite3.h>
#include <limits.h>
#include <math.h>
#include <stdlib.h>

NSErrorDomain const EKErrorDomain = @"EKErrorDomain";
NSNotificationName const EKEventStoreChangedNotification = @"EKEventStoreChangedNotification";

static NSString *eventKitDatabasePath(void) {
    const char *state = getenv("XDG_STATE_HOME");
    NSString *stateDirectory = state ? [NSString stringWithUTF8String:state] : nil;
    NSString *dir = stateDirectory.isAbsolutePath ? [stateDirectory stringByAppendingPathComponent:@"mine"]
        : [NSHomeDirectory() stringByAppendingPathComponent:@".local/state/mine"];
    if (!dir || ![[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES
        attributes:@{NSFilePosixPermissions:@0700} error:NULL]) return nil;
    return [dir stringByAppendingPathComponent:@"eventkit.sqlite"];
}

static NSString *colString(sqlite3_stmt *st, int col) {
    const unsigned char *txt = sqlite3_column_text(st, col);
    return txt ? [[[NSString alloc] initWithBytes:txt length:(NSUInteger)sqlite3_column_bytes(st, col)
        encoding:NSUTF8StringEncoding] autorelease] : nil;
}

@implementation EKObject
- (BOOL)hasChanges { return NO; }
- (BOOL)isNew { return NO; }
- (void)reset {}
- (void)rollback {}
- (BOOL)refresh { return YES; }
@end

@implementation EKSource { NSString *_sourceIdentifier, *_title; }
@synthesize sourceIdentifier = _sourceIdentifier, title = _title;
- (instancetype)initWithID:(NSString *)ident title:(NSString *)title {
    if ((self = [super init])) { _sourceIdentifier = [ident copy]; _title = [title copy]; }
    return self;
}
- (void)dealloc { [_sourceIdentifier release]; [_title release]; [super dealloc]; }
@end

@interface EKCalendar () {
@public NSString *_calendarIdentifier, *_title; EKSource *_source; EKEntityType _entityType;
}
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title;
@end
@implementation EKCalendar
@synthesize calendarIdentifier = _calendarIdentifier, title = _title, source = _source;
- (instancetype)init {
    return [self initWithIdentifier:[[NSUUID UUID] UUIDString] title:@"Default"];
}
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title {
    if ((self = [super init])) {
        _calendarIdentifier = [identifier copy];
        _title = [title copy];
    }
    return self;
}
- (BOOL)allowsContentModifications { return YES; }
+ (EKCalendar *)calendarForEntityType:(EKEntityType)entityType eventStore:(id)eventStore {
    (void)eventStore;
    EKCalendar *c = [[[self alloc] init] autorelease];
    c->_entityType = entityType;
    return c;
}
- (void)dealloc { [_calendarIdentifier release]; [_title release]; [_source release]; [super dealloc]; }
@end

@interface EKCalendarItem () {
@public NSString *_calendarItemIdentifier, *_title, *_location, *_notes; EKCalendar *_calendar; NSURL *_URL;
}
- (instancetype)initWithIdentifier:(NSString *)identifier;
@end
@implementation EKCalendarItem
@synthesize calendarItemIdentifier = _calendarItemIdentifier, calendar = _calendar,
            title = _title, location = _location, notes = _notes, URL = _URL;
- (instancetype)init {
    return [self initWithIdentifier:[[NSUUID UUID] UUIDString]];
}
- (instancetype)initWithIdentifier:(NSString *)identifier {
    if ((self = [super init])) _calendarItemIdentifier = [identifier copy];
    return self;
}
- (void)dealloc {
    [_calendarItemIdentifier release]; [_calendar release]; [_title release];
    [_location release]; [_notes release]; [_URL release];
    [super dealloc];
}
@end

@implementation EKEvent { BOOL _allDay; NSDate *_startDate, *_endDate; }
@synthesize allDay = _allDay, startDate = _startDate, endDate = _endDate;
- (NSString *)eventIdentifier { return self.calendarItemIdentifier; }
+ (EKEvent *)eventWithEventStore:(id)eventStore {
    EKEvent *ev = [[[self alloc] init] autorelease];
    if ([eventStore isKindOfClass:EKEventStore.class]) ev.calendar = [eventStore defaultCalendarForNewEvents];
    return ev;
}
- (void)dealloc { [_startDate release]; [_endDate release]; [super dealloc]; }
@end

@implementation EKReminder {
    NSDateComponents *_startDateComponents, *_dueDateComponents;
    BOOL _completed; NSDate *_completionDate; NSUInteger _priority;
}
@synthesize startDateComponents = _startDateComponents, dueDateComponents = _dueDateComponents,
            completed = _completed, completionDate = _completionDate, priority = _priority;
+ (EKReminder *)reminderWithEventStore:(id)eventStore {
    EKReminder *rem = [[[self alloc] init] autorelease];
    if ([eventStore isKindOfClass:EKEventStore.class]) rem.calendar = [eventStore defaultCalendarForNewReminders];
    return rem;
}
- (void)dealloc { [_startDateComponents release]; [_dueDateComponents release]; [_completionDate release]; [super dealloc]; }
@end

#define CALENDAR_FIELDS "id,title,entity_type"
#define EVENT_FIELDS "id,calendar_id,title,location,notes,url,all_day,start_ts,end_ts"
#define REMINDER_FIELDS "id,calendar_id,title,notes,completed,completion_ts,priority"

static const char storeSchema[] =
    "BEGIN IMMEDIATE;"
    "CREATE TABLE IF NOT EXISTS calendars (id TEXT PRIMARY KEY,title TEXT NOT NULL,entity_type INTEGER NOT NULL);"
    "CREATE TABLE IF NOT EXISTS events (id TEXT PRIMARY KEY,calendar_id TEXT,title TEXT,location TEXT,"
        "notes TEXT,url TEXT,all_day INTEGER,start_ts REAL,end_ts REAL);"
    "CREATE TABLE IF NOT EXISTS reminders (id TEXT PRIMARY KEY,calendar_id TEXT,title TEXT,notes TEXT,"
        "completed INTEGER,completion_ts REAL,priority INTEGER);"
    "CREATE INDEX IF NOT EXISTS events_time ON events(start_ts,end_ts);"
    "CREATE INDEX IF NOT EXISTS events_calendar ON events(calendar_id);"
    "CREATE INDEX IF NOT EXISTS reminders_calendar ON reminders(calendar_id);"
    "INSERT OR IGNORE INTO calendars VALUES('default-events','Calendar',0),('default-reminders','Reminders',1);"
    "COMMIT;";

static const char pendingSchema[] =
    "CREATE TEMP TABLE pending_calendars (id TEXT PRIMARY KEY,title TEXT,entity_type INTEGER,deleted INTEGER NOT NULL);"
    "CREATE TEMP TABLE pending_events (id TEXT PRIMARY KEY,calendar_id TEXT,title TEXT,location TEXT,"
        "notes TEXT,url TEXT,all_day INTEGER,start_ts REAL,end_ts REAL,deleted INTEGER NOT NULL);"
    "CREATE TEMP TABLE pending_reminders (id TEXT PRIMARY KEY,calendar_id TEXT,title TEXT,notes TEXT,"
        "completed INTEGER,completion_ts REAL,priority INTEGER,deleted INTEGER NOT NULL);"
    "CREATE TEMP VIEW visible_calendars AS SELECT " CALENDAR_FIELDS " FROM main.calendars c "
        "WHERE NOT EXISTS(SELECT 1 FROM pending_calendars p WHERE p.id=c.id) "
        "UNION ALL SELECT " CALENDAR_FIELDS " FROM pending_calendars WHERE deleted=0;"
    "CREATE TEMP VIEW visible_events AS SELECT " EVENT_FIELDS " FROM main.events e "
        "WHERE NOT EXISTS(SELECT 1 FROM pending_events p WHERE p.id=e.id) "
        "UNION ALL SELECT " EVENT_FIELDS " FROM pending_events WHERE deleted=0;"
    "CREATE TEMP VIEW visible_reminders AS SELECT " REMINDER_FIELDS " FROM main.reminders r "
        "WHERE NOT EXISTS(SELECT 1 FROM pending_reminders p WHERE p.id=r.id) "
        "UNION ALL SELECT " REMINDER_FIELDS " FROM pending_reminders WHERE deleted=0;";

static const char clearPending[] =
    "DELETE FROM pending_events;DELETE FROM pending_reminders;DELETE FROM pending_calendars;";

static BOOL setStoreError(NSError **error, NSInteger code, NSString *reason) {
    if (error) *error = [NSError errorWithDomain:EKErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey:reason}];
    return NO;
}

static BOOL reportDatabaseError(NSError **error, sqlite3 *database, int code) {
    if (error) {
        NSString *message = database ? [NSString stringWithUTF8String:sqlite3_errmsg(database)] : @"Store unavailable";
        *error = [NSError errorWithDomain:EKErrorDomain code:0
            userInfo:@{NSLocalizedDescriptionKey:message ?: @"Calendar database operation failed", @"SQLiteError":@(code)}];
    }
    return NO;
}

static sqlite3_stmt *prepare(sqlite3 *db, const char *sql, NSArray *parameters, int *status) {
    sqlite3_stmt *statement = NULL;
    int result = db ? sqlite3_prepare_v2(db, sql, -1, &statement, NULL) : SQLITE_CANTOPEN;
    if (result == SQLITE_OK && (NSUInteger)sqlite3_bind_parameter_count(statement) != parameters.count)
        result = SQLITE_MISUSE;
    for (NSUInteger index = 0; result == SQLITE_OK && index < parameters.count; index++) {
        id value = parameters[index];
        int position = (int)index + 1;
        if (value == NSNull.null) result = sqlite3_bind_null(statement, position);
        else if ([value isKindOfClass:NSString.class]) {
            NSUInteger length = [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
            const char *string = [value UTF8String];
            result = string && length <= INT_MAX
                ? sqlite3_bind_text(statement, position, string, (int)length, SQLITE_TRANSIENT) : SQLITE_TOOBIG;
        } else if ([value isKindOfClass:NSDate.class]) {
            result = sqlite3_bind_double(statement, position, [value timeIntervalSince1970]);
        } else if ([value isKindOfClass:NSNumber.class]) {
            result = sqlite3_bind_int64(statement, position, [value longLongValue]);
        } else {
            result = SQLITE_MISMATCH;
        }
    }
    if (status) *status = result;
    if (result == SQLITE_OK) return statement;
    sqlite3_finalize(statement);
    return NULL;
}

static int execute(sqlite3 *db, const char *sql, NSArray *parameters) {
    int status;
    sqlite3_stmt *statement = prepare(db, sql, parameters, &status);
    if (!statement) return status;
    status = sqlite3_step(statement);
    sqlite3_finalize(statement);
    return status == SQLITE_DONE ? SQLITE_OK : status;
}

static NSDate *columnDate(sqlite3_stmt *statement, int column) {
    return sqlite3_column_type(statement, column) == SQLITE_NULL ? nil
        : [NSDate dateWithTimeIntervalSince1970:sqlite3_column_double(statement, column)];
}

static BOOL invalidCalendarReferences(sqlite3 *db) {
    // Check again in the write transaction. A different store might have
    // removed the calendar after this store staged its changes.
    const char *sql =
        "SELECT 1 FROM pending_events p WHERE p.deleted=0 AND NOT EXISTS("
        "SELECT 1 FROM visible_calendars c WHERE c.id=p.calendar_id AND c.entity_type=0) "
        "AND NOT EXISTS(SELECT 1 FROM pending_calendars c WHERE c.id=p.calendar_id AND c.deleted=1) "
        "UNION ALL SELECT 1 FROM pending_reminders p WHERE p.deleted=0 AND NOT EXISTS("
        "SELECT 1 FROM visible_calendars c WHERE c.id=p.calendar_id AND c.entity_type=1) "
        "AND NOT EXISTS(SELECT 1 FROM pending_calendars c WHERE c.id=p.calendar_id AND c.deleted=1) LIMIT 1;";
    sqlite3_stmt *statement = prepare(db, sql, nil, NULL);
    if (!statement) return YES;
    BOOL result = sqlite3_step(statement) != SQLITE_DONE;
    sqlite3_finalize(statement);
    return result;
}

static int applyPending(sqlite3 *db) {
    if (invalidCalendarReferences(db)) return SQLITE_CONSTRAINT;
    static const char changes[] =
        "INSERT OR REPLACE INTO main.calendars(" CALENDAR_FIELDS ") SELECT " CALENDAR_FIELDS
            " FROM pending_calendars WHERE deleted=0;"
        "INSERT OR REPLACE INTO main.events(" EVENT_FIELDS ") SELECT " EVENT_FIELDS " FROM pending_events WHERE deleted=0;"
        "INSERT OR REPLACE INTO main.reminders(" REMINDER_FIELDS ") SELECT " REMINDER_FIELDS " FROM pending_reminders WHERE deleted=0;"
        "DELETE FROM main.events WHERE id IN(SELECT id FROM pending_events WHERE deleted=1)"
            " OR calendar_id IN(SELECT id FROM pending_calendars WHERE deleted=1);"
        "DELETE FROM main.reminders WHERE id IN(SELECT id FROM pending_reminders WHERE deleted=1)"
            " OR calendar_id IN(SELECT id FROM pending_calendars WHERE deleted=1);"
        "DELETE FROM main.calendars WHERE id IN(SELECT id FROM pending_calendars WHERE deleted=1);";
    int status = sqlite3_exec(db, changes, NULL, NULL, NULL);
    if (!status) status = sqlite3_exec(db, clearPending, NULL, NULL, NULL);
    return status;
}

@interface MineEventRange : NSPredicate {
@public NSDate *start, *end;
    NSSet *calendarIDs;
}
- (instancetype)initWithStart:(NSDate *)first end:(NSDate *)last calendars:(NSSet *)calendars;
@end

@implementation MineEventRange
- (instancetype)initWithStart:(NSDate *)first end:(NSDate *)last calendars:(NSSet *)calendars {
    if ((self = [super init])) {
        start = [first copy];
        end = [last copy];
        calendarIDs = [calendars copy];
    }
    return self;
}
- (BOOL)evaluateWithObject:(id)object {
    if (![object isKindOfClass:EKEvent.class] || [start compare:end] != NSOrderedAscending) return NO;
    EKEvent *event = object;
    if (calendarIDs && ![calendarIDs containsObject:event.calendar.calendarIdentifier]) return NO;
    if (!event.startDate || !event.endDate || [event.startDate compare:end] != NSOrderedAscending) return NO;
    if ([event.startDate isEqual:event.endDate]) return [event.startDate compare:start] != NSOrderedAscending;
    return [event.endDate compare:start] == NSOrderedDescending;
}
- (BOOL)evaluateWithObject:(id)object substitutionVariables:(NSDictionary *)bindings {
    (void)bindings;
    return [self evaluateWithObject:object];
}
- (id)copyWithZone:(NSZone *)zone {
    (void)zone;
    return [self retain];
}
- (void)dealloc { [start release]; [end release]; [calendarIDs release]; [super dealloc]; }
@end

@implementation EKEventStore {
    sqlite3 *_db;
    EKSource *_localSource;
    BOOL _hasPendingChanges;
}
- (instancetype)init {
    if ((self = [super init])) {
        _localSource = [[EKSource alloc] initWithID:@"local" title:@"Local"];
        NSString *path = eventKitDatabasePath();
        int status = path ? sqlite3_open_v2(path.fileSystemRepresentation, &_db,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, NULL) : SQLITE_CANTOPEN;
        if (!status) {
            sqlite3_busy_timeout(_db, 3000);
            sqlite3_exec(_db, "PRAGMA journal_mode=WAL;", NULL, NULL, NULL);
            status = sqlite3_exec(_db, "PRAGMA temp_store=MEMORY;", NULL, NULL, NULL);
            if (!status) status = sqlite3_exec(_db, storeSchema, NULL, NULL, NULL);
            if (!status) status = sqlite3_exec(_db, pendingSchema, NULL, NULL, NULL);
        }
        if (status && _db) {
            sqlite3_close(_db);
            _db = NULL;
        }
    }
    return self;
}
+ (EKAuthorizationStatus)authorizationStatusForEntityType:(EKEntityType)entityType {
    return entityType == EKEntityTypeEvent || entityType == EKEntityTypeReminder
        ? EKAuthorizationStatusFullAccess : EKAuthorizationStatusRestricted;
}
- (void)requestAccessToEntityType:(EKEntityType)entityType completion:(void (^)(BOOL, NSError *))completion {
    if (!completion) return;
    BOOL granted = _db && [EKEventStore authorizationStatusForEntityType:entityType] == EKAuthorizationStatusFullAccess;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        @autoreleasepool {
            NSError *error = nil;
            if (!granted) setStoreError(&error, 0, @"Local calendar store unavailable");
            completion(granted, error);
        }
    });
}
- (void)requestFullAccessToEventsWithCompletion:(void (^)(BOOL, NSError *))completion {
    [self requestAccessToEntityType:EKEntityTypeEvent completion:completion];
}
- (void)requestFullAccessToRemindersWithCompletion:(void (^)(BOOL, NSError *))completion {
    [self requestAccessToEntityType:EKEntityTypeReminder completion:completion];
}
- (NSArray<EKSource *> *)sources { return @[_localSource]; }
- (EKCalendar *)defaultCalendarForNewEvents { return [self calendarWithIdentifier:@"default-events"]; }
- (EKCalendar *)defaultCalendarForNewReminders { return [self calendarWithIdentifier:@"default-reminders"]; }

- (EKCalendar *)mineCalendar:(NSString *)identifier title:(NSString *)title entity:(EKEntityType)entity {
    if (!identifier) return nil;
    EKCalendar *calendar = [[[EKCalendar alloc] initWithIdentifier:identifier title:title ?: @""] autorelease];
    calendar.source = _localSource;
    calendar->_entityType = entity;
    return calendar;
}

- (NSArray<EKCalendar *> *)calendarsForEntityType:(EKEntityType)entityType {
    NSMutableArray *result = [NSMutableArray array];
    @synchronized(self) {
        sqlite3_stmt *statement = prepare(_db,
            "SELECT " CALENDAR_FIELDS " FROM visible_calendars WHERE entity_type=?1 ORDER BY title,id;",
            @[@(entityType)], NULL);
        if (statement) {
            while (sqlite3_step(statement) == SQLITE_ROW)
                [result addObject:[self mineCalendar:colString(statement, 0) title:colString(statement, 1) entity:entityType]];
            sqlite3_finalize(statement);
        }
    }
    return result;
}
- (EKCalendar *)calendarWithIdentifier:(NSString *)identifier {
    if (!identifier) return nil;
    @synchronized(self) {
        sqlite3_stmt *statement = prepare(_db, "SELECT title,entity_type FROM visible_calendars WHERE id=?1;", @[identifier], NULL);
        if (!statement) return nil;
        EKCalendar *result = sqlite3_step(statement) == SQLITE_ROW ? [self mineCalendar:identifier
            title:colString(statement, 0) entity:(EKEntityType)sqlite3_column_int(statement, 1)] : nil;
        sqlite3_finalize(statement);
        return result;
    }
}

- (void)mineNotifyCommittedChange {
    void (^notify)(void) = ^{ [[NSNotificationCenter defaultCenter]
        postNotificationName:EKEventStoreChangedNotification object:self]; };
    if (NSThread.isMainThread) notify();
    else dispatch_async(dispatch_get_main_queue(), notify);
}

- (BOOL)mineStage:(const char *)sql values:(NSArray *)values commit:(BOOL)commit error:(NSError **)error {
    if (error) *error = nil;
    int status = SQLITE_OK;
    BOOL began = NO;
    @synchronized(self) {
        if (!_db) return reportDatabaseError(error, NULL, SQLITE_CANTOPEN);
        if (!sql && !_hasPendingChanges) return YES;
        if (commit) {
            status = sqlite3_exec(_db, "BEGIN IMMEDIATE;", NULL, NULL, NULL);
            began = !status;
        }
        if (!status && sql) status = execute(_db, sql, values);
        if (!status && commit) status = applyPending(_db);
        if (!status && commit) status = sqlite3_exec(_db, "COMMIT;", NULL, NULL, NULL);
        if (status) {
            BOOL failed = reportDatabaseError(error, _db, status);
            if (began) sqlite3_exec(_db, "ROLLBACK;", NULL, NULL, NULL);
            return failed;
        }
        _hasPendingChanges = !commit;
    }
    if (commit) [self mineNotifyCommittedChange];
    return YES;
}
- (BOOL)commit:(NSError **)error {
    return [self mineStage:NULL values:nil commit:YES error:error];
}
- (void)reset {
    @synchronized(self) {
        if (!_db || !_hasPendingChanges) return;
        int status = sqlite3_exec(_db, "SAVEPOINT eventkit_reset;", NULL, NULL, NULL);
        if (status) return;
        status = sqlite3_exec(_db, clearPending, NULL, NULL, NULL);
        if (!status) status = sqlite3_exec(_db, "RELEASE eventkit_reset;", NULL, NULL, NULL);
        if (status) sqlite3_exec(_db, "ROLLBACK TO eventkit_reset;RELEASE eventkit_reset;", NULL, NULL, NULL);
        else _hasPendingChanges = NO;
    }
}

- (BOOL)saveCalendar:(EKCalendar *)calendar commit:(BOOL)commit error:(NSError **)error {
    if (![calendar isKindOfClass:EKCalendar.class] || !calendar.calendarIdentifier.length ||
        (calendar->_entityType != EKEntityTypeEvent && calendar->_entityType != EKEntityTypeReminder))
        return setStoreError(error, 0, @"Invalid calendar");
    if (calendar.source && ![calendar.source.sourceIdentifier isEqual:@"local"])
        return setStoreError(error, 0, @"This calendar source is unavailable");
    return [self mineStage:"INSERT OR REPLACE INTO pending_calendars(" CALENDAR_FIELDS ",deleted) VALUES(?1,?2,?3,0);"
        values:@[calendar.calendarIdentifier, calendar.title ?: @"", @(calendar->_entityType)] commit:commit error:error];
}
- (BOOL)removeCalendar:(EKCalendar *)calendar commit:(BOOL)commit error:(NSError **)error {
    if (![calendar isKindOfClass:EKCalendar.class] || !calendar.calendarIdentifier.length)
        return setStoreError(error, 0, @"Invalid calendar");
    NSString *identifier = calendar.calendarIdentifier;
    if ([identifier isEqual:@"default-events"] || [identifier isEqual:@"default-reminders"])
        return setStoreError(error, 0, @"The built-in local calendars cannot be removed");
    return [self mineStage:"INSERT OR REPLACE INTO pending_calendars(id,deleted) VALUES(?1,1);"
        values:@[identifier] commit:commit error:error];
}

- (EKCalendar *)mineEventCalendarForStatement:(sqlite3_stmt *)statement cache:(NSMutableDictionary *)calendars {
    NSString *calendarID = colString(statement, 1) ?: @"default-events";
    EKCalendar *calendar = calendars[calendarID];
    if (!calendar) {
        calendar = [self calendarWithIdentifier:calendarID];
        if (!calendar || calendar->_entityType != EKEntityTypeEvent) {
            calendar = calendars[@"default-events"] ?: self.defaultCalendarForNewEvents;
            if (calendar) calendars[@"default-events"] = calendar;
        }
        if (calendar) calendars[calendarID] = calendar;
    }
    return calendar;
}

- (EKEvent *)mineEventFromStatement:(sqlite3_stmt *)statement calendar:(EKCalendar *)calendar {
    EKEvent *event = [[[EKEvent alloc] initWithIdentifier:colString(statement, 0)] autorelease];
    event.calendar = calendar;
    event.title = colString(statement, 2);
    event.location = colString(statement, 3);
    event.notes = colString(statement, 4);
    NSString *url = colString(statement, 5);
    if (url.length) event.URL = [NSURL URLWithString:url];
    event.allDay = sqlite3_column_int(statement, 6) != 0;
    event.startDate = columnDate(statement, 7);
    event.endDate = columnDate(statement, 8);
    return event;
}

// Legacy records with a missing calendar retain their prior default-calendar
// fallback. An explicitly staged removal hides and later deletes its items.
#define EVENT_QUERY "SELECT " EVENT_FIELDS " FROM visible_events e " \
    "WHERE NOT EXISTS(SELECT 1 FROM pending_calendars p WHERE p.id=e.calendar_id AND p.deleted=1)"

- (EKEvent *)eventWithIdentifier:(NSString *)identifier {
    if (!identifier) return nil;
    @synchronized(self) {
        sqlite3_stmt *statement = prepare(_db, EVENT_QUERY " AND e.id=?1;", @[identifier], NULL);
        if (!statement) return nil;
        EKEvent *event = nil;
        if (sqlite3_step(statement) == SQLITE_ROW) {
            EKCalendar *calendar = [self mineEventCalendarForStatement:statement cache:[NSMutableDictionary dictionary]];
            event = [self mineEventFromStatement:statement calendar:calendar];
        }
        sqlite3_finalize(statement);
        return event;
    }
}
- (BOOL)saveEvent:(EKEvent *)event span:(EKSpan)span error:(NSError **)error {
    return [self saveEvent:event span:span commit:YES error:error];
}
- (BOOL)saveEvent:(EKEvent *)event span:(EKSpan)span commit:(BOOL)commit error:(NSError **)error {
    if (![event isKindOfClass:EKEvent.class] || !event.eventIdentifier.length ||
        (span != EKSpanThisEvent && span != EKSpanFutureEvents))
        return setStoreError(error, 0, @"Invalid event or span");
    NSDate *first = event.startDate, *last = event.endDate;
    if (!first || !last || !isfinite(first.timeIntervalSince1970) || !isfinite(last.timeIntervalSince1970) ||
        [first compare:last] == NSOrderedDescending)
        return setStoreError(error, 0, @"Event dates are missing or inverted");
    id null = NSNull.null;
    NSString *calendarID = event.calendar.calendarIdentifier ?: @"default-events";
    EKCalendar *calendar = [self calendarWithIdentifier:calendarID];
    if (!calendar || calendar->_entityType != EKEntityTypeEvent)
        return setStoreError(error, 0, @"The event calendar is unavailable");
    return [self mineStage:"INSERT OR REPLACE INTO pending_events(" EVENT_FIELDS ",deleted)"
        " VALUES(?1,?2,?3,?4,?5,?6,?7,?8,?9,0);"
        values:@[event.eventIdentifier, calendarID, event.title ?: null, event.location ?: null,
                 event.notes ?: null, event.URL.absoluteString ?: null, @(event.allDay), first, last]
        commit:commit error:error];
}
- (BOOL)removeEvent:(EKEvent *)event span:(EKSpan)span error:(NSError **)error {
    return [self removeEvent:event span:span commit:YES error:error];
}
- (BOOL)removeEvent:(EKEvent *)event span:(EKSpan)span commit:(BOOL)commit error:(NSError **)error {
    if (![event isKindOfClass:EKEvent.class] || !event.eventIdentifier.length ||
        (span != EKSpanThisEvent && span != EKSpanFutureEvents))
        return setStoreError(error, 0, @"Invalid event or span");
    return [self mineStage:"INSERT OR REPLACE INTO pending_events(id,deleted) VALUES(?1,1);"
        values:@[event.eventIdentifier] commit:commit error:error];
}
- (NSPredicate *)predicateForEventsWithStartDate:(NSDate *)startDate endDate:(NSDate *)endDate calendars:(NSArray<EKCalendar *> *)calendars {
    if (!startDate || !endDate || !isfinite(startDate.timeIntervalSince1970) ||
        !isfinite(endDate.timeIntervalSince1970) || [startDate compare:endDate] != NSOrderedAscending)
        return [[[MineEventRange alloc] initWithStart:nil end:nil calendars:nil] autorelease];
    NSCalendar *gregorian = [[[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian] autorelease];
    gregorian.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
    NSDate *cap = [gregorian dateByAddingUnit:NSCalendarUnitYear value:4 toDate:startDate options:0];
    if (cap && [endDate compare:cap] == NSOrderedDescending) endDate = cap;
    NSMutableSet *identifiers = calendars ? [NSMutableSet set] : nil;
    for (EKCalendar *calendar in calendars)
        if ([calendar isKindOfClass:EKCalendar.class] && calendar.calendarIdentifier)
            [identifiers addObject:calendar.calendarIdentifier];
    return [[[MineEventRange alloc] initWithStart:startDate end:endDate calendars:identifiers] autorelease];
}
- (NSArray<EKEvent *> *)eventsMatchingPredicate:(NSPredicate *)predicate {
    NSMutableArray *snapshot = [NSMutableArray array];
    MineEventRange *range = [predicate isKindOfClass:MineEventRange.class] ? (MineEventRange *)predicate : nil;
    if (range && (!range->start || (range->calendarIDs && !range->calendarIDs.count))) return @[];
    @synchronized(self) {
        const char *sql = range ? EVENT_QUERY
            " AND e.start_ts<?2 AND (e.end_ts>?1 OR (e.start_ts=e.end_ts AND e.start_ts>=?1))"
            " ORDER BY e.start_ts,e.id;" : EVENT_QUERY " ORDER BY e.start_ts,e.id;";
        sqlite3_stmt *statement = prepare(_db, sql, range ? @[range->start, range->end] : nil, NULL);
        if (statement) {
            NSMutableDictionary *calendars = [NSMutableDictionary dictionary];
            while (sqlite3_step(statement) == SQLITE_ROW) {
                EKCalendar *calendar = [self mineEventCalendarForStatement:statement cache:calendars];
                if (!range || !range->calendarIDs || [range->calendarIDs containsObject:calendar.calendarIdentifier])
                    [snapshot addObject:[self mineEventFromStatement:statement calendar:calendar]];
            }
            sqlite3_finalize(statement);
        }
    }
    if (!predicate || range) return snapshot;
    NSMutableArray *matched = [NSMutableArray array];
    for (EKEvent *event in snapshot) if ([predicate evaluateWithObject:event]) [matched addObject:event];
    return matched;
}
- (void)enumerateEventsMatchingPredicate:(NSPredicate *)predicate usingBlock:(void (^)(EKEvent *, BOOL *))block {
    if (!block) return;
    BOOL stop = NO;
    for (EKEvent *event in [self eventsMatchingPredicate:predicate]) {
        block(event, &stop);
        if (stop) break;
    }
}

- (EKCalendarItem *)calendarItemWithIdentifier:(NSString *)identifier {
    if (!identifier) return nil;
    EKEvent *event = [self eventWithIdentifier:identifier];
    if (event) return event;
    @synchronized(self) {
        sqlite3_stmt *statement = prepare(_db, "SELECT calendar_id,title,notes,completed,completion_ts,priority "
            "FROM visible_reminders r WHERE id=?1 AND NOT EXISTS(SELECT 1 FROM pending_calendars p "
            "WHERE p.id=r.calendar_id AND p.deleted=1);", @[identifier], NULL);
        if (!statement) return nil;
        EKReminder *reminder = nil;
        if (sqlite3_step(statement) == SQLITE_ROW) {
            reminder = [[[EKReminder alloc] initWithIdentifier:identifier] autorelease];
            reminder.calendar = [self calendarWithIdentifier:colString(statement, 0)] ?: self.defaultCalendarForNewReminders;
            reminder.title = colString(statement, 1);
            reminder.notes = colString(statement, 2);
            reminder.completed = sqlite3_column_int(statement, 3) != 0;
            reminder.completionDate = columnDate(statement, 4);
            reminder.priority = (NSUInteger)sqlite3_column_int64(statement, 5);
        }
        sqlite3_finalize(statement);
        return reminder;
    }
}
- (BOOL)saveReminder:(EKReminder *)reminder commit:(BOOL)commit error:(NSError **)error {
    if (![reminder isKindOfClass:EKReminder.class] || !reminder.calendarItemIdentifier.length)
        return setStoreError(error, 0, @"Invalid reminder");
    NSString *calendarID = reminder.calendar.calendarIdentifier ?: @"default-reminders";
    EKCalendar *calendar = [self calendarWithIdentifier:calendarID];
    if (!calendar || calendar->_entityType != EKEntityTypeReminder)
        return setStoreError(error, 0, @"The reminder calendar is unavailable");
    id null = NSNull.null;
    return [self mineStage:"INSERT OR REPLACE INTO pending_reminders(" REMINDER_FIELDS ",deleted)"
        " VALUES(?1,?2,?3,?4,?5,?6,?7,0);"
        values:@[reminder.calendarItemIdentifier, calendarID, reminder.title ?: null, reminder.notes ?: null,
                 @(reminder.completed), reminder.completionDate ?: null, @(reminder.priority)] commit:commit error:error];
}
- (BOOL)removeReminder:(EKReminder *)reminder commit:(BOOL)commit error:(NSError **)error {
    if (![reminder isKindOfClass:EKReminder.class] || !reminder.calendarItemIdentifier.length)
        return setStoreError(error, 0, @"Invalid reminder");
    return [self mineStage:"INSERT OR REPLACE INTO pending_reminders(id,deleted) VALUES(?1,1);"
        values:@[reminder.calendarItemIdentifier] commit:commit error:error];
}
- (void)dealloc {
    if (_db) sqlite3_close(_db);
    [_localSource release];
    [super dealloc];
}
@end
