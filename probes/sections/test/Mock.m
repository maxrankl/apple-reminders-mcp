// Stand-ins for EventKit and ReminderKit, only to exercise the probe's own logic on Linux.
// They follow the third-party notes; they prove nothing about the real frameworks.
#import <Foundation/Foundation.h>
#include <stdlib.h>
#include <string.h>
#include "EventKitDecl.h"
#include "ProbeCore.h"
static BOOL Mode(const char *m) { const char *e = getenv("MODE"); return e && !strcmp(e, m); }
static NSMutableArray *cals, *sections; static NSMutableDictionary *items, *members;
static NSString *U(void) { return [[NSUUID UUID] UUIDString]; }
@implementation EKSource
- (NSString *)title { return @"iCloud"; }
- (NSInteger)sourceType { return 2; }
@end
@implementation EKCalendar { NSString *t, *i; EKSource *s; }
+ (id)calendarForEntityType:(NSUInteger)x eventStore:(EKEventStore *)e { EKCalendar *c = [self new]; c->i = [U() retain]; return c; }
- (NSString *)title { return t; }
- (void)setTitle:(NSString *)x { t = [x copy]; }
- (EKSource *)source { return s; }
- (void)setSource:(EKSource *)x { s = [x retain]; }
- (NSString *)calendarIdentifier { return i; }
- (BOOL)allowsContentModifications { return YES; }
@end
@implementation EKAlarm { double o; NSDate *d; }
+ (id)alarmWithRelativeOffset:(NSTimeInterval)x { EKAlarm *a = [self new]; a->o = x; return a; }
+ (id)alarmWithAbsoluteDate:(NSDate *)x { EKAlarm *a = [self new]; a->d = [x retain]; return a; }
- (NSTimeInterval)relativeOffset { return o; }
- (NSDate *)absoluteDate { return d; }
@end
@implementation EKRecurrenceRule { NSInteger f, n; }
- (id)initRecurrenceWithFrequency:(NSInteger)a interval:(NSInteger)b end:(id)e { self = [super init]; f = a; n = b; return self; }
- (NSInteger)frequency { return f; }
- (NSInteger)interval { return n; }
@end
@implementation EKReminder { @public NSString *i, *t, *n; EKCalendar *c; NSUInteger p; NSDateComponents *d; NSMutableArray *al, *ru; }
+ (id)reminderWithEventStore:(EKEventStore *)s { EKReminder *r = [self new]; r->i = [U() retain]; r->al = [NSMutableArray new]; r->ru = [NSMutableArray new]; return r; }
- (NSString *)calendarItemIdentifier { return i; }
- (EKCalendar *)calendar { return c; }
- (void)setCalendar:(EKCalendar *)x { c = [x retain]; }
- (NSString *)title { return t; }
- (void)setTitle:(NSString *)x { t = [x copy]; }
- (NSString *)notes { return n; }
- (void)setNotes:(NSString *)x { n = [x copy]; }
- (NSURL *)URL { return nil; }
- (void)setURL:(NSURL *)u {}
- (NSUInteger)priority { return p; }
- (void)setPriority:(NSUInteger)x { p = x; }
- (BOOL)isCompleted { return NO; }
- (NSDateComponents *)dueDateComponents { return d; }
- (void)setDueDateComponents:(NSDateComponents *)x { d = [x retain]; }
- (NSArray *)alarms { return al; }
- (void)addAlarm:(EKAlarm *)a { [al addObject:a]; }
- (NSArray *)recurrenceRules { return ru; }
- (void)addRecurrenceRule:(EKRecurrenceRule *)r { [ru addObject:r]; }
@end
@implementation EKEventStore
+ (NSInteger)authorizationStatusForEntityType:(NSUInteger)t { return 3; }
- (NSArray *)calendarsForEntityType:(NSUInteger)t { return cals; }
- (NSArray *)sources { return @[[[EKSource new] autorelease]]; }
- (id)defaultCalendarForNewReminders { return nil; }
- (BOOL)saveCalendar:(id)c commit:(BOOL)f error:(NSError **)e { [cals addObject:c]; return YES; }
- (BOOL)saveReminder:(id)r commit:(BOOL)f error:(NSError **)e { [items setObject:r forKey:[r calendarItemIdentifier]]; return YES; }
- (id)calendarItemWithIdentifier:(NSString *)i {
    static int calls; calls++;  // "gap": not found twice, then back. "lost": gone once sections are assigned.
    if (Mode("gap") && [members count] && (calls % 7) < 2) return nil;
    return [items objectForKey:i]; }
@end
// ReminderKit
@interface REMObjectID : NSObject { @public NSUUID *u; } @end
@implementation REMObjectID
- (NSUUID *)uuid { return u; }
@end
@interface REMObj : NSObject { @public NSString *i, *name; } @end
@implementation REMObj
+ (id)objectIDWithUUID:(NSUUID *)u { REMObjectID *o = [REMObjectID new]; o->u = [u retain]; return o; }
- (id)remObjectID { return [REMObj objectIDWithUUID:[[[NSUUID alloc] initWithUUIDString:i] autorelease]]; }
@end
@interface REMList : REMObj @end
@implementation REMList @end
@interface REMReminder : REMObj @end
@implementation REMReminder @end
@interface SectionStorage : NSObject { @public NSString *name; } @end
@implementation SectionStorage
- (NSString *)displayName { return name; }
@end
// Like the real class: displayName lives in the storage object and is only forwarded.
@interface REMListSection : NSObject { @public NSString *i; SectionStorage *st; } @end
@implementation REMListSection
- (id)remObjectID { return [REMObj objectIDWithUUID:[[[NSUUID alloc] initWithUUIDString:i] autorelease]]; }
- (BOOL)respondsToSelector:(SEL)s { return [super respondsToSelector:s] || [st respondsToSelector:s]; }
- (id)forwardingTargetForSelector:(SEL)s { return st; }
@end
@interface REMStore : NSObject @end
@implementation REMStore
- (id)fetchListWithObjectID:(REMObjectID *)o error:(NSError **)e { REMList *l = [REMList new]; l->i = [[o->u UUIDString] retain]; return l; }
- (id)fetchReminderWithObjectID:(REMObjectID *)o error:(NSError **)e { return [items objectForKey:[o->u UUIDString]]; }
@end
@interface REMMembership : NSObject { @public NSUUID *m, *g; BOOL ob; NSDate *d; } @end
@implementation REMMembership
- (id)initWithMemberIdentifier:(NSUUID *)a groupIdentifier:(NSUUID *)b isObsolete:(BOOL)c modifiedOn:(NSDate *)x { self = [super init]; m = [a retain]; g = [b retain]; ob = c; d = [x retain]; return self; }
@end
@interface REMMemberships : NSObject { @public NSDictionary *d; } @end
@implementation REMMemberships
- (id)initWithMembershipByMemberIdentifier:(NSDictionary *)x { self = [super init]; d = [x copy]; return self; }
- (id)groupIdentifierOfMemberWithIdentifier:(NSUUID *)u { return ((REMMembership *)[d objectForKey:u])->g; }
@end
@interface REMListSectionContextChangeItem : NSObject { @public REMMemberships *un; } @end
@implementation REMListSectionContextChangeItem
- (void)setUnsavedMembershipsOfRemindersInSections:(REMMemberships *)x { if (Mode("throw")) [NSException raise:@"Boom" format:@"inside"]; un = [x retain]; }
@end
@interface REMListChangeItem : NSObject { @public REMListSectionContextChangeItem *c; } @end
@implementation REMListChangeItem
- (id)sectionsContextChangeItem { return c; }
@end
@interface REMSaveRequest : NSObject { REMListChangeItem *ci; NSMutableArray *add; } @end
@implementation REMSaveRequest
- (id)initWithStore:(REMStore *)s { self = [super init]; add = [NSMutableArray new]; return self; }
- (id)updateList:(REMList *)l { ci = [REMListChangeItem new]; ci->c = [REMListSectionContextChangeItem new]; return ci; }
- (id)addListSectionWithDisplayName:(NSString *)n toListSectionContextChangeItem:(id)c { REMListSection *s = [REMListSection new]; s->i = [U() retain]; s->st = [SectionStorage new]; s->st->name = [n copy]; [add addObject:s]; return s; }
- (BOOL)saveSynchronouslyWithError:(NSError **)e {
    if (Mode("error")) { if (e) *e = [NSError errorWithDomain:@"REM" code:-1 userInfo:nil]; return NO; }
    [sections addObjectsFromArray:add];
    if (ci->c->un) {
        if (Mode("replace")) [members removeAllObjects];
        for (REMMembership *m in [ci->c->un->d allValues]) {
            [members setObject:[m->g UUIDString] forKey:[m->m UUIDString]];
            if (Mode("lost")) [items removeObjectForKey:[m->m UUIDString]];
            if (Mode("title")) [[items objectForKey:[m->m UUIDString]] setNotes:@"lost"];
        }
    }
    return YES; }
@end
@interface REMListSectionsDataView : NSObject @end
@implementation REMListSectionsDataView
- (id)initWithStore:(id)s { return [super init]; }
- (id)fetchListSectionsWithListObjectID:(id)o error:(NSError **)e { return sections; }
- (id)fetchListSectionWithReminderID:(REMObjectID *)o error:(NSError **)e {
    NSString *g = [members objectForKey:[o->u UUIDString]];
    for (REMListSection *s in sections) if ([s->i isEqualToString:g]) return s;
    if (e) *e = [NSError errorWithDomain:@"com.apple.reminderkit" code:-3009 userInfo:nil];
    return nil; }
@end
NSArray *RemindersInList(EKEventStore *s, EKCalendar *l) { return [items allValues]; }
int main(void) { @autoreleasepool {
    cals = [NSMutableArray new]; sections = [NSMutableArray new]; items = [NSMutableDictionary new]; members = [NSMutableDictionary new];
    ReportStart();
    if (Mode("earlier")) { REMListSection *s = [REMListSection new]; s->i = [U() retain]; s->st = [SectionStorage new]; s->st->name = @"Probe 1 section A"; [sections addObject:s]; }
    return RunProbe(); } }
