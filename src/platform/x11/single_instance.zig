//! The one running instance per X display, which owns a selection, and the commands later launches leave on its window.
const std = @import("std");
const xlib = @import("xlib.zig");
const connection_mod = @import("connection.zig");
const log = @import("../../log.zig");

const Connection = connection_mod.Connection;
const slog = log.Scoped("protocol");

const SELECTION_NAME = "_EVE_MAJ_PREVIEW_INSTANCE";
/// Commands are appended to this property on the instance's window, each ending in a NUL.
const COMMANDS_NAME = "_EVE_MAJ_PREVIEW_COMMANDS";
/// Bits per item: a command is bytes.
const COMMAND_FORMAT = 8;
/// Longest command a launch sends, NUL included.
const MAX_COMMAND_LENGTH = 4096;
/// Most the instance reads at once, in 32-bit units.
const MAX_COMMAND_UNITS = 64 * 1024;

pub const Claim = union(enum) {
    claimed,
    /// The running instance's window, to `send` commands to.
    running: xlib.Window,
};

/// Main thread only.
const Instance = struct {
    /// Unmapped; owns the selection, so the X server frees it if the app dies.
    window: xlib.Window,
    commands: xlib.Atom,
};

var g_instance: ?Instance = null;

/// Takes the instance selection unless another instance holds it.
pub fn claim(connection: *const Connection) !Claim {
    const display = connection.display;
    const selection = xlib.XInternAtom(display, SELECTION_NAME, 0);
    // So two launches at once can't both find the selection free.
    _ = xlib.XGrabServer(display);
    defer {
        _ = xlib.XUngrabServer(display);
        connection.flush();
    }
    const holder = xlib.XGetSelectionOwner(display, selection);
    if (holder != xlib.None) return .{ .running = holder };
    const window = xlib.XCreateSimpleWindow(display, connection.root, -1, -1, 1, 1, 0, 0, 0);
    if (window == xlib.None) return error.CreateWindowFailed;
    _ = xlib.XSelectInput(display, window, xlib.PropertyChangeMask);
    _ = xlib.XSetSelectionOwner(display, selection, window, xlib.CurrentTime);
    g_instance = .{ .window = window, .commands = xlib.XInternAtom(display, COMMANDS_NAME, 0) };
    return .claimed;
}

/// Before the connection closes.
pub fn release(connection: *const Connection) void {
    const instance = g_instance orelse return;
    _ = xlib.XDestroyWindow(connection.display, instance.window);
    g_instance = null;
}

/// Leaves `text` for the instance at `window`, which runs it as a protocol URL.
pub fn send(connection: *const Connection, window: xlib.Window, text: []const u8) !void {
    var buffer: [MAX_COMMAND_LENGTH]u8 = undefined;
    const command = std.mem.printSentinel(&buffer, "{s}", .{text}, 0) catch return error.CommandTooLong;
    const display = connection.display;
    const commands = xlib.XInternAtom(display, COMMANDS_NAME, 0);
    _ = xlib.XChangeProperty(display, window, commands, connection.atoms.utf8_string, COMMAND_FORMAT, xlib.PropModeAppend, command.ptr, @intCast(command.len + 1));
    // Waits for the server, so the command is there before this process exits.
    _ = xlib.XSync(display, 0);
}

/// Whether `event` was the instance's: commands left by later launches, each handed to `run`.
pub fn handleEvent(event: *const xlib.XEvent, run: *const fn (text: []const u8) void) bool {
    const instance = g_instance orelse return false;
    if (event.type != xlib.PropertyNotify) return false;
    const property = &event.xproperty;
    if (property.window != instance.window or property.atom != instance.commands) return false;
    if (property.state != xlib.PropertyNewValue) return true;
    const connection = connection_mod.current() orelse return true;

    var actual_type: xlib.Atom = xlib.None;
    var actual_format: c_int = 0;
    var item_count: c_ulong = 0;
    var bytes_after: c_ulong = 0;
    var data: ?[*]u8 = null;
    if (xlib.XGetWindowProperty(connection.display, instance.window, instance.commands, 0, MAX_COMMAND_UNITS, 1, xlib.AnyPropertyType, &actual_type, &actual_format, &item_count, &bytes_after, &data) != xlib.Success) {
        slog.warn("Failed to read the commands another launch sent", .{});
        return true;
    }
    const bytes = data orelse return true;
    defer _ = xlib.XFree(bytes);
    if (actual_format != COMMAND_FORMAT) return true;
    if (bytes_after > 0) {
        // XGetWindowProperty only deletes a property it read whole, and a leftover would run again on the next append.
        _ = xlib.XDeleteProperty(connection.display, instance.window, instance.commands);
        slog.warn("Failed to read all the commands other launches sent: {d} bytes were dropped", .{bytes_after});
    }
    var commands = std.mem.tokenizeScalar(u8, bytes[0..item_count], 0);
    while (commands.next()) |command| run(command);
    return true;
}
