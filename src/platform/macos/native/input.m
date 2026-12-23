// The keyboard and mouse: an event tap for the hotkeys on a thread of its own, so a busy app never holds up typing, and what's held right now.
#import "internal.h"
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/hidsystem/IOLLEvent.h>

#define CAPS_LOCK_CODE 0x39

typedef struct {
    uint16_t code;
    CGEventFlags flag;
} ModifierKey;

// Each side's own bit, as the shared ones stay set while the other side is held.
static const ModifierKey MODIFIER_KEYS[] = {
    {0x36, NX_DEVICERCMDKEYMASK}, {0x37, NX_DEVICELCMDKEYMASK}, {0x38, NX_DEVICELSHIFTKEYMASK}, {0x3A, NX_DEVICELALTKEYMASK},
    {0x3B, NX_DEVICELCTLKEYMASK}, {0x3C, NX_DEVICERSHIFTKEYMASK}, {0x3D, NX_DEVICERALTKEYMASK}, {0x3E, NX_DEVICERCTLKEYMASK},
};

static MajTapHandler g_handler;
static NSThread *g_thread;
static CFRunLoopRef g_loop;
// Only on the tap's thread.
static CFMachPortRef g_tap;
static CFRunLoopSourceRef g_tapSource;

static uint32_t modifiersFrom(CGEventFlags flags) {
    uint32_t modifiers = 0;
    if (flags & kCGEventFlagMaskShift) modifiers |= MajModifierShift;
    if (flags & kCGEventFlagMaskControl) modifiers |= MajModifierControl;
    if (flags & kCGEventFlagMaskAlternate) modifiers |= MajModifierOption;
    if (flags & kCGEventFlagMaskCommand) modifiers |= MajModifierCommand;
    return modifiers;
}

static bool report(MajTapKind kind, int32_t code, CGEventFlags flags, bool is_repeat) {
    return g_handler((MajTapEvent){kind, code, modifiersFrom(flags), is_repeat});
}

static bool modifierChanged(uint16_t code, CGEventFlags flags) {
    // Reported once a press, whichever way it switches.
    if (code == CAPS_LOCK_CODE) {
        bool is_taken = report(MajTapKeyDown, code, flags, false);
        report(MajTapKeyUp, code, flags, false);
        return is_taken;
    }
    for (size_t index = 0; index < sizeof MODIFIER_KEYS / sizeof *MODIFIER_KEYS; index++) {
        if (MODIFIER_KEYS[index].code != code) continue;
        return report(flags & MODIFIER_KEYS[index].flag ? MajTapKeyDown : MajTapKeyUp, code, flags, false);
    }
    return false;
}

static bool isTaken(CGEventType type, CGEventRef event) {
    CGEventFlags flags = CGEventGetFlags(event);
    switch (type) {
        case kCGEventKeyDown:
            return report(MajTapKeyDown, (int32_t)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode), flags, CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) != 0);
        case kCGEventKeyUp:
            return report(MajTapKeyUp, (int32_t)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode), flags, false);
        case kCGEventFlagsChanged:
            return modifierChanged((uint16_t)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode), flags);
        case kCGEventOtherMouseDown:
            return report(MajTapButtonDown, (int32_t)CGEventGetIntegerValueField(event, kCGMouseEventButtonNumber), flags, false);
        case kCGEventOtherMouseUp:
            return report(MajTapButtonUp, (int32_t)CGEventGetIntegerValueField(event, kCGMouseEventButtonNumber), flags, false);
        case kCGEventScrollWheel: {
            // A trackpad's glide has no notches to bind.
            if (CGEventGetIntegerValueField(event, kCGScrollWheelEventIsContinuous) != 0) return false;
            int64_t delta = CGEventGetIntegerValueField(event, kCGScrollWheelEventDeltaAxis1);
            return delta != 0 && report(MajTapWheel, delta > 0 ? 1 : -1, flags, false);
        }
        default: return false;
    }
}

static CGEventRef onEvent(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    (void)proxy;
    (void)context;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        report(MajTapReset, 0, 0, false);
        // Without the permission it would only hold up typing; the main thread notices and has it removed.
        if (g_tap != NULL && AXIsProcessTrusted()) CGEventTapEnable(g_tap, true);
        return event;
    }
    return isTaken(type, event) ? NULL : event;
}

bool maj_tap_enable(bool is_enabled) {
    if (is_enabled == (g_tap != NULL)) return true;
    if (!is_enabled) {
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), g_tapSource, kCFRunLoopCommonModes);
        CFMachPortInvalidate(g_tap);
        CFRelease(g_tapSource);
        CFRelease(g_tap);
        g_tap = NULL;
        return true;
    }
    if (!AXIsProcessTrusted()) return false;
    CGEventMask mask = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventFlagsChanged) |
        CGEventMaskBit(kCGEventOtherMouseDown) | CGEventMaskBit(kCGEventOtherMouseUp) | CGEventMaskBit(kCGEventScrollWheel);
    g_tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, onEvent, NULL);
    if (g_tap == NULL) return false;
    g_tapSource = CFMachPortCreateRunLoopSource(NULL, g_tap, 0);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), g_tapSource, kCFRunLoopCommonModes);
    return true;
}

void maj_tap_start(MajTapHandler handler) {
    g_handler = handler;
    dispatch_semaphore_t ready = dispatch_semaphore_create(0);
    g_thread = [[NSThread alloc] initWithBlock:^{
        g_loop = CFRunLoopGetCurrent();
        // Keeps the loop running while no tap is on it.
        [NSRunLoop.currentRunLoop addPort:[NSPort port] forMode:NSRunLoopCommonModes];
        dispatch_semaphore_signal(ready);
        CFRunLoopRun();
        maj_tap_enable(false);
    }];
    g_thread.name = @"hotkeys";
    g_thread.qualityOfService = NSQualityOfServiceUserInteractive;
    [g_thread start];
    dispatch_semaphore_wait(ready, DISPATCH_TIME_FOREVER);
}

bool maj_tap_call(void (*function)(void *), void *context) {
    if (g_loop == NULL) return false;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    CFRunLoopPerformBlock(g_loop, kCFRunLoopCommonModes, ^{
        function(context);
        dispatch_semaphore_signal(done);
    });
    CFRunLoopWakeUp(g_loop);
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    return true;
}

void maj_tap_stop(void) {
    if (g_loop == NULL) return;
    CFRunLoopStop(g_loop);
    g_loop = NULL;
    g_thread = nil;
}

bool maj_key_is_down(uint16_t code) { return CGEventSourceKeyState(kCGEventSourceStateCombinedSessionState, code); }

bool maj_button_is_down(uint32_t button) { return CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, (CGMouseButton)button); }

uint32_t maj_held_modifiers(void) { return modifiersFrom(CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState)); }
