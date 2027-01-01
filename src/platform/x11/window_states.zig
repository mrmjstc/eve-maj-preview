//! Where the windows the scan watches are and whether they're minimized or gone, kept from their events so a tick needn't ask the X server.
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const displays = @import("displays.zig");
const window_manager = @import("window_manager.zig");
const geometry = @import("../../util/geometry.zig");

const Connection = connection_mod.Connection;

/// Far past how many clients anyone runs; windows past it are asked live.
const MAX_WATCHED = 128;

const Watched = struct {
    window: xlib.Window,
    /// Null until read, and again after an event that may have changed it.
    is_minimized: ?bool = null,
    /// On the screen; null until read, and again once the window moves or resizes.
    rect: ?geometry.Rect = null,
    is_destroyed: bool = false,
};

/// Main thread only.
var g_watched: [MAX_WATCHED]?Watched = @splat(null);

/// After selecting `window`'s PropertyChangeMask and StructureNotifyMask events, so a window that closed first is caught.
pub fn watch(connection: *const Connection, window: xlib.Window) void {
    if (find(window) != null) return;
    for (&g_watched) |*slot| {
        if (slot.* != null) continue;
        slot.* = .{ .window = window, .is_destroyed = !connection.windowExists(window) };
        return;
    }
}

pub fn unwatch(window: xlib.Window) void {
    for (&g_watched) |*slot| {
        const watched = slot.* orelse continue;
        if (watched.window == window) slot.* = null;
    }
}

pub fn isMinimized(connection: *const Connection, window: xlib.Window) bool {
    const watched = find(window) orelse return window_manager.isMinimized(connection, window);
    if (watched.is_minimized) |is_minimized| return is_minimized;
    const is_minimized = window_manager.isMinimized(connection, window);
    watched.is_minimized = is_minimized;
    return is_minimized;
}

/// Where `window` sits on screen; null if it's gone.
pub fn rectOf(window: xlib.Window) ?geometry.Rect {
    const watched = find(window) orelse return displays.windowRect(window);
    if (watched.rect) |rect| return rect;
    watched.rect = displays.windowRect(window);
    return watched.rect;
}

pub fn exists(connection: *const Connection, window: xlib.Window) bool {
    const watched = find(window) orelse return connection.windowExists(window);
    return !watched.is_destroyed;
}

/// Forgets what an event may have changed; the main loop hands it every X event.
pub fn handleEvent(connection: *const Connection, event: *const xlib.XEvent) void {
    switch (event.type) {
        xlib.PropertyNotify => {
            if (event.xproperty.atom != connection.atoms.net_wm_state) return;
            const watched = find(event.xproperty.window) orelse return;
            watched.is_minimized = null;
        },
        // A minimized window is unmapped, and mapped again when it's restored.
        xlib.MapNotify, xlib.UnmapNotify => {
            const watched = find(event.xdestroywindow.window) orelse return;
            watched.is_minimized = null;
            watched.rect = null;
        },
        // Window managers send one for every move too, as the client's place in its frame stays the same.
        xlib.ConfigureNotify, xlib.ReparentNotify => {
            const watched = find(event.xconfigure.window) orelse return;
            watched.rect = null;
        },
        xlib.DestroyNotify => {
            const watched = find(event.xdestroywindow.window) orelse return;
            watched.is_destroyed = true;
        },
        else => {},
    }
}

/// Searched linearly: there are only ever a few dozen.
fn find(window: xlib.Window) ?*Watched {
    for (&g_watched) |*slot| {
        if (slot.*) |*watched| {
            if (watched.window == window) return watched;
        }
    }
    return null;
}
