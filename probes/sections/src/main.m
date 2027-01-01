// Sections Probe 3.app: the same structure as Reminders MCP.app.
//   opened by double-click   small window; asks for the Reminders permission, registers the
//                            background agent, tells it to run, shows the report, unregisters it
//   --agent                  started by launchd; runs the probe (ProbeCore.m)
//   --agent-test             registers the agent, checks that it starts, and removes it (for CI)
//   --runtime                only lists the ReminderKit classes and methods in the report (for CI);
//                            needs no permission and touches no reminders
#include "Apple.h"
#include "ProbeCore.h"

#define AGENT "io.github.maxrankl.reminders-sections-probe-3.agent"

// libdispatch and libxpc (public C API)
typedef void *obj;
typedef struct dispatch_queue_s { int unused; } dispatch_queue_s;
extern dispatch_queue_s _dispatch_main_q;
obj dispatch_get_global_queue(long, unsigned long);
void dispatch_async(obj, void (^)(void));
void dispatch_sync(obj, void (^)(void));
void dispatch_main(void) __attribute__((noreturn));
obj dispatch_semaphore_create(long);
long dispatch_semaphore_wait(obj, uint64_t);
long dispatch_semaphore_signal(obj);
uint64_t dispatch_time(uint64_t, int64_t);
#define FOREVER (~0ull)
#define SECONDS(n) dispatch_time(0, (int64_t)(n) * 1000000000ll)
obj xpc_connection_create_mach_service(const char *, obj, uint64_t);
void xpc_connection_set_event_handler(obj, void (^)(obj));
void xpc_connection_resume(obj);
obj xpc_retain(obj);
void xpc_connection_cancel(obj);
void xpc_connection_send_message(obj, obj);
void xpc_connection_send_message_with_reply(obj, obj, obj, void (^)(obj));
void xpc_connection_send_barrier(obj, void (^)(void));
obj xpc_dictionary_create(const char *const *, const obj *, size_t);
obj xpc_dictionary_create_reply(obj);
obj xpc_dictionary_get_remote_connection(obj);
void xpc_dictionary_set_int64(obj, const char *, int64_t);
int64_t xpc_dictionary_get_int64(obj, const char *);
obj xpc_get_type(obj);
extern char _xpc_type_dictionary, _xpc_type_connection;

void *popen(const char *, const char *);
char *fgets(char *, int, void *);
int pclose(void *);
unsigned getuid(void);

// AppKit, ServiceManagement and EventKit (public API)
@interface NSApplication : NSObject
+ (NSApplication *)sharedApplication;
- (BOOL)setActivationPolicy:(NSInteger)p;
- (void)setDelegate:(id)d;
- (void)activateIgnoringOtherApps:(BOOL)f;
- (void)run;
- (void)terminate:(id)s;
@end
@interface NSView : NSObject
- (void)setFrame:(NSRect)r;
- (void)addSubview:(NSView *)v;
@end
@interface NSTextField : NSView
+ (id)wrappingLabelWithString:(NSString *)s;
- (void)setStringValue:(NSString *)s;
@end
@interface NSWindow : NSObject
- (id)initWithContentRect:(NSRect)r styleMask:(NSUInteger)m backing:(NSUInteger)b defer:(BOOL)d;
- (void)setTitle:(NSString *)t;
- (NSView *)contentView;
- (void)center;
- (void)makeKeyAndOrderFront:(id)s;
- (void)setReleasedWhenClosed:(BOOL)f;
@end
@interface NSAlert : NSObject
- (void)setMessageText:(NSString *)t;
- (void)setInformativeText:(NSString *)t;
- (id)addButtonWithTitle:(NSString *)t;
- (NSInteger)runModal;
@end
@interface NSWorkspace : NSObject
+ (NSWorkspace *)sharedWorkspace;
- (void)activateFileViewerSelectingURLs:(NSArray *)u;
@end
@interface SMAppService : NSObject
+ (SMAppService *)agentServiceWithPlistName:(NSString *)n;
+ (void)openSystemSettingsLoginItems;
- (BOOL)registerAndReturnError:(NSError **)e;
- (BOOL)unregisterAndReturnError:(NSError **)e;
- (NSInteger)status;  // 0 not registered, 1 enabled, 2 requires approval, 3 not found
@end
@interface EKEventStore : NSObject
+ (NSInteger)authorizationStatusForEntityType:(NSUInteger)t;
- (void)requestFullAccessToRemindersWithCompletion:(void (^)(BOOL, NSError *))c;
- (void)requestAccessToEntityType:(NSUInteger)t completion:(void (^)(BOOL, NSError *))c;
@end

@interface EKEventStore (Fetching)
- (id)predicateForRemindersInCalendars:(NSArray *)c;
- (id)fetchRemindersMatchingPredicate:(id)p completion:(void (^)(NSArray *))c;
@end

NSArray *RemindersInList(EKEventStore *store, EKCalendar *list) {
    __block NSArray *result = nil;
    obj done = dispatch_semaphore_create(0);
    [store fetchRemindersMatchingPredicate:[store predicateForRemindersInCalendars:@[(id)list]]
                                completion:^(NSArray *found) {
                                    result = [found retain];
                                    dispatch_semaphore_signal(done);
                                }];
    return dispatch_semaphore_wait(done, SECONDS(20)) == 0 ? result : nil;
}

// MARK: Agent

static int RunAgent(void) {
    obj queue = dispatch_get_global_queue(0, 0);
    obj listener = xpc_connection_create_mach_service(AGENT, NULLPTR, 1 /* listener */);
    xpc_connection_set_event_handler(listener, ^(obj peer) {
        if (xpc_get_type(peer) != (obj)&_xpc_type_connection) return;
        xpc_retain(peer);
        xpc_connection_set_event_handler(peer, ^(obj message) {
            if (xpc_get_type(message) != (obj)&_xpc_type_dictionary) return;
            obj reply = xpc_dictionary_create_reply(message);
            if (!reply) return;
            if (!xpc_dictionary_get_int64(message, "run")) {  // only asked whether it is alive
                Say(@"Background agent started: pid %d, parent pid %d (1 = launchd), bundle %@",
                    getpid(), getppid(), [[NSBundle mainBundle] bundleIdentifier]);
                xpc_connection_send_message(peer, reply);
                return;
            }
            dispatch_async(queue, ^{
                Say(@"\nProbe process: pid %d, parent pid %d (1 = launchd), bundle %@",
                    getpid(), getppid(), [[NSBundle mainBundle] bundleIdentifier]);
                int code = RunProbe();
                xpc_dictionary_set_int64(reply, "code", code);
                xpc_connection_send_message(peer, reply);
                xpc_connection_send_barrier(peer, ^{ exit(0); });
            });
        });
        xpc_connection_resume(peer);
    });
    xpc_connection_resume(listener);
    dispatch_main();
}

// MARK: Window

static NSTextField *gLabel;

static void OnMain(void (^block)(void)) { dispatch_sync(&_dispatch_main_q, block); }
static void Status(NSString *text) { if (gLabel) OnMain(^{ [gLabel setStringValue:text]; }); }

static NSInteger Ask(NSString *title, NSString *text, NSString *button, NSString *other) {
    NSAlert *alert = [[[NSAlert alloc] init] autorelease];
    [alert setMessageText:title];
    [alert setInformativeText:text];
    [alert addButtonWithTitle:button];
    if (other) [alert addButtonWithTitle:other];
    [[NSApplication sharedApplication] activateIgnoringOtherApps:YES];
    return [alert runModal];  // 1000 = first button
}

static NSInteger AskFromWorker(NSString *title, NSString *text, NSString *button, NSString *other) {
    __block NSInteger answer = 0;
    OnMain(^{ answer = Ask(title, text, button, other); });
    return answer;
}

static BOOL GetPermission(void) {
    if ([EKEventStore authorizationStatusForEntityType:1] == 3) return YES;
    EKEventStore *store = [[EKEventStore alloc] init];
    obj done = dispatch_semaphore_create(0);
    void (^finished)(BOOL, NSError *) = ^(BOOL ok, NSError *e) {
        if (e) Say(@"Permission request: %@ %ld", [e domain], (long)[e code]);
        dispatch_semaphore_signal(done);
    };
    if ([store respondsToSelector:@selector(requestFullAccessToRemindersWithCompletion:)])
        [store requestFullAccessToRemindersWithCompletion:finished];
    else
        [store requestAccessToEntityType:1 completion:finished];
    dispatch_semaphore_wait(done, FOREVER);
    return [EKEventStore authorizationStatusForEntityType:1] == 3;
}

static BOOL RegisterAgent(SMAppService *service) {
    NSError *e = nil;
    if ([service status] == 1) {  // left over from an earlier, interrupted run
        [service unregisterAndReturnError:&e];
        [NSThread sleepForTimeInterval:3];
    }
    e = nil;
    BOOL ok = [service registerAndReturnError:&e];
    if (!ok && [service status] != 2) {
        Say(@"STOPPED  The background agent could not be registered: %@ %ld (%@), status %ld", [e domain],
            (long)[e code], [e localizedDescription], (long)[service status]);
        return NO;
    }
    if ([service status] == 2 && !gLabel) {
        Say(@"STOPPED  The background agent needs approval in Login Items & Extensions.");
        return NO;
    }
    if ([service status] == 2) {
        AskFromWorker(@"Allow the background item",
                      @"macOS wants you to allow it. In the settings page that opens next, turn on "
                      @"\"Sections Probe 3\" under \"Allow in the Background\", then come back here.",
                      @"Open settings", nil);
        OnMain(^{ [SMAppService openSystemSettingsLoginItems]; });
        Status(@"Waiting for you to turn on \"Sections Probe 3\" in System Settings, Login Items & Extensions…");
        for (int i = 0; i < 300 && [service status] != 1; i++) [NSThread sleepForTimeInterval:1];
    }
    Say(@"Background agent status: %ld (1 = enabled)", (long)[service status]);
    return [service status] == 1;
}

/// Sends one message to the agent. Returns its answer code, or -1 if it did not answer in time.
static int AskAgent(BOOL run, int seconds) {
    __block int code = -1;
    obj done = dispatch_semaphore_create(0);
    obj queue = dispatch_get_global_queue(0, 0);
    obj connection = xpc_connection_create_mach_service(AGENT, queue, 0);
    xpc_connection_set_event_handler(connection, ^(obj event) {});
    xpc_connection_resume(connection);
    obj message = xpc_dictionary_create(NULLPTR, NULLPTR, 0);
    xpc_dictionary_set_int64(message, "run", run);
    xpc_connection_send_message_with_reply(connection, message, queue, ^(obj reply) {
        if (xpc_get_type(reply) == (obj)&_xpc_type_dictionary) code = (int)xpc_dictionary_get_int64(reply, "code");
        dispatch_semaphore_signal(done);
    });
    dispatch_semaphore_wait(done, SECONDS(seconds));
    int result = code;
    xpc_connection_cancel(connection);
    return result;
}

/// What launchd says about the agent (read-only), limited to the lines about its state.
static void ReportLaunchd(void) {
    void *pipe = popen([[NSString stringWithFormat:@"/bin/launchctl print gui/%u/%s 2>&1", getuid(), AGENT] UTF8String], "r");
    if (!pipe) return;
    Say(@"launchd says:");
    char line[512];
    const char *keys[] = {"state", "exit", "runs", "spawn", "reason", "constraint", "Could not"};
    while (fgets(line, sizeof line, pipe)) {
        size_t n = strlen(line);
        if (n && line[n - 1] == 10) line[n - 1] = 0;
        for (int i = 0; i < 7; i++)
            if (strstr(line, keys[i])) { Say(@"  %s", line); break; }
    }
    pclose(pipe);
}

/// Registers the agent and makes sure that it really starts. If launchd does not start it,
/// reports why and registers it once more, as Reminders MCP does after an update.
static BOOL StartAgent(SMAppService *service) {
    for (int attempt = 1; attempt <= 2; attempt++) {
        if (!RegisterAgent(service)) return NO;
        if (AskAgent(NO, 15) == 0) return YES;
        Say(@"NOTE  The background agent did not start within 15 seconds (attempt %d).", attempt);
        ReportLaunchd();
    }
    Say(@"STOPPED  launchd did not start the background agent. Nothing was written to Reminders.");
    return NO;
}

static void Work(void) {
    ReportStart();
    Say(@"macOS %@", [[NSProcessInfo processInfo] operatingSystemVersionString]);
    NSString *path = [[NSBundle mainBundle] bundlePath];
    BOOL inApplications = [path hasPrefix:@"/Applications/"];
    Say(@"App is in /Applications: %@", inApplications ? @"yes" : @"no");
    int code = -1;
    if (!inApplications) {
        Say(@"STOPPED  The app must be in the Applications folder.");
        AskFromWorker(@"Move the app first", @"Drag \"Sections Probe 3\" into your Applications folder, then open it from there.",
                      @"Quit", nil);
        OnMain(^{ [[NSApplication sharedApplication] terminate:nil]; });
        return;
    }
    Status(@"Waiting for the Reminders permission…");
    if (!GetPermission()) {
        Say(@"STOPPED  Reminders access was not granted (status %ld).", (long)[EKEventStore authorizationStatusForEntityType:1]);
    } else {
        SMAppService *service = [SMAppService agentServiceWithPlistName:@AGENT ".plist"];
        Status(@"Starting the background agent…");
        if (StartAgent(service)) {
            Status(@"Running the checks in MCP-Test. This usually takes one to two minutes, and 8 at most…");
            code = AskAgent(YES, 480);
            if (code < 0) Say(@"STOPPED  The background agent crashed or did not finish within 8 minutes.");
        }
        NSError *e = nil;
        BOOL removed = [service unregisterAndReturnError:&e];
        Say(@"Background agent removed again: %@", removed ? @"yes" : [e localizedDescription]);
    }
    Status(@"Finished.");
    AskFromWorker(code == 0 ? @"All automatic checks passed" : @"The probe stopped early",
                  code == 0 ? @"The report opens in Finder next. Please send it back, and compare the end of it with Reminders on this Mac and on your iPhone."
                            : @"The report opens in Finder next. Please send it back: it says what went wrong.",
                  @"Show report", nil);
    OnMain(^{
        [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[[NSURL fileURLWithPath:ReportPath()]]];
        [[NSApplication sharedApplication] terminate:nil];
    });
}

@interface ProbeDelegate : NSObject
@end
@implementation ProbeDelegate
- (void)applicationDidFinishLaunching:(id)notification {
    NSRect frame = {0, 0, 440, 110}, inner = {20, 20, 400, 70};
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:1 backing:2 defer:NO];
    [window setReleasedWhenClosed:NO];
    [window setTitle:@"Sections Probe 3"];
    gLabel = [[NSTextField wrappingLabelWithString:@"Ready."] retain];
    [gLabel setFrame:inner];
    [[window contentView] addSubview:gLabel];
    [window center];
    [window makeKeyAndOrderFront:nil];
    NSInteger answer = Ask(@"Test Reminders sections?",
        @"This adds three reminders and two sections to the list MCP-Test (created if it is missing) using a "
        @"private Apple framework. It writes to no other list, deletes nothing and uses no network.\n\n"
        @"The result is saved as Sections-Probe-Report.txt in your home folder.",
        @"Start", @"Cancel");
    if (answer != 1000) { [[NSApplication sharedApplication] terminate:nil]; return; }
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ @autoreleasepool { Work(); } });
}
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc > 1 && strcmp(argv[1], "--agent") == 0) return RunAgent();
        if (argc > 1 && strcmp(argv[1], "--agent-test") == 0) {
            ReportStart();
            SMAppService *service = [SMAppService agentServiceWithPlistName:@AGENT ".plist"];
            BOOL ok = StartAgent(service);
            [service unregisterAndReturnError:NULLPTR];
            return ok ? 0 : 1;
        }
        if (argc > 1 && strcmp(argv[1], "--runtime") == 0) { ReportStart(); return ReportRuntime(); }
        NSApplication *app = [NSApplication sharedApplication];
        [app setActivationPolicy:0];
        [app setDelegate:[[ProbeDelegate alloc] init]];
        [app run];
    }
    return 0;
}
