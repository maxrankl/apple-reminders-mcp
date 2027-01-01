// Feasibility probe for Reminders list sections through Apple's private ReminderKit framework.
//
// Safety rules:
//  - Writes only to the list titled exactly "MCP-Test", and only to reminders and sections that
//    this run created. Every ReminderKit write goes through BeginListChange(), which checks that.
//  - No AppleScript, no UI scripting, no access to the Reminders database, no network.
//  - Every class and selector is looked up at run time and its type signature is checked first.
//  - Stops at the first failed check. Deletes nothing.
#ifdef PROBE_MOCK
#import <Foundation/Foundation.h>
#include <objc/runtime.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
#else
#include "Apple.h"
#endif
#include <stdarg.h>
#include "EventKitDecl.h"
#include "ProbeCore.h"

static NSString *const kListTitle = @"MCP-Test";
#ifndef REMINDERKIT
#define REMINDERKIT "/System/Library/PrivateFrameworks/ReminderKit.framework/ReminderKit"
#endif
enum { kReminderEntity = 1 };

// MARK: Report

NSString *ReportPath(void) {
#ifdef PROBE_MOCK
    return [NSString stringWithUTF8String:getenv("PROBE_REPORT")];
#endif
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Sections-Probe-Report.txt"];
}

static void Append(NSString *text, int extraFlags) {
    // Written line by line and flushed, so the report survives a crash inside ReminderKit.
    int fd = open([ReportPath() UTF8String], O_WRONLY | O_CREAT | O_APPEND | extraFlags, 0600);
    if (fd < 0) return;
    const char *s = [text UTF8String];
    if (write(fd, s, strlen(s)) >= 0) fsync(fd);
    close(fd);
}

void ReportStart(void) { Append(@"Sections probe 3\n", O_TRUNC); }

void Say(NSString *format, ...) {
    va_list a;
    va_start(a, format);
    NSString *line = [[[NSString alloc] initWithFormat:format arguments:a] autorelease];
    va_end(a);
    Append([NSString stringWithFormat:@"%@\n", line], 0);
}

static void Fail(NSString *format, ...) {
    va_list a;
    va_start(a, format);
    NSString *line = [[[NSString alloc] initWithFormat:format arguments:a] autorelease];
    va_end(a);
    [NSException raise:@"ProbeFailure" format:@"%@", line];
}

static NSString *ErrorText(NSError *e) {
    return e ? [NSString stringWithFormat:@"%@ %ld (%@)", [e domain], (long)[e code], [e localizedDescription]]
             : @"no error given";
}

// MARK: Checked calls into ReminderKit

static Class NeedClass(const char *name) {
    Class c = objc_getClass(name);
    if (!c) Fail(@"Class %s does not exist on this macOS version.", name);
    return c;
}

/// Picks the first selector the object responds to.
static NSString *Pick(id target, NSArray *names) {
    for (NSString *n in names)
        if ([target respondsToSelector:NSSelectorFromString(n)]) return n;
    Fail(@"%@ has none of these selectors: %@", NSStringFromClass([target class]),
         [names componentsJoinedByString:@", "]);
    return nil;
}

/// Calls a selector after comparing its real type signature with the arguments.
/// Objects, BOOL, void results and a trailing NSError ** are supported; anything else fails.
static id Call(id target, NSString *name, NSArray *args, NSError **error) {
    if (!target) Fail(@"Tried to call %@ on nil.", name);
    SEL sel = NSSelectorFromString(name);
    if (![target respondsToSelector:sel])
        Fail(@"%@ does not respond to %@.", NSStringFromClass([target class]), name);
    NSMethodSignature *sig = [target methodSignatureForSelector:sel];
    // ReminderKit objects hand many properties on to their storage object, which has the signature.
    for (int depth = 0; !sig && depth < 4; depth++) {
        id next = [target forwardingTargetForSelector:sel];
        if (!next || next == target) break;
        target = next;
        sig = [target methodSignatureForSelector:sel];
    }
    if (!sig) Fail(@"%@ has no method signature for %@.", NSStringFromClass([target class]), name);
    NSUInteger n = [sig numberOfArguments] - 2, given = [args count];
    BOOL takesError = n > 0 && strcmp([sig getArgumentTypeAtIndex:n + 1], "^@") == 0;
    if (n != given + (takesError ? 1 : 0))
        Fail(@"%@ takes %lu arguments, the probe expected %lu.", name, (unsigned long)n, (unsigned long)given);

    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    [inv setTarget:target];
    [inv setSelector:sel];
    for (NSUInteger i = 0; i < given; i++) {
        const char *t = [sig getArgumentTypeAtIndex:i + 2];
        id value = [args objectAtIndex:i];
        if (t[0] == '@') {
            [inv setArgument:&value atIndex:(NSInteger)i + 2];
        } else if (t[0] == 'B' || t[0] == 'c' || t[0] == 'C') {
            unsigned char b = [(NSNumber *)value boolValue] ? 1 : 0;
            [inv setArgument:&b atIndex:(NSInteger)i + 2];
        } else {
            Fail(@"%@: argument %lu has the unexpected type %s.", name, (unsigned long)i, t);
        }
    }
    NSError *localError = nil, **errorPointer = &localError;
    if (takesError) [inv setArgument:&errorPointer atIndex:(NSInteger)n + 1];
    [inv invoke];
    if (error) *error = localError;

    const char *r = [sig methodReturnType];
    if (r[0] == 'v') return nil;
    if (r[0] == '@') {
        id result = nil;
        [inv getReturnValue:&result];
        return result;
    }
    if (r[0] == 'B' || r[0] == 'c' || r[0] == 'C') {
        unsigned char b = 0;
        [inv getReturnValue:&b];
        return [NSNumber numberWithBool:b != 0];
    }
    Fail(@"%@ returns the unexpected type %s.", name, r);
    return nil;
}

static id Get(id target, NSString *name) { return Call(target, name, @[], NULL); }

/// A new ReminderKit store. Every check uses its own, so nothing is read from a cache.
static id FreshStore(void) { return Get([NeedClass("REMStore") alloc], @"init"); }

static id ObjectID(const char *className, NSUUID *uuid) {
    id cls = (id)NeedClass(className);
    id result = nil;
    if ([cls respondsToSelector:NSSelectorFromString(@"objectIDWithUUID:")]) {
        result = Call(cls, @"objectIDWithUUID:", @[uuid], NULL);
    } else {
        id entity = Get(cls, @"cdEntityName");
        result = Call((id)NeedClass("REMObjectID"), @"objectIDWithUUID:entityName:", @[uuid, entity], NULL);
    }
    if (!result) Fail(@"Could not make an object ID for %s.", className);
    return result;
}

static NSUUID *ParseUUID(NSString *text, NSString *what) {
    NSUUID *u = [[[NSUUID alloc] initWithUUIDString:text] autorelease];
    if (!u) Fail(@"The EventKit identifier of the %@ is not a UUID.", what);
    return u;
}

static NSString *UUIDTextOf(id remObject) {
    id objectID = Get(remObject, Pick(remObject, @[@"remObjectID", @"objectID"]));
    return [[(NSUUID *)Get(objectID, @"uuid") UUIDString] uppercaseString];
}

// MARK: Runtime dump (names and type encodings only, no reminder data)

static void DumpMethods(Class c, const char *prefix, NSArray *filters) {
    unsigned count = 0;
    Method *list = class_copyMethodList(c, &count);
    NSMutableArray *lines = [NSMutableArray array];
    for (unsigned i = 0; i < count; i++) {
        const char *name = sel_getName(method_getName(list[i]));
        BOOL wanted = [filters count] == 0;
        for (NSString *f in filters)
            if (strstr(name, [f UTF8String])) wanted = YES;
        const char *types = method_getTypeEncoding(list[i]);
        if (wanted) [lines addObject:[NSString stringWithFormat:@"  %s%s  %s", prefix, name, types ? types : "?"]];
    }
    free(list);
    [lines sortUsingSelector:@selector(compare:)];
    for (NSString *l in lines) Say(@"%@", l);
}

static void DumpRuntime(void) {
    NSArray *all = @[];
    NSArray *classes = @[
        @[@"REMStore", @[@"init", @"fetchListWith", @"fetchReminderWith", @"ection"]],
        @[@"REMSaveRequest", @[@"init", @"updateList", @"ection", @"save"]],
        @[@"REMList", @[@"objectID", @"ObjectID", @"EntityName", @"ection", @"embership"]],
        @[@"REMReminder", @[@"objectID", @"ObjectID", @"EntityName", @"ection"]],
        @[@"REMListChangeItem", @[@"ection", @"embership"]],
        @[@"REMListSectionContextChangeItem", all],
        @[@"REMListSectionsDataView", all],
        @[@"REMListSection", @[@"isplayName", @"bjectID", @"EntityName", @"init"]],
        @[@"REMBaseSection", all],
        @[@"REMListSectionStorage", @[@"isplayName", @"bjectID"]],
        @[@"REMBaseSectionStorage", @[@"isplayName", @"bjectID"]],
        @[@"REMMembership", all],
        @[@"REMMemberships", all],
        @[@"REMObjectID", @[@"UUID", @"uuid", @"ntityName"]],
    ];
    Say(@"\n--- ReminderKit runtime (names and types only) ---");
    for (NSArray *entry in classes) {
        NSString *name = [entry objectAtIndex:0];
        Class c = objc_getClass([name UTF8String]);
        if (!c) { Say(@"%@: MISSING", name); continue; }
        Class s = class_getSuperclass(c);
        Say(@"%@ : %s", name, s ? class_getName(s) : "-");
        DumpMethods(object_getClass((id)c), "+", [entry objectAtIndex:1]);
        DumpMethods(c, "-", [entry objectAtIndex:1]);
    }
    Say(@"--- end of runtime ---\n");
}

// MARK: EventKit side

static EKEventStore *NewEventStore(void) { return [[[EKEventStore alloc] init] autorelease]; }

static EKCalendar *OpenTestList(EKEventStore *store) {
    EKCalendar *found = nil;
    NSUInteger matches = 0;
    for (EKCalendar *c in [store calendarsForEntityType:kReminderEntity])
        if ([[c title] isEqualToString:kListTitle]) { found = c; matches++; }
    if (matches > 1) Fail(@"There are %lu lists named MCP-Test. Keep one and run the probe again.", (unsigned long)matches);
    if (found) {
        Say(@"List MCP-Test: already there, reusing it.");
    } else {
        EKSource *source = nil;
        for (EKSource *s in [store sources])
            if ([s sourceType] == 2 && [[s title] isEqualToString:@"iCloud"]) source = s;
        if (!source) source = [(EKCalendar *)[store defaultCalendarForNewReminders] source];
        if (!source) Fail(@"No account that can hold reminder lists was found.");
        found = [EKCalendar calendarForEntityType:kReminderEntity eventStore:store];
        [found setTitle:kListTitle];
        [found setSource:source];
        NSError *e = nil;
        if (![store saveCalendar:found commit:YES error:&e]) Fail(@"Could not create MCP-Test: %@", ErrorText(e));
        Say(@"List MCP-Test: created.");
    }
    if (![found allowsContentModifications]) Fail(@"MCP-Test cannot be changed.");
    NSInteger type = [[found source] sourceType];
    BOOL iCloud = type == 2 && [[[found source] title] isEqualToString:@"iCloud"];
    Say(@"Account: type %ld, iCloud: %@", (long)type, iCloud ? @"yes" : @"NO (iPhone sync cannot be judged from this run)");
    return found;
}

static NSString *AddReminder(EKEventStore *store, EKCalendar *list, NSString *title, NSInteger day) {
    EKReminder *r = [EKReminder reminderWithEventStore:store];
    [r setCalendar:list];
    [r setTitle:title];
    [r setNotes:[NSString stringWithFormat:@"Notes of %@", title]];
    [r setPriority:5];
    NSDateComponents *due = [[[NSDateComponents alloc] init] autorelease];
    [due setYear:2031]; [due setMonth:1]; [due setDay:day]; [due setHour:9]; [due setMinute:30];
    [r setDueDateComponents:due];
    [r addAlarm:[EKAlarm alarmWithRelativeOffset:-1800]];
    [r addAlarm:[EKAlarm alarmWithAbsoluteDate:[NSDate dateWithTimeIntervalSinceNow:400 * 86400.0]]];
    [r addRecurrenceRule:[[[EKRecurrenceRule alloc] initRecurrenceWithFrequency:1 interval:2 end:nil] autorelease]];
    NSError *e = nil;
    if (![store saveReminder:r commit:YES error:&e]) Fail(@"Could not create a test reminder: %@", ErrorText(e));
    return [r calendarItemIdentifier];
}

static int gGaps;

/// Everything point 5 asks about, read through a fresh EKEventStore.
static NSString *Snapshot(NSString *identifier) {
    EKReminder *r = nil;
    int tries = 0;
    for (; tries < 20; tries++) {
        r = [NewEventStore() calendarItemWithIdentifier:identifier];
        if (r) break;
        [NSThread sleepForTimeInterval:0.5];
    }
    if (!r) return @"(reminder not found for 10 seconds)";
    // Worth knowing for the real feature, so a gap is reported even when the reminder comes back.
    if (tries > 0) {
        gGaps++;
        Say(@"NOTE  EventKit did not find a reminder by its identifier at first; it was back after %.1f s.", tries * 0.5);
    }
    NSMutableArray *alarms = [NSMutableArray array];
    for (EKAlarm *a in [r alarms])
        [alarms addObject:[a absoluteDate]
            ? [NSString stringWithFormat:@"at %.0f", [[a absoluteDate] timeIntervalSince1970]]
            : [NSString stringWithFormat:@"offset %.0f", [a relativeOffset]]];
    [alarms sortUsingSelector:@selector(compare:)];
    NSMutableArray *rules = [NSMutableArray array];
    for (EKRecurrenceRule *q in [r recurrenceRules])
        [rules addObject:[NSString stringWithFormat:@"freq %ld every %ld", (long)[q frequency], (long)[q interval]]];
    NSDateComponents *d = [r dueDateComponents];
    return [NSString stringWithFormat:
        @"title=%@ | notes=%@ | due=%ld-%ld-%ld %ld:%ld | alarms=%@ | repeats=%@ | priority=%lu | done=%d | list=%@",
        [r title], [r notes], (long)[d year], (long)[d month], (long)[d day], (long)[d hour], (long)[d minute],
        [alarms componentsJoinedByString:@", "], [rules componentsJoinedByString:@", "],
        (unsigned long)[r priority], (int)[r isCompleted], [[r calendar] calendarIdentifier]];
}

// MARK: ReminderKit side

static id FetchList(id store, NSUUID *listUUID) {
    NSError *e = nil;
    id list = Call(store, @"fetchListWithObjectID:error:", @[ObjectID("REMList", listUUID)], &e);
    if (!list) Fail(@"ReminderKit did not find MCP-Test by its EventKit identifier: %@", ErrorText(e));
    return list;
}

/// Section UUID -> title, through a fresh store.
static NSDictionary *ReadSections(NSUUID *listUUID) {
    id store = FreshStore();
    id view = Call([NeedClass("REMListSectionsDataView") alloc], @"initWithStore:", @[store], NULL);
    NSString *sel = Pick(view, @[@"fetchListSectionsWithListObjectID:error:", @"fetchListSectionsInList:error:"]);
    id arg = [sel hasPrefix:@"fetchListSectionsIn"] ? FetchList(store, listUUID) : ObjectID("REMList", listUUID);
    NSError *e = nil;
    id result = Call(view, sel, @[arg], &e);
    if (!result) Fail(@"%@ returned nothing: %@", sel, ErrorText(e));
    if (![result isKindOfClass:[NSArray class]])
        Fail(@"%@ returned a %@ instead of an array.", sel, NSStringFromClass([result class]));
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (id section in (NSArray *)result) [out setObject:Get(section, @"displayName") forKey:UUIDTextOf(section)];
    return out;
}

static NSString *gListText;

/// UUID of the section a reminder is in, or "none", through a fresh store.
static NSString *ReadSectionOf(NSString *reminderID) {
    id view = Call([NeedClass("REMListSectionsDataView") alloc], @"initWithStore:", @[FreshStore()], NULL);
    NSString *sel = Pick(view, @[@"fetchListSectionWithReminderID:error:"]);
    NSError *e = nil;
    id section = Call(view, sel, @[ObjectID("REMReminder", ParseUUID(reminderID, @"reminder"))], &e);
    if (section) {
        NSString *found = UUIDTextOf(section);
        // A reminder outside every section may be reported as being in the list itself.
        return [found isEqualToString:gListText] ? @"none" : found;
    }
    // -3009 is reported to mean "no such object", i.e. the reminder is in no section.
    if (e && [e code] != -3009) Fail(@"%@ failed: %@", sel, ErrorText(e));
    return @"none";
}

/// Starts a save request that changes MCP-Test, and nothing else.
static id BeginListChange(NSUUID *listUUID, id *saveRequest) {
    EKCalendar *match = nil;
    for (EKCalendar *c in [NewEventStore() calendarsForEntityType:kReminderEntity])
        if ([[[c calendarIdentifier] uppercaseString] isEqualToString:[[listUUID UUIDString] uppercaseString]]) match = c;
    if (!match || ![[match title] isEqualToString:kListTitle]) Fail(@"Safety stop: the target list is not MCP-Test.");
    id store = FreshStore();
    id list = FetchList(store, listUUID);
    if (![UUIDTextOf(list) isEqualToString:[[listUUID UUIDString] uppercaseString]])
        Fail(@"Safety stop: ReminderKit returned a different list.");
    *saveRequest = Call([NeedClass("REMSaveRequest") alloc], @"initWithStore:", @[store], NULL);
    id change = Call(*saveRequest, @"updateList:", @[list], NULL);
    id context = Get(change, @"sectionsContextChangeItem");
    if (!context) Fail(@"sectionsContextChangeItem is nil: this account may not support sections.");
    return context;
}

static void Save(id request) {
    NSError *e = nil;
    NSNumber *ok = Call(request, @"saveSynchronouslyWithError:", @[], &e);
    if (![ok boolValue]) Fail(@"saveSynchronouslyWithError: failed: %@", ErrorText(e));
}

static NSUUID *CreateSection(NSUUID *listUUID, NSString *title) {
    id request = nil;
    id context = BeginListChange(listUUID, &request);
    id section = Call(request, @"addListSectionWithDisplayName:toListSectionContextChangeItem:", @[title, context], NULL);
    if (!section) Fail(@"Adding a section returned nothing.");
    Save(request);
    for (int i = 0; i < 20; i++) {
        NSDictionary *now = ReadSections(listUUID);
        for (NSString *key in [now allKeys])
            if ([[now objectForKey:key] isEqualToString:title]) return ParseUUID(key, @"section");
        [NSThread sleepForTimeInterval:0.5];
    }
    Fail(@"The save reported success, but the new section is not listed after 10 seconds.");
    return nil;
}

/// The memberships of one save. `changes` maps reminder identifiers to the UUID of their new group.
static id MakeMemberships(NSDictionary *changes) {
    NSMutableDictionary *byMember = [NSMutableDictionary dictionary];
    for (NSString *reminderID in [changes allKeys]) {
        NSUUID *member = ParseUUID(reminderID, @"reminder");
        id membership = Call([NeedClass("REMMembership") alloc],
                             @"initWithMemberIdentifier:groupIdentifier:isObsolete:modifiedOn:",
                             @[member, [changes objectForKey:reminderID], [NSNumber numberWithBool:NO], [NSDate date]], NULL);
        [byMember setObject:membership forKey:member];
    }
    id result = Call([NeedClass("REMMemberships") alloc], @"initWithMembershipByMemberIdentifier:", @[byMember], NULL);
    for (NSString *reminderID in [changes allKeys]) {
        id group = Call(result, @"groupIdentifierOfMemberWithIdentifier:", @[ParseUUID(reminderID, @"reminder")], NULL);
        if (![group isEqual:[changes objectForKey:reminderID]]) Fail(@"REMMemberships did not keep a membership.");
    }
    return result;
}

/// One save request. `changes` maps reminder identifiers to a group: a section, or the list's own UUID for "no section".
static void SetMemberships(NSUUID *listUUID, NSDictionary *changes) {
    id request = nil;
    id context = BeginListChange(listUUID, &request);
    Call(context, @"setUnsavedMembershipsOfRemindersInSections:", @[MakeMemberships(changes)], NULL);
    Save(request);
}

/// Waits up to 10 seconds until every reminder is in the expected section ("none" = no section).
static BOOL Settled(NSArray *reminders, NSArray *expected) {
    for (int i = 0; i < 20; i++) {
        NSMutableArray *actual = [NSMutableArray array];
        for (NSString *r in reminders) [actual addObject:ReadSectionOf(r)];
        if ([actual isEqual:expected]) {
            Say(@"  read back through a fresh store after %.1f s: as expected", i * 0.5);
            return YES;
        }
        if (i == 19) Say(@"  expected %@\n  found    %@", [expected componentsJoinedByString:@", "],
                         [actual componentsJoinedByString:@", "]);
        [NSThread sleepForTimeInterval:0.5];
    }
    return NO;
}

static NSString *gResult[7];

static EKCalendar *ListWithUUID(EKEventStore *store, NSUUID *listUUID) {
    for (EKCalendar *c in [store calendarsForEntityType:kReminderEntity])
        if ([[[c calendarIdentifier] uppercaseString] isEqualToString:[[listUUID UUIDString] uppercaseString]] &&
            [[c title] isEqualToString:kListTitle]) return c;
    return nil;
}

/// Read-only: tells a reminder that is really gone from one that EventKit does not find by its identifier.
static void Diagnose(NSString *reminderID, NSUUID *listUUID) {
    EKEventStore *store = NewEventStore();
    EKCalendar *list = ListWithUUID(store, listUUID);
    NSArray *all = list ? RemindersInList(store, list) : nil;
    Say(@"Diagnosis for the reminder that was missing or changed (%@):", reminderID);
    Say(@"  EventKit finds the list: %@, reminders in it: %@", list ? @"yes" : @"no",
        all ? [NSString stringWithFormat:@"%lu", (unsigned long)[all count]] : @"no answer");
    for (EKReminder *r in all)
        if ([[r title] hasPrefix:@"Probe "]) Say(@"    %@  %@", [r calendarItemIdentifier], [r title]);
    NSError *e = nil;
    id rem = Call(FreshStore(), @"fetchReminderWithObjectID:error:",
                  @[ObjectID("REMReminder", ParseUUID(reminderID, @"reminder"))], &e);
    Say(@"  ReminderKit finds the reminder by its identifier: %@", rem ? @"yes" : ErrorText(e));
}

/// Read-only look at what earlier runs left in MCP-Test. Stops if their reminders are missing.
static void CheckEarlierRuns(EKEventStore *store, EKCalendar *list, NSUUID *listUUID) {
    NSDictionary *sections = ReadSections(listUUID);
    NSUInteger runs = 0, found = 0;
    for (NSString *key in [sections allKeys]) {
        NSString *title = [sections objectForKey:key];
        if ([title hasPrefix:@"Probe "] && strstr([title UTF8String], " section A")) runs++;
    }
    NSArray *all = RemindersInList(store, list);
    if (!all) Fail(@"EventKit did not list the reminders in MCP-Test.");
    for (EKReminder *r in all) {
        if (![[r title] hasPrefix:@"Probe "]) continue;
        found++;
        NSString *section = ReadSectionOf([r calendarItemIdentifier]);
        NSString *title = [sections objectForKey:section];
        Say(@"  left over: %@ | section: %@ | found by identifier: %@", [r title], title ? title : section,
            [NewEventStore() calendarItemWithIdentifier:[r calendarItemIdentifier]] ? @"yes" : @"no");
        // To compare with the "Created" lines of the report of that run.
        Say(@"    %@", Snapshot([r calendarItemIdentifier]));
    }
    Say(@"Earlier runs: %lu, their reminders still in MCP-Test: %lu of %lu", (unsigned long)runs,
        (unsigned long)found, (unsigned long)runs * 3);
    if (found < runs * 3)
        Fail(@"Reminders of an earlier run are missing. Unless you deleted them yourself, assigning them to a section lost them. Nothing was written in this run.");
}

static void CheckUnchanged(NSUUID *listUUID, NSArray *reminders, NSArray *before, NSString *step) {
    for (NSUInteger i = 0; i < [reminders count]; i++) {
        NSString *now = Snapshot([reminders objectAtIndex:i]);
        if ([now isEqualToString:[before objectAtIndex:i]]) continue;
        gResult[5] = @"FAIL";
        Diagnose([reminders objectAtIndex:i], listUUID);
        Fail(@"Point 5: reminder %lu changed after \"%@\".\n  before: %@\n  after:  %@", (unsigned long)i + 1, step, [before objectAtIndex:i], now);
    }
}

// MARK: The probe

static void Pass(int point, NSString *what) {
    gResult[point] = @"PASS";
    Say(@"PASS  point %d: %@", point, what);
}

static void Steps(void) {
    NSInteger status = [EKEventStore authorizationStatusForEntityType:kReminderEntity];
    Say(@"Reminders permission in this process: %ld (3 = full access)", (long)status);
    if (status != 3) Fail(@"This process has no Reminders permission.");

    if (!dlopen(REMINDERKIT, 2 /* RTLD_NOW */))
        Fail(@"ReminderKit could not be loaded: %s", dlerror());
    Say(@"ReminderKit loaded.");
    DumpRuntime();

    EKEventStore *store = NewEventStore();
    EKCalendar *list = OpenTestList(store);
    NSUUID *listUUID = ParseUUID([list calendarIdentifier], @"list");
    gListText = [[[listUUID UUIDString] uppercaseString] retain];

    CheckEarlierRuns(store, list, listUUID);

    NSString *tag = [NSString stringWithFormat:@"%ld", (long)[[NSDate date] timeIntervalSince1970] % 100000];
    NSMutableArray *reminders = [NSMutableArray array], *before = [NSMutableArray array];
    for (NSInteger i = 1; i <= 3; i++)
        [reminders addObject:AddReminder(store, list, [NSString stringWithFormat:@"Probe %@ reminder %ld", tag, (long)i], 10 + i)];
    [NSThread sleepForTimeInterval:2];
    for (NSString *r in reminders) {
        NSString *s = Snapshot(r);
        Say(@"Created: %@", s);
        [before addObject:s];
    }

    // Identifier mapping between EventKit and ReminderKit.
    for (NSUInteger i = 0; i < 3; i++) {
        NSError *e = nil;
        id rem = Call(FreshStore(), @"fetchReminderWithObjectID:error:",
                      @[ObjectID("REMReminder", ParseUUID([reminders objectAtIndex:i], @"reminder"))], &e);
        if (!rem) Fail(@"ReminderKit did not find reminder %lu by its EventKit identifier: %@", (unsigned long)i + 1, ErrorText(e));
    }
    FetchList(FreshStore(), listUUID);
    Say(@"OK    EventKit and ReminderKit use the same identifiers for the list and the reminders.");

    NSString *titleA = [NSString stringWithFormat:@"Probe %@ section A", tag];
    NSString *titleB = [NSString stringWithFormat:@"Probe %@ section B", tag];

    gResult[1] = @"FAIL";
    NSUUID *a = CreateSection(listUUID, titleA), *b = CreateSection(listUUID, titleB);
    NSString *aText = [[a UUIDString] uppercaseString], *bText = [[b UUIDString] uppercaseString];
    CheckUnchanged(listUUID, reminders, before, @"create sections");
    Pass(1, @"two sections created and listed afterwards");

    gResult[2] = @"FAIL";
    SetMemberships(listUUID, @{[reminders objectAtIndex:0]: a, [reminders objectAtIndex:1]: a});
    if (!Settled(reminders, @[aText, aText, @"none"])) Fail(@"Point 2: the assignment did not take effect.");
    CheckUnchanged(listUUID, reminders, before, @"assign two");
    Pass(2, @"two reminders assigned in one save");

    gResult[3] = @"FAIL";
    SetMemberships(listUUID, @{[reminders objectAtIndex:2]: a});
    if (!Settled(reminders, @[aText, aText, aText])) Fail(@"Point 3: the sections are not as expected.");
    CheckUnchanged(listUUID, reminders, before, @"assign the third");
    Pass(3, @"assigning a third reminder left the first two in place");

    gResult[4] = @"FAIL";
    SetMemberships(listUUID, @{[reminders objectAtIndex:2]: b});
    if (!Settled(reminders, @[aText, aText, bText])) Fail(@"Point 4: moving to another section did not take effect.");
    CheckUnchanged(listUUID, reminders, before, @"move");
    SetMemberships(listUUID, @{[reminders objectAtIndex:1]: listUUID});
    NSArray *final = @[aText, @"none", bText];
    if (!Settled(reminders, final)) Fail(@"Point 4: removing from the section did not take effect.");
    Pass(4, @"a reminder was moved and another removed from its section");

    gResult[5] = @"FAIL";
    [NSThread sleepForTimeInterval:10];
    if (!Settled(reminders, final)) Fail(@"The sections changed again after 10 seconds.");
    CheckUnchanged(listUUID, reminders, before, @"all steps");
    Pass(5, @"title, notes, due date, alarms, recurrence and priority unchanged");

    gResult[6] = @"PASS";
    Say(@"PASS  point 6: all of this ran in the process described at the top of this report");
    Say(@"\nWhat Reminders should now show in MCP-Test, on the Mac and on the iPhone:");
    Say(@"  %@: Probe %@ reminder 1", titleA, tag);
    Say(@"  %@: Probe %@ reminder 3", titleB, tag);
    Say(@"  no section: Probe %@ reminder 2", tag);
}

int ReportRuntime(void) {
    if (!dlopen(REMINDERKIT, 2 /* RTLD_NOW */)) {
        Say(@"ReminderKit could not be loaded: %s", dlerror());
        return 1;
    }
    DumpRuntime();
    int code = 1;
    @autoreleasepool {
        @try {
            // In-memory objects only: no store is opened and nothing is saved.
            NSString *member = @"11111111-1111-4111-8111-111111111111";
            NSUUID *group = ParseUUID(@"22222222-2222-4222-8222-222222222222", @"group");
            MakeMemberships(@{member: group});
            NSUUID *back = Get(ObjectID("REMReminder", group), @"uuid");
            if (![back isEqual:group]) Fail(@"REMObjectID did not keep its UUID.");
            // The section class must forward unknown properties to whatever its storage is.
            id section = [NeedClass("REMListSection") alloc];
            Call(section, @"setStorage:", @[group], NULL);
            if (![Get(section, @"UUIDString") isEqual:[group UUIDString]]) Fail(@"Forwarding to the storage failed.");
            Say(@"In-memory objects: OK");
            code = 0;
        } @catch (NSException *e) {
            Say(@"In-memory objects: %@: %@", [e name], [e reason]);
        }
    }
    return code;
}

int RunProbe(void) {
    int code = 1;
    for (int i = 1; i <= 6; i++) gResult[i] = @"NOT REACHED";
    @autoreleasepool {
        @try {
            Steps();
            code = 0;
        } @catch (NSException *e) {
            Say(@"STOPPED  %@: %@", [e name], [e reason]);
        }
        Say(@"\nSummary");
        for (int i = 1; i <= 6; i++) Say(@"  point %d: %@", i, gResult[i]);
        Say(@"  times EventKit briefly lost a reminder: %d", gGaps);
        Say(@"  iPhone sync: to be checked by you");
        Say(code == 0 ? @"RESULT: all automatic checks passed" : @"RESULT: not all checks passed");
    }
    return code;
}
