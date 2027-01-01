// The public EventKit API the probe uses (hand-written declarations).
#pragma once
@interface EKSource : NSObject
- (NSString *)title;
- (NSInteger)sourceType;  // 0 local, 1 Exchange, 2 CalDAV (iCloud)
@end
@interface EKEventStore : NSObject
+ (NSInteger)authorizationStatusForEntityType:(NSUInteger)t;
- (NSArray *)calendarsForEntityType:(NSUInteger)t;
- (NSArray *)sources;
- (id)defaultCalendarForNewReminders;
- (BOOL)saveCalendar:(id)c commit:(BOOL)f error:(NSError **)e;
- (BOOL)saveReminder:(id)r commit:(BOOL)f error:(NSError **)e;
- (id)calendarItemWithIdentifier:(NSString *)i;
@end
@interface EKCalendar : NSObject
+ (id)calendarForEntityType:(NSUInteger)t eventStore:(EKEventStore *)s;
- (NSString *)title;
- (void)setTitle:(NSString *)t;
- (EKSource *)source;
- (void)setSource:(EKSource *)s;
- (NSString *)calendarIdentifier;
- (BOOL)allowsContentModifications;
@end
@interface EKAlarm : NSObject
+ (id)alarmWithRelativeOffset:(NSTimeInterval)o;
+ (id)alarmWithAbsoluteDate:(NSDate *)d;
- (NSTimeInterval)relativeOffset;
- (NSDate *)absoluteDate;
@end
@interface EKRecurrenceRule : NSObject
- (id)initRecurrenceWithFrequency:(NSInteger)f interval:(NSInteger)i end:(id)e;
- (NSInteger)frequency;
- (NSInteger)interval;
@end
@interface EKReminder : NSObject
+ (id)reminderWithEventStore:(EKEventStore *)s;
- (NSString *)calendarItemIdentifier;
- (EKCalendar *)calendar;
- (void)setCalendar:(EKCalendar *)c;
- (NSString *)title;
- (void)setTitle:(NSString *)t;
- (NSString *)notes;
- (void)setNotes:(NSString *)t;
- (NSURL *)URL;
- (void)setURL:(NSURL *)u;
- (NSUInteger)priority;
- (void)setPriority:(NSUInteger)p;
- (BOOL)isCompleted;
- (NSDateComponents *)dueDateComponents;
- (void)setDueDateComponents:(NSDateComponents *)c;
- (NSArray *)alarms;
- (void)addAlarm:(EKAlarm *)a;
- (NSArray *)recurrenceRules;
- (void)addRecurrenceRule:(EKRecurrenceRule *)r;
@end
