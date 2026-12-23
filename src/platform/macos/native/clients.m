// Other apps' windows: listing them through the window server, and moving, raising and watching them through Accessibility.
#import "internal.h"
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>
#import <libproc.h>

// How long the window list stays good, as one tick asks about every client several times.
#define SNAPSHOT_SECONDS 0.05
// A busy client answers late, and the app mustn't wait for it.
#define ACCESSIBILITY_TIMEOUT 0.25f
// How long one that didn't is left alone.
#define SILENT_SECONDS 3
#define FRONT_PROCESS_USER_GENERATED 0x200

typedef struct {
    OSStatus (*processForPid)(pid_t, ProcessSerialNumber *);
    CGError (*setFront)(ProcessSerialNumber *, uint32_t, uint32_t);
    CGError (*postEvent)(ProcessSerialNumber *, uint8_t *);
    AXError (*windowNumber)(AXUIElementRef, CGWindowID *);
} WindowServer;

static NSArray<NSDictionary *> *g_snapshot;
static NSDictionary<NSNumber *, NSDictionary *> *g_byNumber;
static CFAbsoluteTime g_snapshotTime;
// Only on g_accessibility, which runs one call at a time.
static NSMutableDictionary<NSNumber *, id> *g_elements;
static dispatch_queue_t g_accessibility;
@class MajClientWatch;
static NSMutableDictionary<NSNumber *, MajClientWatch *> *g_watches;
static MajClientReport g_report;
static MajForegroundChanged g_foregroundChanged;
// The client just switched to, raised once more when its app is active.
static uintptr_t g_activating;

// Not public, so looked up; without them a switch falls back to activating the whole app.
static const WindowServer *windowServer(void) {
    static WindowServer server;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        server.processForPid = dlsym(RTLD_DEFAULT, "GetProcessForPID");
        server.setFront = dlsym(RTLD_DEFAULT, "_SLPSSetFrontProcessWithOptions");
        server.postEvent = dlsym(RTLD_DEFAULT, "SLPSPostEventRecordTo");
        server.windowNumber = dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    });
    return &server;
}

static void forgetSnapshot(void) { g_snapshotTime = 0; }

static NSArray<NSDictionary *> *snapshot(void) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (g_snapshot != nil && now - g_snapshotTime < SNAPSHOT_SECONDS) return g_snapshot;
    NSArray<NSDictionary *> *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSMutableDictionary *by_number = [NSMutableDictionary dictionaryWithCapacity:windows.count];
    for (NSDictionary *window in windows) by_number[window[(id)kCGWindowNumber]] = window;
    g_snapshot = windows ?: @[];
    g_byNumber = by_number;
    g_snapshotTime = now;
    return g_snapshot;
}

static NSDictionary *infoOf(uintptr_t window) {
    snapshot();
    return g_byNumber[@(window)];
}

static pid_t ownerOf(uintptr_t window) { return [infoOf(window)[(id)kCGWindowOwnerPID] intValue]; }

static MajClientWindow describe(NSDictionary *window) {
    CGRect bounds = CGRectZero;
    CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)window[(id)kCGWindowBounds], &bounds);
    return (MajClientWindow){
        .window = [window[(id)kCGWindowNumber] unsignedLongValue],
        .process_id = [window[(id)kCGWindowOwnerPID] intValue],
        .rect = maj_rect_from_global(bounds),
        .is_on_screen = [window[(id)kCGWindowIsOnscreen] boolValue],
        .has_title = [window[(id)kCGWindowName] length] > 0,
    };
}

size_t maj_client_windows(MajClientWindow *windows, size_t capacity) {
    size_t count = 0;
    pid_t own = getpid();
    for (NSDictionary *window in snapshot()) {
        if (count == capacity) break;
        int layer = [window[(id)kCGWindowLayer] intValue];
        if (layer < 0 || layer >= CGWindowLevelForKey(kCGPopUpMenuWindowLevelKey)) continue;
        if ([window[(id)kCGWindowOwnerPID] intValue] == own) continue;
        windows[count++] = describe(window);
    }
    return count;
}

bool maj_client_window(uintptr_t window, MajClientWindow *found) {
    NSDictionary *info = infoOf(window);
    if (info == nil) return false;
    *found = describe(info);
    return true;
}

size_t maj_client_title(uintptr_t window, char *buffer, size_t capacity) {
    NSString *title = infoOf(window)[(id)kCGWindowName];
    NSUInteger length = 0;
    [title getBytes:buffer maxLength:capacity usedLength:&length encoding:NSUTF8StringEncoding options:0 range:NSMakeRange(0, title.length) remainingRange:NULL];
    return title.length > 0 ? length : 0;
}

// Accessibility

static void prepareAccessibility(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        g_accessibility = dispatch_queue_create("accessibility", DISPATCH_QUEUE_SERIAL);
        g_elements = [NSMutableDictionary dictionary];
    });
}

// On g_accessibility.
static AXUIElementRef elementOf(pid_t process_id, uintptr_t window) {
    id known = g_elements[@(window)];
    if (known != nil) return (__bridge AXUIElementRef)known;
    if (windowServer()->windowNumber == NULL) return NULL;
    id app = CFBridgingRelease(AXUIElementCreateApplication(process_id));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, ACCESSIBILITY_TIMEOUT);
    CFTypeRef value = NULL;
    if (AXUIElementCopyAttributeValue((__bridge AXUIElementRef)app, kAXWindowsAttribute, &value) != kAXErrorSuccess) return NULL;
    for (id candidate in (NSArray *)CFBridgingRelease(value)) {
        CGWindowID number = 0;
        if (windowServer()->windowNumber((__bridge AXUIElementRef)candidate, &number) != kAXErrorSuccess || number != window) continue;
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)candidate, ACCESSIBILITY_TIMEOUT);
        g_elements[@(window)] = candidate;
        return (__bridge AXUIElementRef)candidate;
    }
    return NULL;
}

// Whether `use` ran and succeeded; an element that fails is looked up again next time.
static bool withElement(uintptr_t window, AXError (^use)(AXUIElementRef element)) {
    if (!AXIsProcessTrusted()) return false;
    prepareAccessibility();
    pid_t process_id = ownerOf(window);
    if (process_id == 0) return false;
    __block bool succeeded = false;
    dispatch_sync(g_accessibility, ^{
        AXUIElementRef element = elementOf(process_id, window);
        if (element == NULL) return;
        succeeded = use(element) == kAXErrorSuccess;
        if (!succeeded) [g_elements removeObjectForKey:@(window)];
    });
    return succeeded;
}

// Asked every tick, so a client that didn't answer in time is left alone for a while. Main thread only.
static bool readFlag(uintptr_t window, CFStringRef attribute) {
    static NSMutableDictionary<NSNumber *, NSDate *> *silentUntil;
    if (silentUntil == nil) silentUntil = [NSMutableDictionary dictionary];
    if ([silentUntil[@(window)] timeIntervalSinceNow] > 0) return false;
    [silentUntil removeObjectForKey:@(window)];
    __block bool is_set = false;
    __block bool is_silent = false;
    withElement(window, ^AXError(AXUIElementRef element) {
        CFTypeRef value = NULL;
        AXError error = AXUIElementCopyAttributeValue(element, attribute, &value);
        if (error == kAXErrorSuccess) is_set = [CFBridgingRelease(value) boolValue];
        is_silent = error == kAXErrorCannotComplete;
        // A window without the attribute answers no.
        return error == kAXErrorAttributeUnsupported || error == kAXErrorNoValue ? kAXErrorSuccess : error;
    });
    if (is_silent) silentUntil[@(window)] = [NSDate dateWithTimeIntervalSinceNow:SILENT_SECONDS];
    return is_set;
}

static bool writeFlag(uintptr_t window, CFStringRef attribute, bool is_set) {
    bool succeeded = withElement(window, ^AXError(AXUIElementRef element) {
        return AXUIElementSetAttributeValue(element, attribute, is_set ? kCFBooleanTrue : kCFBooleanFalse);
    });
    forgetSnapshot();
    return succeeded;
}

// A window on screen isn't minimized, which saves asking its app.
bool maj_client_is_minimized(uintptr_t window) {
    NSDictionary *info = infoOf(window);
    if (info == nil || [info[(id)kCGWindowIsOnscreen] boolValue]) return false;
    return readFlag(window, kAXMinimizedAttribute);
}

bool maj_client_is_full_screen(uintptr_t window) { return readFlag(window, CFSTR("AXFullScreen")); }

bool maj_client_set_minimized(uintptr_t window, bool is_minimized) { return writeFlag(window, kAXMinimizedAttribute, is_minimized); }

bool maj_client_leave_full_screen(uintptr_t window) { return writeFlag(window, CFSTR("AXFullScreen"), false); }

bool maj_client_close(uintptr_t window) {
    return withElement(window, ^AXError(AXUIElementRef element) {
        CFTypeRef button = NULL;
        AXError error = AXUIElementCopyAttributeValue(element, kAXCloseButtonAttribute, &button);
        if (error != kAXErrorSuccess) return error;
        error = AXUIElementPerformAction(button, kAXPressAction);
        CFRelease(button);
        return error;
    });
}

bool maj_client_set_rect(uintptr_t window, MajPoint top_left, const MajPoint *size) {
    CGPoint position = CGPointMake((CGFloat)top_left.x / MAJ_PIXELS_PER_POINT, (CGFloat)top_left.y / MAJ_PIXELS_PER_POINT);
    CGSize extent = size != NULL ? CGSizeMake((CGFloat)size->x / MAJ_PIXELS_PER_POINT, (CGFloat)size->y / MAJ_PIXELS_PER_POINT) : CGSizeZero;
    bool has_size = size != NULL;
    bool succeeded = withElement(window, ^AXError(AXUIElementRef element) {
        AXValueRef point = AXValueCreate(kAXValueTypeCGPoint, &position);
        AXError error = AXUIElementSetAttributeValue(element, kAXPositionAttribute, point);
        if (error == kAXErrorSuccess && has_size) {
            AXValueRef dimensions = AXValueCreate(kAXValueTypeCGSize, &extent);
            error = AXUIElementSetAttributeValue(element, kAXSizeAttribute, dimensions);
            CFRelease(dimensions);
            // Again, as a window too large for its old screen is pushed back by the resize.
            if (error == kAXErrorSuccess) AXUIElementSetAttributeValue(element, kAXPositionAttribute, point);
        }
        CFRelease(point);
        return error;
    });
    forgetSnapshot();
    return succeeded;
}

// Switching

static AXError raiseElement(AXUIElementRef element) {
    CFTypeRef minimized = NULL;
    if (AXUIElementCopyAttributeValue(element, kAXMinimizedAttribute, &minimized) == kAXErrorSuccess) {
        if ([(__bridge id)minimized boolValue]) AXUIElementSetAttributeValue(element, kAXMinimizedAttribute, kCFBooleanFalse);
        CFRelease(minimized);
    }
    return AXUIElementPerformAction(element, kAXRaiseAction);
}

// The records a click on the window would send, so it gets the keyboard and not only its app.
static void makeKey(ProcessSerialNumber *process, uintptr_t window) {
    if (windowServer()->postEvent == NULL) return;
    uint8_t record[0xF8] = {0};
    uint32_t number = (uint32_t)window;
    record[0x04] = 0xF8;
    record[0x3A] = 0x10;
    memcpy(record + 0x3C, &number, sizeof number);
    memset(record + 0x20, 0xFF, 0x10);
    for (uint8_t phase = 1; phase <= 2; phase++) {
        record[0x08] = phase;
        windowServer()->postEvent(process, record);
    }
}

// Raised before the switch, as otherwise the client on top of the inactive ones shows through for a frame.
bool maj_client_activate(uintptr_t window) {
    pid_t process_id = ownerOf(window);
    if (process_id == 0) return false;
    withElement(window, ^AXError(AXUIElementRef element) { return raiseElement(element); });
    g_activating = window;
    forgetSnapshot();
    const WindowServer *server = windowServer();
    ProcessSerialNumber process = {0, 0};
    if (server->processForPid != NULL && server->setFront != NULL && server->processForPid(process_id, &process) == noErr &&
        server->setFront(&process, (uint32_t)window, FRONT_PROCESS_USER_GENERATED) == kCGErrorSuccess) {
        makeKey(&process, window);
        return true;
    }
    return [[NSRunningApplication runningApplicationWithProcessIdentifier:process_id] activateWithOptions:0];
}

// Once more now that it's active, so it also stays the top one of the inactive clients after the next switch away.
static void settleActivation(pid_t process_id) {
    uintptr_t window = g_activating;
    if (window == 0 || ownerOf(window) != process_id || !AXIsProcessTrusted()) return;
    g_activating = 0;
    prepareAccessibility();
    dispatch_async(g_accessibility, ^{
        AXUIElementRef element = elementOf(process_id, window);
        if (element != NULL) AXUIElementPerformAction(element, kAXRaiseAction);
    });
}

uintptr_t maj_foreground_window(void) {
    if (NSApp.active) return NSApp.keyWindow != nil ? (uintptr_t)NSApp.keyWindow.windowNumber : 0;
    pid_t front = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
    for (NSDictionary *window in snapshot()) {
        if ([window[(id)kCGWindowOwnerPID] intValue] != front || ![window[(id)kCGWindowIsOnscreen] boolValue]) continue;
        int layer = [window[(id)kCGWindowLayer] intValue];
        if (layer < 0 || layer >= CGWindowLevelForKey(kCGPopUpMenuWindowLevelKey)) continue;
        return [window[(id)kCGWindowNumber] unsignedLongValue];
    }
    return 0;
}

bool maj_foreground_watch(MajForegroundChanged changed) {
    static dispatch_once_t once;
    g_foregroundChanged = changed;
    dispatch_once(&once, ^{
        [NSWorkspace.sharedWorkspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification object:nil queue:nil usingBlock:^(NSNotification *notification) {
            NSRunningApplication *app = notification.userInfo[NSWorkspaceApplicationKey];
            forgetSnapshot();
            settleActivation(app.processIdentifier);
            if (g_foregroundChanged != NULL) g_foregroundChanged();
        }];
    });
    return true;
}

// Watching

@interface MajClientWatch : NSObject
@property(nonatomic) uintptr_t window;
@property(nonatomic) id observer;
@property(nonatomic) dispatch_source_t exit;
@end

@implementation MajClientWatch
@end

static void observed(AXObserverRef observer, AXUIElementRef element, CFStringRef notification, void *context) {
    (void)observer;
    (void)element;
    forgetSnapshot();
    if (g_report == NULL) return;
    uint32_t event = MajClientMinimized;
    if (CFEqual(notification, kAXTitleChangedNotification)) event = MajClientRenamed;
    if (CFEqual(notification, kAXUIElementDestroyedNotification)) event = MajClientDestroyed;
    g_report(event, (uintptr_t)context);
}

void maj_client_reports(MajClientReport report) { g_report = report; }

static id createObserver(uintptr_t window, pid_t process_id) {
    __block id element = nil;
    withElement(window, ^AXError(AXUIElementRef found) {
        element = (__bridge id)found;
        return kAXErrorSuccess;
    });
    AXObserverRef created = NULL;
    if (element == nil || AXObserverCreate(process_id, observed, &created) != kAXErrorSuccess) return nil;
    id observer = CFBridgingRelease(created);
    CFStringRef notifications[] = {kAXTitleChangedNotification, kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification};
    for (size_t index = 0; index < sizeof notifications / sizeof *notifications; index++) {
        if (AXObserverAddNotification(created, (__bridge AXUIElementRef)element, notifications[index], (void *)window) != kAXErrorSuccess) return nil;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), kCFRunLoopCommonModes);
    return observer;
}

bool maj_client_watch(uintptr_t window) {
    pid_t process_id = ownerOf(window);
    if (process_id == 0) return false;
    maj_client_unwatch(window);
    if (g_watches == nil) g_watches = [NSMutableDictionary dictionary];
    MajClientWatch *watch = [MajClientWatch new];
    watch.observer = createObserver(window, process_id);
    watch.exit = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)process_id, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(watch.exit, ^{
        forgetSnapshot();
        if (g_report != NULL) g_report(MajClientDestroyed, window);
    });
    dispatch_resume(watch.exit);
    g_watches[@(window)] = watch;
    return watch.observer != nil;
}

void maj_client_unwatch(uintptr_t window) {
    MajClientWatch *watch = g_watches[@(window)];
    if (watch == nil) return;
    dispatch_source_cancel(watch.exit);
    if (watch.observer != nil) CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource((__bridge AXObserverRef)watch.observer), kCFRunLoopCommonModes);
    [g_watches removeObjectForKey:@(window)];
}

size_t maj_process_path(int32_t process_id, char *buffer, size_t capacity) {
    int length = proc_pidpath(process_id, buffer, (uint32_t)MIN(capacity, (size_t)PROC_PIDPATHINFO_MAXSIZE));
    return length > 0 ? (size_t)length : 0;
}

int64_t maj_process_start_seconds(int32_t process_id) {
    struct proc_bsdinfo info;
    if (proc_pidinfo(process_id, PROC_PIDTBSDINFO, 0, &info, sizeof info) != sizeof info) return 0;
    return (int64_t)info.pbi_start_tvsec;
}
