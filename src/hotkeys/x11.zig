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

const Delivery = mailbox_mod.Delivery;
const Mailbox = mailbox_mod.Mailbox;
const WindowId = window_id.WindowId;
const slog = log.Scoped("hotkeys");

/// Above events.Timer's IDs and below the panels', so the main loop can tell it apart.
const RELEASE_CHECK_TIMER_ID: usize = 1 << 16;
/// Far shorter than the gap between a key's release and its next press.
const RELEASE_CHECK_INTERVAL_MS = 10;

// The grabs are withdrawn while hotkeys need EVE in front and it isn't, as nothing filters an X grab's presses before they're taken.
pub const FocusSync = struct {
    pub fn sync(_: *FocusSync, is_required: bool, exempt_id: c_int, windows: []const scout.EveWindow) void {
        g_grabber.setWithdrawn(is_required and !isAnyFocused(windows), exempt_id);
    }
};

/// The bindings and their grabs, in one global, as the hooks facade passes its functions no context.
const Grabber = struct {
    /// Set once by setAllocator.
    allocator: ?std.mem.Allocator = null,
    grabs: key_grabs.KeyGrabs = .{},
    /// Combined vk to hotkey ID.
    bindings: std.AutoHashMapUnmanaged(u32, c_int) = .empty,
    /// Where matches post; set by the first register.
    mailbox: ?Mailbox = null,
    requires_exact_modifiers: bool = false,
    /// Set while hotkeys need EVE in front and it isn't, so only the exempt binding stays grabbed.
    is_withdrawn: bool = false,
    /// The binding still grabbed while withdrawn, so suspend can be undone outside EVE.
    exempt_id: ?c_int = null,
    /// Whether RELEASE_CHECK_TIMER_ID runs, which it does while a grabbed key is held.
    is_checking_releases: bool = false,

    fn register(self: *Grabber, mailbox: Mailbox, combined_vk: u32, id: c_int) !void {
        const allocator = self.allocator orelse return error.MissingAllocator;
        if (self.bindings.contains(combined_vk)) return error.AlreadyBound;
        self.bindings.put(allocator, combined_vk, id) catch |err| {
            slog.err("Failed to record hotkey {x}: {}", .{ combined_vk, err });
            return err;
        };
        errdefer _ = self.bindings.remove(combined_vk);
        if (self.isGrabbed(id)) try self.grab(allocator, combined_vk);
        self.mailbox = mailbox;
    }

    fn unregister(self: *Grabber, combined_vk: u32) void {
        if (!self.bindings.remove(combined_vk)) return;
        const connection = connection_mod.current() orelse return;
        self.grabs.release(connection, combined_vk);
    }

    fn unregisterAll(self: *Grabber) void {
        self.bindings.clearRetainingCapacity();
        const connection = connection_mod.current() orelse return;
        self.grabs.releaseAll(connection);
    }

    // Grabs every bare key again, as a bare key is grabbed under any modifier only while modifiers needn't be exact.
    fn setExactModifiers(self: *Grabber, is_exact: bool) void {
        if (self.requires_exact_modifiers == is_exact) return;
        self.requires_exact_modifiers = is_exact;
        const allocator = self.allocator orelse return;
        const connection = connection_mod.current() orelse return;
        var it = self.bindings.iterator();
        while (it.next()) |binding| {
            const combined_vk = binding.key_ptr.*;
            if (vk.extractModifiers(combined_vk) != 0 or !self.isGrabbed(binding.value_ptr.*)) continue;
            self.grabs.release(connection, combined_vk);
            self.grab(allocator, combined_vk) catch continue;
        }
    }

    fn deinit(self: *Grabber) void {
        const allocator = self.allocator orelse return;
        if (connection_mod.current()) |connection| self.grabs.deinit(allocator, connection);
        self.bindings.deinit(allocator);
    }

    fn handleEvent(self: *Grabber, event: *const xlib.XEvent) void {
        const press = self.grabs.decode(event) orelse return;
        if (press.is_modifier) {
            if (connection_mod.current()) |connection| key_grabs.passOnKeyboard(connection);
        }
        const mailbox = self.mailbox orelse return;
        if (!self.is_checking_releases and self.grabs.isAnyHeld()) self.startReleaseCheck(mailbox);
        const id = press_rules.bindingFor(&self.bindings, press.vk_code, press.modifiers, self.requires_exact_modifiers) orelse return;
        events.AppEvent.post(.{ .hotkey = .{ .id = id, .is_repeat = press.is_repeat } }, mailbox) catch |err| slog.warn("Failed to post hotkey {d}: {}", .{ id, err });
    }

    // A release that never arrives would leave the key held, so its next press would read as a repeat.
    fn startReleaseCheck(self: *Grabber, mailbox: Mailbox) void {
        mailbox.startTimer(RELEASE_CHECK_TIMER_ID, RELEASE_CHECK_INTERVAL_MS) catch |err| {
            slog.warn("Failed to start checking for a hotkey's release, so its next press may be ignored as a repeat: {}", .{err});
            return;
        };
        self.is_checking_releases = true;
    }

    fn checkReleases(self: *Grabber) void {
        if (connection_mod.current()) |connection| {
            if (self.grabs.forgetReleased(connection)) return;
        }
        if (self.mailbox) |mailbox| mailbox.stopTimer(RELEASE_CHECK_TIMER_ID);
        self.is_checking_releases = false;
    }

    /// While `is_withdrawn`, every binding but `exempt_id`'s is let go, so its keys reach the app in front.
    fn setWithdrawn(self: *Grabber, is_withdrawn: bool, exempt_id: ?c_int) void {
        if (self.is_withdrawn == is_withdrawn and std.meta.eql(self.exempt_id, exempt_id)) return;
        self.is_withdrawn = is_withdrawn;
        self.exempt_id = exempt_id;
        const allocator = self.allocator orelse return;
        const connection = connection_mod.current() orelse return;
        var it = self.bindings.iterator();
        while (it.next()) |binding| {
            const combined_vk = binding.key_ptr.*;
            self.grabs.release(connection, combined_vk);
            if (self.isGrabbed(binding.value_ptr.*)) self.grab(allocator, combined_vk) catch continue;
        }
    }

    fn isGrabbed(self: *const Grabber, id: c_int) bool {
        if (!self.is_withdrawn) return true;
        const exempt_id = self.exempt_id orelse return false;
        return id == exempt_id;
    }

    /// Logs its own failure, except a missing connection.
    fn grab(self: *Grabber, allocator: std.mem.Allocator, combined_vk: u32) !void {
        const connection = connection_mod.current() orelse return error.MissingConnection;
        const any_modifier = !self.requires_exact_modifiers and vk.extractModifiers(combined_vk) == 0;
        self.grabs.grab(allocator, connection, combined_vk, .{ .any_modifier = any_modifier }) catch |err| {
            const name = vk.keyName(vk.extractVk(combined_vk)) orelse "?";
            slog.err("Failed to grab hotkey '{s}' with modifiers {x}: {}", .{ name, vk.extractModifiers(combined_vk), err });
            return err;
        };
    }
};

/// Main thread only.
var g_grabber: Grabber = .{};

pub fn setAllocator(allocator: std.mem.Allocator) void {
    g_grabber.allocator = allocator;
}

pub fn register(mailbox: Mailbox, combined_vk: u32, id: c_int) !void {
    try g_grabber.register(mailbox, combined_vk, id);
}

pub fn unregister(combined_vk: u32) void {
    g_grabber.unregister(combined_vk);
}

pub fn unregisterAll() void {
    g_grabber.unregisterAll();
}

pub fn setExactModifiers(is_exact: bool) void {
    g_grabber.setExactModifiers(is_exact);
}

// X grabs need no hold, as a grab released and taken again keeps no presses to forget.
pub fn hold() void {}

pub fn releaseHold() void {}

pub fn deinit() void {
    g_grabber.deinit();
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
    g_grabber.handleEvent(event);
}

/// Whether `delivery` was the grabs' own timer.
pub fn handleTimer(delivery: Delivery) bool {
    switch (delivery) {
        .timer => |id| if (id != RELEASE_CHECK_TIMER_ID) return false,
        .posted => return false,
    }
    g_grabber.checkReleases();
    return true;
}

/// Whether the window in front is one of `windows`.
fn isAnyFocused(windows: []const scout.EveWindow) bool {
    const foreground = WindowId.foreground() orelse return false;
    for (windows) |eve_window| {
        if (eve_window.window == foreground) return true;
    }
    return false;
}
