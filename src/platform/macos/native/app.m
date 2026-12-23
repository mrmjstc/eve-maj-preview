// The app as macOS sees it: its one instance, the URLs and launches sent to it, its Dock icon, and quitting.
#import "internal.h"
#import <Carbon/Carbon.h>
#import <sys/file.h>

#define COMMAND_NOTIFICATION @"eve-maj-preview.command"

static MajText g_command;
static NSString *g_reopenText;
static void (*g_quit)(bool is_logout);

static void runCommand(NSString *text) {
    const char *bytes = text.UTF8String;
    if (g_command != NULL && bytes != NULL) g_command(bytes, strlen(bytes));
}

@interface MajAppDelegate : NSObject <NSApplicationDelegate>
@end

@implementation MajAppDelegate

- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    (void)application;
    for (NSURL *url in urls) runCommand(url.absoluteString);
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)application hasVisibleWindows:(BOOL)has_windows {
    (void)application;
    (void)has_windows;
    runCommand(g_reopenText);
    return NO;
}

// The app ends its own way, except at a logout, which a cancelled quit would stop.
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)application {
    (void)application;
    bool is_logout = [NSAppleEventManager.sharedAppleEventManager.currentAppleEvent attributeDescriptorForKeyword:kAEQuitReason] != nil;
    g_quit(is_logout);
    return is_logout ? NSTerminateNow : NSTerminateCancel;
}

// The configuration window asks about unsaved changes first.
- (void)closeWindow:(id)sender {
    if (!maj_dialog_close_if_key()) [NSApp.keyWindow performClose:sender];
}

- (void)commandArrived:(NSNotification *)notification { runCommand(notification.object); }

@end

static MajAppDelegate *g_appDelegate;

bool maj_instance_claim(const char *path) {
    // Kept open for as long as the process runs, but not by the programs it starts.
    int file = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    if (file < 0) return true;
    if (flock(file, LOCK_EX | LOCK_NB) == 0) return true;
    bool is_held = errno == EWOULDBLOCK;
    close(file);
    return !is_held;
}

void maj_instance_send(const char *text) {
    @autoreleasepool {
        NSString *command = [NSString stringWithUTF8String:text];
        if (command == nil) return;
        [NSDistributedNotificationCenter.defaultCenter postNotificationName:COMMAND_NOTIFICATION object:command userInfo:nil deliverImmediately:YES];
    }
}

static void quitOn(int number) {
    static NSMutableArray *sources;
    if (sources == nil) sources = [NSMutableArray array];
    signal(number, SIG_IGN);
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)number, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{ g_quit(false); });
    dispatch_resume(source);
    [sources addObject:source];
}

void maj_app_commands(MajText command, const char *reopen_text, void (*quit)(bool is_logout)) {
    g_command = command;
    g_reopenText = [NSString stringWithUTF8String:reopen_text];
    g_quit = quit;
    g_appDelegate = [MajAppDelegate new];
    NSApp.delegate = g_appDelegate;
    [NSDistributedNotificationCenter.defaultCenter addObserver:g_appDelegate selector:@selector(commandArrived:) name:COMMAND_NOTIFICATION object:nil suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    quitOn(SIGINT);
    quitOn(SIGTERM);
}

void maj_app_alert(const char *title, const char *message) {
    @autoreleasepool {
        NSAlert *alert = [NSAlert new];
        alert.messageText = [NSString stringWithUTF8String:title] ?: @"";
        alert.informativeText = [NSString stringWithUTF8String:message] ?: @"";
        [NSApp activateIgnoringOtherApps:YES];
        [alert runModal];
    }
}

static NSMenu *createMenuBar(void) {
    NSString *name = NSProcessInfo.processInfo.processName;
    NSMenu *app_menu = [NSMenu new];
    [app_menu addItemWithTitle:[@"Hide " stringByAppendingString:name] action:@selector(hide:) keyEquivalent:@"h"];
    [app_menu addItem:NSMenuItem.separatorItem];
    [app_menu addItemWithTitle:[@"Quit " stringByAppendingString:name] action:@selector(terminate:) keyEquivalent:@"q"];
    NSMenu *window_menu = [[NSMenu alloc] initWithTitle:@"Window"];
    [window_menu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [window_menu addItemWithTitle:@"Close" action:@selector(closeWindow:) keyEquivalent:@"w"];
    NSMenu *bar = [NSMenu new];
    [bar addItemWithTitle:@"" action:nil keyEquivalent:@""].submenu = app_menu;
    [bar addItemWithTitle:@"Window" action:nil keyEquivalent:@""].submenu = window_menu;
    return bar;
}

void maj_app_set_in_dock(bool is_in_dock) {
    if (is_in_dock && NSApp.mainMenu == nil) NSApp.mainMenu = createMenuBar();
    [NSApp setActivationPolicy:is_in_dock ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory];
}
