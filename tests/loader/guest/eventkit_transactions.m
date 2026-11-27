// SPDX-License-Identifier: MIT
#import <EventKit/EventKit.h>
#include <stdio.h>
#include <string.h>

#define CHECK(condition) do { if (!(condition)) { \
    fprintf(stderr, "EventKit failure at line %d: %s\n", __LINE__, #condition); return 1; \
} } while (0)

static NSDate *date(NSTimeInterval value) {
    return [NSDate dateWithTimeIntervalSince1970:value];
}

static EKEvent *makeEvent(EKEventStore *store, EKCalendar *calendar, NSString *title, double first, double last) {
    EKEvent *event = [EKEvent eventWithEventStore:store];
    if (calendar) event.calendar = calendar;
    event.title = title;
    event.startDate = date(first);
    event.endDate = date(last);
    return event;
}

static int stage(EKEventStore *store, BOOL conflicted, NSString *existingCalendar) {
    NSError *error = nil;
    __block int changes = 0;
    id observer = [[NSNotificationCenter defaultCenter] addObserverForName:EKEventStoreChangedNotification
        object:store queue:nil usingBlock:^(NSNotification *note) {
            if (NSThread.isMainThread && note.object == store) changes++;
        }];

    EKCalendar *calendar = [store calendarWithIdentifier:existingCalendar];
    if (!conflicted) {
        calendar = [EKCalendar calendarForEntityType:EKEntityTypeEvent eventStore:store];
        calendar.title = @"Local work";
        CHECK([store saveCalendar:calendar commit:NO error:&error] && !error);
    }
    CHECK(calendar);
    EKEvent *event = makeEvent(store, calendar, @"Review 临时", 100, 200);
    event.notes = @"Cross-process event";
    event.location = @"Workshop";
    event.URL = [NSURL URLWithString:@"https://example.invalid/schedule"];
    CHECK([store saveEvent:event span:EKSpanThisEvent commit:NO error:&error] && !error);
    EKReminder *reminder = [EKReminder reminderWithEventStore:store];
    reminder.title = @"Follow up";
    reminder.completed = YES;
    reminder.completionDate = date(250);
    CHECK([store saveReminder:reminder commit:NO error:&error] && !error);
    CHECK(changes == 0);
    CHECK([[[store eventWithIdentifier:event.eventIdentifier] title] isEqual:event.title]);
    CHECK([[store calendarItemWithIdentifier:reminder.calendarItemIdentifier] isKindOfClass:EKReminder.class]);

    EKEventStore *separate = [[[EKEventStore alloc] init] autorelease];
    CHECK(![separate eventWithIdentifier:event.eventIdentifier]);
    CHECK(![separate calendarItemWithIdentifier:reminder.calendarItemIdentifier]);
    printf("READY %s %s %s\n", calendar.calendarIdentifier.UTF8String,
           event.eventIdentifier.UTF8String, reminder.calendarItemIdentifier.UTF8String);
    fflush(stdout);
    CHECK(getchar() == 'c');

    if (conflicted) {
        CHECK(![store commit:&error] && [error.domain isEqual:EKErrorDomain]);
        CHECK([store eventWithIdentifier:event.eventIdentifier]);
        CHECK(changes == 0);
        [store reset];
        CHECK(![store eventWithIdentifier:event.eventIdentifier] && ![store calendarItemWithIdentifier:reminder.calendarItemIdentifier]);
        CHECK([store commit:&error] && !error && changes == 0);
    } else {
        CHECK([store commit:&error] && !error && changes == 1);
        CHECK([store commit:&error] && !error && changes == 1);
        CHECK([[separate eventWithIdentifier:event.eventIdentifier].title isEqual:event.title]);
    }
    [[NSNotificationCenter defaultCenter] removeObserver:observer];
    return 0;
}

static int query(EKEventStore *store) {
    NSError *error = nil;
    EKCalendar *calendar = [EKCalendar calendarForEntityType:EKEntityTypeEvent eventStore:store];
    calendar.title = @"Date ranges";
    CHECK([store saveCalendar:calendar commit:NO error:&error]);
    EKEvent *before = makeEvent(store, calendar, @"Before", 60, 100);
    EKEvent *point = makeEvent(store, calendar, @"Point", 100, 100);
    EKEvent *inside = makeEvent(store, calendar, @"Inside", 110, 160);
    EKEvent *after = makeEvent(store, calendar, @"After", 160, 170);
    EKEvent *other = makeEvent(store, nil, @"Other calendar", 100, 110);
    for (EKEvent *event in @[before, point, inside, after, other])
        CHECK([store saveEvent:event span:EKSpanThisEvent commit:NO error:&error]);
    CHECK([store commit:&error] && !error);
    NSPredicate *filtered = [store predicateForEventsWithStartDate:date(100) endDate:date(160) calendars:@[calendar]];
    NSArray *matched = [store eventsMatchingPredicate:filtered];
    CHECK(matched.count == 2 && [[matched[0] title] isEqual:@"Point"] && [[matched[1] title] isEqual:@"Inside"]);
    __block int enumerated = 0;
    [store enumerateEventsMatchingPredicate:filtered usingBlock:^(EKEvent *event, BOOL *stop) {
        if ([event.title isEqual:@"Point"]) enumerated++;
        *stop = YES;
    }];
    CHECK(enumerated == 1);
    NSPredicate *all = [store predicateForEventsWithStartDate:date(100) endDate:date(160) calendars:nil];
    CHECK([store eventsMatchingPredicate:all].count >= 3);
    NSPredicate *none = [store predicateForEventsWithStartDate:date(100) endDate:date(160) calendars:@[]];
    CHECK([store eventsMatchingPredicate:none].count == 0);
    EKEvent *far = makeEvent(store, calendar, @"Five years out", 160000000, 160000060);
    CHECK([store saveEvent:far span:EKSpanThisEvent error:&error]);
    NSPredicate *capped = [store predicateForEventsWithStartDate:date(1) endDate:date(200000000) calendars:@[calendar]];
    CHECK([store eventsMatchingPredicate:capped].count == 4);
    CHECK([store removeEvent:far span:EKSpanThisEvent error:&error]);
    CHECK(![store eventWithIdentifier:far.eventIdentifier]);

    calendar.title = @"New title";
    CHECK([store saveCalendar:calendar commit:NO error:&error]);
    CHECK([[store calendarWithIdentifier:calendar.calendarIdentifier].title isEqual:@"New title"]);
    [store reset];
    CHECK([[store calendarWithIdentifier:calendar.calendarIdentifier].title isEqual:@"Date ranges"]);
    CHECK([store removeCalendar:calendar commit:NO error:&error]);
    CHECK(![store eventWithIdentifier:inside.eventIdentifier]);
    [store reset];
    CHECK([store eventWithIdentifier:inside.eventIdentifier]);
    CHECK([store removeCalendar:calendar commit:YES error:&error]);
    CHECK(![store eventWithIdentifier:inside.eventIdentifier]);
    return 0;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return 2;
        EKEventStore *store = [[[EKEventStore alloc] init] autorelease];
        CHECK(store.defaultCalendarForNewEvents && [store defaultCalendarForNewReminders]);
        NSString *calendarID = argc > 2 ? [NSString stringWithUTF8String:argv[2]] : nil;
        if (!strcmp(argv[1], "stage")) return stage(store, NO, nil);
        if (!strcmp(argv[1], "conflict") && calendarID) return stage(store, YES, calendarID);
        if (!strcmp(argv[1], "query")) return query(store);
        if (!strcmp(argv[1], "legacy")) {
            EKEvent *legacy = [store eventWithIdentifier:@"legacy-event"];
            CHECK([legacy.title isEqual:@"Legacy item"]);
            CHECK([legacy.calendar.calendarIdentifier isEqual:@"default-events"]);
            return 0;
        }
        if (!strcmp(argv[1], "delete") && calendarID) {
            EKCalendar *calendar = [store calendarWithIdentifier:calendarID];
            NSError *error = nil;
            CHECK(calendar && [store removeCalendar:calendar commit:YES error:&error] && !error);
            return 0;
        }
        if (argc == 5) {
            EKCalendar *calendar = [store calendarWithIdentifier:calendarID];
            NSString *eventID = [NSString stringWithUTF8String:argv[3]];
            EKEvent *event = [store eventWithIdentifier:eventID];
            EKCalendarItem *item = [store calendarItemWithIdentifier:[NSString stringWithUTF8String:argv[4]]];
            if (!strcmp(argv[1], "absent")) {
                CHECK(!calendar && !event && !item);
                return 0;
            }
            EKReminder *reminder = [item isKindOfClass:EKReminder.class] ? (EKReminder *)item : nil;
            CHECK([reminder.title isEqual:@"Follow up"] && reminder.completed);
            CHECK([reminder.completionDate isEqual:date(250)]);
            if (!strcmp(argv[1], "deleted")) {
                CHECK(!calendar && !event);
                return 0;
            }
            CHECK(!strcmp(argv[1], "read"));
            CHECK([calendar.title isEqual:@"Local work"] && [event.title isEqual:@"Review 临时"]);
            CHECK([event.calendar.calendarIdentifier isEqual:calendarID] && [event.notes isEqual:@"Cross-process event"]);
            CHECK([event.location isEqual:@"Workshop"] && [event.URL.absoluteString isEqual:@"https://example.invalid/schedule"]);
            CHECK([[store calendarItemWithIdentifier:eventID] isKindOfClass:EKEvent.class]);
            return 0;
        }
        return 2;
    }
}
