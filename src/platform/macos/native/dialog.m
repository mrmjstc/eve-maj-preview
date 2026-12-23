// The configuration window, which the toolkit makes: its input shown to the app first, and its close button asking the app.
#import "internal.h"

#define WHEEL_NOTCH 120

@interface MajDialog : NSObject
@property(nonatomic) NSWindow *window;
@property(nonatomic) id monitor;
@property(nonatomic) id focusObserver;
@end

static MajDialog *g_dialog;
static MajDialogInput g_input;

@implementation MajDialog

// Past the app, the toolkit's own delegate closes the window.
- (void)close:(id)sender {
    (void)sender;
    if (g_input(MajDialogCloseRequested, 0)) return;
    if ([self.window.delegate windowShouldClose:self.window]) [self.window close];
    // The toolkit only looks after its next event, which a close from the tray or a hotkey doesn't bring.
    maj_loop_wake();
}

@end

static bool isModifierDown(NSEvent *event) {
    switch (event.keyCode) {
        case 0x36: case 0x37: return event.modifierFlags & NSEventModifierFlagCommand;
        case 0x38: case 0x3C: return event.modifierFlags & NSEventModifierFlagShift;
        case 0x3A: case 0x3D: return event.modifierFlags & NSEventModifierFlagOption;
        case 0x3B: case 0x3E: return event.modifierFlags & NSEventModifierFlagControl;
        default: return true;
    }
}

static bool isTaken(NSEvent *event) {
    switch (event.type) {
        case NSEventTypeKeyDown: return g_input(MajDialogKeyDown, event.keyCode);
        case NSEventTypeKeyUp: return g_input(MajDialogKeyUp, event.keyCode);
        case NSEventTypeFlagsChanged: return g_input(isModifierDown(event) ? MajDialogKeyDown : MajDialogKeyUp, event.keyCode);
        case NSEventTypeOtherMouseUp: return g_input(MajDialogButtonUp, (int32_t)event.buttonNumber);
        case NSEventTypeScrollWheel:
            if (event.hasPreciseScrollingDeltas || event.scrollingDeltaY == 0) return false;
            return g_input(MajDialogWheel, event.scrollingDeltaY > 0 ? WHEEL_NOTCH : -WHEEL_NOTCH);
        default: return false;
    }
}

uintptr_t maj_dialog_attach(void *raw_window, MajDialogInput input) {
    maj_dialog_detach();
    NSWindow *window = (__bridge NSWindow *)raw_window;
    g_input = input;
    g_dialog = [MajDialog new];
    g_dialog.window = window;
    // Full screen would move it to a space of its own, away from the thumbnails it previews.
    window.collectionBehavior = NSWindowCollectionBehaviorFullScreenNone | NSWindowCollectionBehaviorMoveToActiveSpace;
    NSButton *close = [window standardWindowButton:NSWindowCloseButton];
    close.target = g_dialog;
    close.action = @selector(close:);
    NSEventMask mask = NSEventMaskKeyDown | NSEventMaskKeyUp | NSEventMaskFlagsChanged | NSEventMaskOtherMouseUp | NSEventMaskScrollWheel;
    g_dialog.monitor = [NSEvent addLocalMonitorForEventsMatchingMask:mask handler:^NSEvent *(NSEvent *event) {
        return event.window == window && isTaken(event) ? nil : event;
    }];
    g_dialog.focusObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidResignKeyNotification object:window queue:nil usingBlock:^(NSNotification *notification) {
        (void)notification;
        g_input(MajDialogFocusLost, 0);
    }];
    return (uintptr_t)MAX(window.windowNumber, 0);
}

void maj_dialog_detach(void) {
    if (g_dialog == nil) return;
    if (g_dialog.monitor != nil) [NSEvent removeMonitor:g_dialog.monitor];
    [NSNotificationCenter.defaultCenter removeObserver:g_dialog.focusObserver];
    g_dialog = nil;
}

void maj_dialog_set_topmost(bool is_topmost) {
    // One above windows.m's topmost windows.
    g_dialog.window.level = is_topmost ? NSStatusWindowLevel + 2 : NSNormalWindowLevel;
}

bool maj_dialog_close_if_key(void) {
    if (g_dialog == nil || !g_dialog.window.keyWindow) return false;
    [g_dialog close:nil];
    return true;
}

void maj_dialog_request_close(void) {
    CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{ [g_dialog close:nil]; });
    CFRunLoopWakeUp(CFRunLoopGetMain());
}
