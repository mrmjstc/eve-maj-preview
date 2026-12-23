// The main thread's loop: AppKit's events, posts from any thread and the app's timers.
#import "internal.h"
#import <os/lock.h>

typedef struct {
    bool is_timer;
    uint32_t kind;
    uintptr_t payload;
} Delivery;

static MajDeliver g_deliver;
static CFRunLoopSourceRef g_source;
static os_unfair_lock g_lock = OS_UNFAIR_LOCK_INIT;
// Guarded by g_lock.
static NSMutableData *g_queue;
static NSMutableDictionary<NSNumber *, NSTimer *> *g_timers;

static bool takeDelivery(Delivery *delivery) {
    os_unfair_lock_lock(&g_lock);
    bool found = g_queue.length > 0;
    if (found) {
        memcpy(delivery, g_queue.bytes, sizeof *delivery);
        [g_queue replaceBytesInRange:NSMakeRange(0, sizeof *delivery) withBytes:NULL length:0];
    }
    os_unfair_lock_unlock(&g_lock);
    return found;
}

// A handler may run a nested loop, so each delivery is taken off the queue before it's handed over.
static void drain(void *info) {
    (void)info;
    Delivery delivery;
    while (takeDelivery(&delivery)) {
        @autoreleasepool {
            g_deliver(delivery.is_timer, delivery.kind, delivery.payload);
        }
    }
}

static void enqueue(Delivery delivery) {
    os_unfair_lock_lock(&g_lock);
    [g_queue appendBytes:&delivery length:sizeof delivery];
    os_unfair_lock_unlock(&g_lock);
    CFRunLoopSourceSignal(g_source);
    CFRunLoopWakeUp(CFRunLoopGetMain());
}

void maj_app_start(MajDeliver deliver) {
    g_deliver = deliver;
    g_queue = [NSMutableData data];
    g_timers = [NSMutableDictionary dictionary];
    CFRunLoopSourceContext context = {.perform = drain};
    g_source = CFRunLoopSourceCreate(NULL, 0, &context);
    // Common modes, so the app keeps going while a menu is open or a window is resized.
    CFRunLoopAddSource(CFRunLoopGetMain(), g_source, kCFRunLoopCommonModes);
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp finishLaunching];
}

void maj_post(uint32_t kind, uintptr_t payload) { enqueue((Delivery){false, kind, payload}); }

// Through the queue, as a timer can't fire again under its own nested loop.
void maj_timer_start(uintptr_t id, uint32_t interval_ms) {
    maj_timer_stop(id);
    NSTimer *timer = [NSTimer timerWithTimeInterval:interval_ms / 1000.0 repeats:YES block:^(NSTimer *fired) {
        (void)fired;
        enqueue((Delivery){true, 0, id});
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    g_timers[@(id)] = timer;
}

// Also takes back a firing still in the queue.
void maj_timer_stop(uintptr_t id) {
    NSTimer *timer = g_timers[@(id)];
    if (timer == nil) return;
    [timer invalidate];
    [g_timers removeObjectForKey:@(id)];
    os_unfair_lock_lock(&g_lock);
    size_t count = g_queue.length / sizeof(Delivery);
    for (size_t index = count; index > 0; index--) {
        const Delivery *queued = (const Delivery *)g_queue.bytes + index - 1;
        if (!queued->is_timer || queued->payload != id) continue;
        [g_queue replaceBytesInRange:NSMakeRange((index - 1) * sizeof(Delivery), sizeof(Delivery)) withBytes:NULL length:0];
    }
    os_unfair_lock_unlock(&g_lock);
}

void maj_loop_wake(void) {
    @autoreleasepool {
        NSEvent *event = [NSEvent otherEventWithType:NSEventTypeApplicationDefined location:NSZeroPoint modifierFlags:0 timestamp:0 windowNumber:0 context:nil subtype:0 data1:0 data2:0];
        [NSApp postEvent:event atStart:YES];
    }
}

void maj_loop_turn(int32_t timeout_ms) {
    @autoreleasepool {
        NSDate *deadline = timeout_ms < 0 ? NSDate.distantFuture : [NSDate dateWithTimeIntervalSinceNow:timeout_ms / 1000.0];
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:deadline inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event != nil) [NSApp sendEvent:event];
        [NSApp updateWindows];
    }
}
