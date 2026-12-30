//! The app's side of the X clipboard: owning it after a copy, answering apps that paste from it, and reading what another app copied.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const clock = @import("../clock.zig");
const log = @import("../../log.zig");

const Connection = connection_mod.Connection;
const slog = log.Scoped("clipboard");

/// How long a paste waits for the clipboard's owner to send its text.
const PASTE_TIMEOUT_MS = 1000;
/// Longest text a paste reads, in 32-bit units: 1 MiB.
const MAX_PASTE_UNITS = 256 * 1024;

/// Main thread only.
const Owner = struct {
    allocator: std.mem.Allocator,
    /// Unmapped; owns the clipboard and receives pasted text.
    window: xlib.Window,
    clipboard: xlib.Atom,
    targets: xlib.Atom,
    /// The type an owner gives text too large to send at once, which isn't supported.
    incr: xlib.Atom,
    /// Where a paste's text arrives on `window`.
    paste_property: xlib.Atom,
    /// Owned; what the app last copied, kept while it owns the clipboard.
    text: []u8 = &.{},

    fn freeText(self: *Owner) void {
        if (self.text.len > 0) self.allocator.free(self.text);
        self.text = &.{};
    }
};

var g_owner: ?Owner = null;

/// Main thread only, once the connection is open; `allocator` holds copied text.
pub fn start(connection: *const Connection, allocator: std.mem.Allocator) void {
    const window = xlib.XCreateSimpleWindow(connection.display, connection.root, -1, -1, 1, 1, 0, 0, 0);
    if (window == .none) return slog.err("Failed to create the clipboard's window, so copying and pasting won't work", .{});
    g_owner = .{
        .allocator = allocator,
        .window = window,
        .clipboard = xlib.XInternAtom(connection.display, "CLIPBOARD", 0),
        .targets = xlib.XInternAtom(connection.display, "TARGETS", 0),
        .incr = xlib.XInternAtom(connection.display, "INCR", 0),
        .paste_property = xlib.XInternAtom(connection.display, "_EVE_MAJ_PASTE", 0),
    };
}

/// Before the connection closes; what the app copied leaves the clipboard with it.
pub fn stop(connection: *const Connection) void {
    const owner = if (g_owner) |*owner| owner else return;
    owner.freeText();
    _ = xlib.XDestroyWindow(connection.display, owner.window);
    g_owner = null;
}

/// Whether the clipboard now holds `content`; doesn't log.
pub fn setText(content: []const u8) bool {
    const owner = if (g_owner) |*owner| owner else return false;
    const connection = connection_mod.current() orelse return false;
    const copy = owner.allocator.dupe(u8, content) catch return false;
    owner.freeText();
    owner.text = copy;
    _ = xlib.XSetSelectionOwner(connection.display, owner.clipboard, owner.window, xlib.CurrentTime);
    return xlib.XGetSelectionOwner(connection.display, owner.clipboard) == owner.window;
}

/// The clipboard's UTF-8 text, owned by the caller, or null if it holds none or couldn't be read; blocks until its owner sends it.
pub fn readText(allocator: std.mem.Allocator) ?[]u8 {
    const owner = if (g_owner) |*owner| owner else return null;
    const connection = connection_mod.current() orelse return null;
    const display = connection.display;
    const holder = xlib.XGetSelectionOwner(display, owner.clipboard);
    if (holder == .none) return null;
    if (holder == owner.window) return allocator.dupe(u8, owner.text) catch |err| {
        slog.err("Failed to copy the clipboard's text: {}", .{err});
        return null;
    };

    _ = xlib.XConvertSelection(display, owner.clipboard, connection.atoms.utf8_string, owner.paste_property, owner.window, xlib.CurrentTime);
    const notify = waitForNotify(connection, owner.window) orelse {
        slog.warn("Failed to paste: the clipboard's owner didn't send its text within {d} ms", .{PASTE_TIMEOUT_MS});
        return null;
    };
    if (notify.property == .none) {
        slog.debug("The clipboard's owner had no UTF-8 text to paste", .{});
        return null;
    }

    var actual_type: xlib.Atom = .none;
    var actual_format: c_int = 0;
    var item_count: c_ulong = 0;
    var bytes_after: c_ulong = 0;
    var data: ?[*]u8 = null;
    if (xlib.XGetWindowProperty(display, owner.window, notify.property, 0, MAX_PASTE_UNITS, 1, xlib.AnyPropertyType, &actual_type, &actual_format, &item_count, &bytes_after, &data) != xlib.Success) {
        slog.warn("Failed to read the pasted text from its property", .{});
        return null;
    }
    const bytes = data orelse return null;
    defer _ = xlib.XFree(bytes);
    if (actual_type == owner.incr) {
        slog.warn("Failed to paste: the clipboard's text is too large to be sent at once", .{});
        return null;
    }
    if (actual_format != 8) {
        slog.warn("Failed to paste: the clipboard's text came in {d}-bit units instead of bytes", .{actual_format});
        return null;
    }
    return allocator.dupe(u8, bytes[0..item_count]) catch |err| {
        slog.err("Failed to copy the pasted text: {}", .{err});
        return null;
    };
}

/// Whether `event` was the clipboard's: a paste to answer, or another app taking the clipboard over.
pub fn handleEvent(event: *const xlib.XEvent) bool {
    const owner = if (g_owner) |*owner| owner else return false;
    switch (event.type) {
        xlib.SelectionRequest => {
            if (event.xselectionrequest.owner != owner.window) return false;
            serve(owner, &event.xselectionrequest);
            return true;
        },
        xlib.SelectionClear => {
            if (event.xselectionclear.window != owner.window) return false;
            owner.freeText();
            return true;
        },
        else => return false,
    }
}

/// Hands the copied text to the app that asked, as UTF-8 or Latin-1 as it asked, or refuses any other target.
fn serve(owner: *const Owner, request: *const xlib.XSelectionRequestEvent) void {
    const connection = connection_mod.current() orelse return;
    const display = connection.display;
    const utf8_string = connection.atoms.utf8_string;
    // Clients from before ICCCM 2 leave the property out and expect the target's name.
    const property = if (request.property != .none) request.property else request.target;
    var answered: xlib.Atom = .none;
    if (request.selection == owner.clipboard) {
        if (request.target == owner.targets) {
            const targets = [_]xlib.Atom{ owner.targets, utf8_string, xlib.XA_STRING };
            _ = xlib.XChangeProperty(display, request.requestor, property, xlib.XA_ATOM, 32, xlib.PropModeReplace, @ptrCast(&targets), targets.len);
            answered = property;
        } else if (request.target == utf8_string or request.target == xlib.XA_STRING) {
            _ = xlib.XChangeProperty(display, request.requestor, property, request.target, 8, xlib.PropModeReplace, owner.text.ptr, @intCast(owner.text.len));
            answered = property;
        }
    }
    var reply: xlib.XEvent = .{ .xselection = .{
        .type = xlib.SelectionNotify,
        .serial = 0,
        .send_event = 1,
        .display = display,
        .requestor = request.requestor,
        .selection = request.selection,
        .target = request.target,
        .property = answered,
        .time = request.time,
    } };
    _ = xlib.XSendEvent(display, request.requestor, 0, xlib.NoEventMask, &reply);
}

/// The owner's answer to a paste, or null past PASTE_TIMEOUT_MS; other events stay queued for the main loop.
fn waitForNotify(connection: *const Connection, window: xlib.Window) ?xlib.XSelectionEvent {
    const deadline_ms = clock.Ticks.now().ms + PASTE_TIMEOUT_MS;
    var event: xlib.XEvent = undefined;
    connection.flush();
    while (true) {
        if (xlib.XCheckTypedWindowEvent(connection.display, window, xlib.SelectionNotify, &event) != 0) return event.xselection;
        const now_ms = clock.Ticks.now().ms;
        if (now_ms >= deadline_ms) return null;
        var watched = [_]std.posix.pollfd{.{ .fd = connection.fileDescriptor(), .events = std.posix.POLL.IN, .revents = 0 }};
        _ = std.posix.poll(&watched, @intCast(deadline_ms - now_ms)) catch |err| {
            slog.warn("Failed to wait for the clipboard's owner: {}", .{err});
            return null;
        };
    }
}
