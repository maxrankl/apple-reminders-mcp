#pragma once
/// Runs the whole probe in the current process, appending to the report file. Returns 0 if all pass.
int RunProbe(void);
/// Loads ReminderKit and reports its classes and methods. Returns 0 if the framework loads.
int ReportRuntime(void);
void ReportStart(void);
void Say(NSString *format, ...);
NSString *ReportPath(void);
@class EKEventStore, EKCalendar;
/// All reminders of one list, through EventKit's asynchronous fetch. nil if it did not answer.
NSArray *RemindersInList(EKEventStore *store, EKCalendar *list);
