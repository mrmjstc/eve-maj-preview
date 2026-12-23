//! The app's windows' input on its way to their owners, which the entry point hears about first, as it wakes the tick.
const event_decoder = @import("event_decoder.zig");
const native = @import("native.zig");
const window_event = @import("../window_event.zig");
const window_id = @import("../window_id.zig");

const OwnWindow = window_id.OwnWindow;
const WindowEvent = window_event.WindowEvent;

pub const Listener = *const fn (window: OwnWindow, event: WindowEvent) void;

/// Main thread only.
var g_listener: ?Listener = null;

pub fn setListener(listener: ?Listener) void {
    g_listener = listener;
}

/// Null for an event no window handles.
pub fn receive(window: usize, event: native.Event) ?WindowEvent {
    const decoded = event_decoder.fromNative(event) orelse return null;
    if (g_listener) |listener| listener(.fromInt(window), decoded);
    return decoded;
}
