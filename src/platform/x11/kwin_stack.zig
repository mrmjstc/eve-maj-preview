//! Where KWin stacks the app's own topmost windows on its Wayland session: in the app's order, over a fullscreen client, but under the taskbar.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const displays = @import("displays.zig");
const window_manager = @import("window_manager.zig");
const log = @import("../../log.zig");

const Connection = connection_mod.Connection;
const slog = log.Scoped("kwin_stack");

/// Room for a thumbnails' window on each monitor, and far past the panels and the settings window.
const MAX_STACKED = 8 + displays.MAX_MONITORS;

/// Bottom to top.
pub const Rank = enum { map, panel, thumbnails, settings };

const Stacked = struct {
    window: xlib.Window,
    rank: Rank,
    /// The window it's a dialog of; null for none.
    owner: ?xlib.Window = null,
};

/// g_stacked's storage; main thread only.
var g_buffer: [MAX_STACKED]Stacked = undefined;
/// The app's windows that are shown and stay on top, bottom to top; main thread only.
var g_stacked: std.ArrayList(Stacked) = .initBuffer(&g_buffer);
/// The last window in use that isn't the app's own; main thread only.
var g_active: ?xlib.Window = null;
/// g_active while it's fullscreen; main thread only.
var g_fullscreen: ?xlib.Window = null;
/// The wrong order restoreOrder last asked to change, so it asks once even where KWin keeps it; main thread only.
var g_corrected: [MAX_STACKED]?xlib.Window = @splat(null);

/// Before `window` is mapped, or while it's shown; does nothing away from KWin's Wayland session.
pub fn add(connection: *const Connection, window: xlib.Window, rank: Rank) void {
    if (!window_manager.popupsCoverDesktop(connection) or stackedOf(window) != null) return;
    if (g_stacked.items.len == MAX_STACKED) {
        slog.warn("Failed to keep window {x} over fullscreen windows: there are too many already", .{window});
        return;
    }
    // restore's request not to be focused would otherwise put the window behind the one in use.
    _ = xlib.XDeleteProperty(connection.display, window, connection.atoms.net_wm_user_time);
    if (window_manager.activeWindow(connection)) |active| follow(connection, active);
    settle(connection, insert(.{ .window = window, .rank = rank }));
}

pub fn remove(connection: *const Connection, window: xlib.Window) void {
    const index = indexOf(window) orelse return;
    tie(connection, &g_stacked.items[index], null);
    _ = g_stacked.orderedRemove(index);
}

/// Also puts `window` in its place, if it was added.
pub fn map(connection: *const Connection, window: xlib.Window) void {
    _ = xlib.XMapWindow(connection.display, window);
    if (stackedOf(window) != null) arrange(connection);
}

/// Over the app's others of its rank; a window that wasn't added goes over every window it can.
pub fn bringForward(connection: *const Connection, window: xlib.Window) void {
    const index = indexOf(window) orelse {
        _ = xlib.XRaiseWindow(connection.display, window);
        return;
    };
    _ = insert(g_stacked.orderedRemove(index));
    arrange(connection);
}

/// `active` is the window in use, or about to be, so that it never covers the app's windows as it comes forward.
pub fn follow(connection: *const Connection, active: xlib.Window) void {
    if (!window_manager.popupsCoverDesktop(connection)) return;
    // The others stay with the client while the map or the settings window is used over it.
    if (connection.isOwnWindow(active)) return;
    const had_fullscreen = g_fullscreen != null;
    g_active = active;
    g_fullscreen = if (window_manager.isFullscreen(connection, active)) active else null;
    for (g_stacked.items) |*stacked| settle(connection, stacked);
    // The taskbar shows again.
    if (had_fullscreen and g_fullscreen == null) arrange(connection);
}

/// The main loop hands it every X event, after window_manager; only clients report going fullscreen while in use.
pub fn handleEvent(event: *const xlib.XEvent) void {
    const connection = connection_mod.current() orelse return;
    // KWin raises the window under a click; the wheel comes as the buttons past these, and raises nothing.
    if (event.type == xlib.ButtonPress and event.xbutton.button <= xlib.Button3) {
        if (stackedOf(event.xbutton.window) != null) bringForward(connection, event.xbutton.window);
        return;
    }
    if (event.type != xlib.PropertyNotify) return;
    const changed = &event.xproperty;
    if (changed.window == connection.root) {
        if (changed.atom == connection.atoms.net_client_list_stacking) return restoreOrder(connection);
        if (changed.atom != connection.atoms.net_active_window) return;
        return follow(connection, window_manager.activeWindow(connection) orelse return);
    }
    if (changed.atom != connection.atoms.net_wm_state) return;
    if (stackedOf(changed.window)) |stacked| return settle(connection, stacked);
    if (changed.window == g_active) follow(connection, changed.window);
}

/// Ties it to the fullscreen window, or to none while the user has it minimized, as the taskbar doesn't list dialogs.
fn settle(connection: *const Connection, stacked: *Stacked) void {
    if (!window_manager.isMinimized(connection, stacked.window)) return tie(connection, stacked, g_fullscreen);
    const owner = stacked.owner orelse return;
    // The window manager minimizes a window's dialogs with it.
    if (!window_manager.isMinimized(connection, owner)) return tie(connection, stacked, null);
    if (g_fullscreen == owner) g_fullscreen = null;
    tie(connection, stacked, g_fullscreen);
    restore(connection, stacked.window);
}

fn tie(connection: *const Connection, stacked: *Stacked, owner: ?xlib.Window) void {
    if (stacked.owner == owner) return;
    stacked.owner = owner;
    if (owner) |window| {
        _ = xlib.XSetTransientForHint(connection.display, stacked.window, window);
    } else {
        _ = xlib.XDeleteProperty(connection.display, stacked.window, xlib.XA_WM_TRANSIENT_FOR);
    }
}

/// Maps a minimized window again, since every request to restore it would give it the keyboard too.
fn restore(connection: *const Connection, window: xlib.Window) void {
    const place = displays.windowRect(window);
    var states = connection.property(window, connection.atoms.net_wm_state, xlib.XA_ATOM) orelse {
        slog.warn("Failed to read a minimized window's states, so it stays minimized", .{});
        return;
    };
    defer states.deinit();
    // 0 asks the window manager not to focus the window as it's mapped.
    const user_time: c_ulong = 0;
    _ = xlib.XChangeProperty(connection.display, window, connection.atoms.net_wm_user_time, xlib.XA_CARDINAL, 32, xlib.PropModeReplace, std.mem.asBytes(&user_time), 1);
    _ = xlib.XUnmapWindow(connection.display, window);
    _ = xlib.XMapWindow(connection.display, window);
    // Asked for afterwards, as the window manager clears them once it sees the window unmapped.
    for (states.atoms()) |state| {
        if (state == connection.atoms.net_wm_state_hidden) continue;
        window_manager.addState(connection, window, state) catch |err| slog.warn("Failed to give a restored window its state back: {}", .{err});
    }
    // Once it's topmost again, as that raises it.
    arrange(connection);
    const rect = place orelse {
        slog.warn("Failed to read where a restored window was, so the window manager places it", .{});
        return;
    };
    window_manager.moveTo(connection, window, rect.left, rect.top) catch |err| slog.warn("Failed to put a restored window back in its place: {}", .{err});
}

/// For the raises that come without a click, or after it, as the Map's do.
fn restoreOrder(connection: *const Connection) void {
    if (g_stacked.items.len == 0) return;
    var stacking = connection.property(connection.root, connection.atoms.net_client_list_stacking, xlib.XA_WINDOW) orelse return;
    defer stacking.deinit();
    var found: [MAX_STACKED]?xlib.Window = @splat(null);
    var count: usize = 0;
    var is_ordered = true;
    for (stacking.windows()) |window| {
        const index = indexOf(window) orelse continue;
        if (index != count) is_ordered = false;
        found[count] = window;
        count += 1;
    }
    if (is_ordered) {
        g_corrected = @splat(null);
        return;
    }
    if (std.meta.eql(found, g_corrected)) return;
    g_corrected = found;
    arrange(connection);
}

/// Asks KWin for g_stacked's order, under the taskbar, which it keeps in the same layer.
fn arrange(connection: *const Connection) void {
    var above: ?xlib.Window = null;
    var from_top = std.mem.reverseIterator(g_stacked.items);
    while (from_top.next()) |stacked| {
        // The settings window may cover the taskbar, as other apps' topmost windows do.
        if (stacked.rank == .settings and g_fullscreen == null) continue;
        // KWin can't put the others behind a minimized one, which isn't tied to the fullscreen window as they are.
        if (window_manager.isMinimized(connection, stacked.window)) continue;
        // The first goes to the bottom, but not over a fullscreen window: that hides the taskbar, and KWin lowers it along with its dialogs.
        if (above != null or g_fullscreen == null) {
            window_manager.putBehind(connection, stacked.window, above) catch |err| slog.warn("Failed to put a window in its order: {}", .{err});
        }
        above = stacked.window;
    }
}

/// At the top of its rank; g_stacked must have room.
fn insert(stacked: Stacked) *Stacked {
    var index = g_stacked.items.len;
    while (index > 0 and @backingInt(g_stacked.items[index - 1].rank) > @backingInt(stacked.rank)) index -= 1;
    g_stacked.insertAssumeCapacity(index, stacked);
    return &g_stacked.items[index];
}

fn stackedOf(window: xlib.Window) ?*Stacked {
    return &g_stacked.items[indexOf(window) orelse return null];
}

fn indexOf(window: xlib.Window) ?usize {
    for (g_stacked.items, 0..) |stacked, index| {
        if (stacked.window == window) return index;
    }
    return null;
}
