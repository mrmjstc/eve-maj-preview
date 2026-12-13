//! X11's hotkeys: keyboard and mouse grabs on the main thread's connection, whose matches post hotkey events as Windows' hooks do.
const std = @import("std");
const mailbox_mod = @import("../platform/mailbox.zig");
const vk = @import("../platform/virtual_keys.zig");
const window_id = @import("../platform/window_id.zig");
const xlib = @import("../platform/x11/xlib.zig");
const connection_mod = @import("../platform/x11/connection.zig");
const key_grabs = @import("../platform/x11/key_grabs.zig");
const scout = @import("../clients/scout.zig");
const press_rules = @import("press_rules.zig");
const events = @import("../events.zig");
const log = @import("../log.zig");

const Mailbox = mailbox_mod.Mailbox;
const WindowId = window_id.WindowId;
const slog = log.Scoped("hotkeys");

// The grabs are withdrawn while hotkeys need EVE in front and it isn't, as nothing filters an X grab's presses before they're taken.
pub const FocusSync = struct {
    pub fn sync(_: *FocusSync, is_required: bool, exempt_id: c_int, windows: []const scout.EveWindow) void {
        setWithdrawn(is_required and !isAnyFocused(windows), exempt_id);
    }
};

/// Set once by setAllocator; main thread only, as is every global here.
var g_allocator: ?std.mem.Allocator = null;
var g_grabs: key_grabs.KeyGrabs = .{};
/// Combined vk to hotkey ID.
var g_bindings: std.AutoHashMapUnmanaged(u32, c_int) = .empty;
/// Where matches post; set by the first register.
var g_mailbox: ?Mailbox = null;
var g_requires_exact_modifiers = false;
/// Set while hotkeys need EVE in front and it isn't, so only the exempt binding stays grabbed.
var g_is_withdrawn = false;
/// The binding still grabbed while withdrawn, so suspend can be undone outside EVE.
var g_exempt_id: ?c_int = null;

pub fn setAllocator(allocator: std.mem.Allocator) void {
    g_allocator = allocator;
}

pub fn register(mailbox: Mailbox, combined_vk: u32, id: c_int) !void {
    const allocator = g_allocator orelse return error.MissingAllocator;
    if (g_bindings.contains(combined_vk)) return error.AlreadyBound;
    g_bindings.put(allocator, combined_vk, id) catch |err| {
        slog.err("Failed to record hotkey {x}: {}", .{ combined_vk, err });
        return err;
    };
    errdefer _ = g_bindings.remove(combined_vk);
    if (isGrabbed(id)) try grab(allocator, combined_vk);
    g_mailbox = mailbox;
}

pub fn unregister(combined_vk: u32) void {
    if (!g_bindings.remove(combined_vk)) return;
    const connection = connection_mod.current() orelse return;
    g_grabs.release(connection, combined_vk);
}

pub fn unregisterAll() void {
    g_bindings.clearRetainingCapacity();
    const connection = connection_mod.current() orelse return;
    g_grabs.releaseAll(connection);
}

// Grabs every bare key again, as a bare key is grabbed under any modifier only while modifiers needn't be exact.
pub fn setExactModifiers(is_exact: bool) void {
    if (g_requires_exact_modifiers == is_exact) return;
    g_requires_exact_modifiers = is_exact;
    const allocator = g_allocator orelse return;
    const connection = connection_mod.current() orelse return;
    var it = g_bindings.iterator();
    while (it.next()) |binding| {
        const combined_vk = binding.key_ptr.*;
        if (vk.extractModifiers(combined_vk) != 0 or !isGrabbed(binding.value_ptr.*)) continue;
        g_grabs.release(connection, combined_vk);
        grab(allocator, combined_vk) catch continue;
    }
}

// X grabs need no hold, as a grab released and taken again keeps no presses to forget.
pub fn hold() void {}

pub fn releaseHold() void {}

pub fn deinit() void {
    const allocator = g_allocator orelse return;
    if (connection_mod.current()) |connection| g_grabs.deinit(allocator, connection);
    g_bindings.deinit(allocator);
}

// The grabs post from the main thread, so no post is left to report.
pub fn logFailedPosts() void {}

// The configuration window's recorder reads X keys itself.
pub fn setKeyCapturedHandler(_: ?*const fn (combo: u32) void) void {}

pub fn onKeyCaptured(_: u32) void {}

pub fn armKeyCapture(_: Mailbox) void {}

pub fn disarmKeyCapture() void {}

// No hook stamps the presses that reach other windows.
pub fn lastPassedPressMs() u32 {
    return 0;
}

/// Posts a grabbed key's or button's press as its hotkey; the main loop hands it every X event.
pub fn handleEvent(event: *const xlib.XEvent) void {
    const press = g_grabs.decode(event) orelse return;
    if (press.is_modifier) {
        if (connection_mod.current()) |connection| key_grabs.passOnKeyboard(connection);
    }
    const id = press_rules.bindingFor(&g_bindings, press.vk_code, press.modifiers, g_requires_exact_modifiers) orelse return;
    const mailbox = g_mailbox orelse return;
    events.AppEvent.post(.{ .hotkey = .{ .id = id, .is_repeat = press.is_repeat } }, mailbox) catch |err| slog.warn("Failed to post hotkey {d}: {}", .{ id, err });
}

/// While `is_withdrawn`, every binding but `exempt_id`'s is let go, so its keys reach the app in front.
fn setWithdrawn(is_withdrawn: bool, exempt_id: ?c_int) void {
    if (g_is_withdrawn == is_withdrawn and std.meta.eql(g_exempt_id, exempt_id)) return;
    g_is_withdrawn = is_withdrawn;
    g_exempt_id = exempt_id;
    const allocator = g_allocator orelse return;
    const connection = connection_mod.current() orelse return;
    var it = g_bindings.iterator();
    while (it.next()) |binding| {
        const combined_vk = binding.key_ptr.*;
        g_grabs.release(connection, combined_vk);
        if (isGrabbed(binding.value_ptr.*)) grab(allocator, combined_vk) catch continue;
    }
}

/// Whether the window in front is one of `windows`.
fn isAnyFocused(windows: []const scout.EveWindow) bool {
    const foreground = WindowId.foreground() orelse return false;
    for (windows) |eve_window| {
        if (eve_window.window == foreground) return true;
    }
    return false;
}

fn isGrabbed(id: c_int) bool {
    if (!g_is_withdrawn) return true;
    const exempt_id = g_exempt_id orelse return false;
    return id == exempt_id;
}

/// Logs its own failure.
fn grab(allocator: std.mem.Allocator, combined_vk: u32) !void {
    const connection = connection_mod.current() orelse return error.MissingConnection;
    const any_modifier = !g_requires_exact_modifiers and vk.extractModifiers(combined_vk) == 0;
    g_grabs.grab(allocator, connection, combined_vk, .{ .any_modifier = any_modifier }) catch |err| {
        const name = vk.keyName(vk.extractVk(combined_vk)) orelse "?";
        slog.err("Failed to grab hotkey '{s}' with modifiers {x}: {}", .{ name, vk.extractModifiers(combined_vk), err });
        return err;
    };
}
