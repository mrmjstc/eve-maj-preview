//! macOS's hotkeys: an event tap on a thread of its own, which needs the Accessibility permission, seeing each key, button and wheel notch before any app does.
const std = @import("std");
const native = @import("../platform/macos/native.zig");
const key_codes = @import("../platform/macos/key_codes.zig");
const mailbox_mod = @import("../platform/mailbox.zig");
const vk = @import("../platform/virtual_keys.zig");
const window_id = @import("../platform/window_id.zig");
const scout = @import("../clients/scout.zig");
const press_rules = @import("press_rules.zig");
const events = @import("../events.zig");
const log = @import("../log.zig");

const FocusFilter = press_rules.FocusFilter;
const Mailbox = mailbox_mod.Mailbox;
const WindowId = window_id.WindowId;
const slog = log.Scoped("hotkeys");

pub const FocusSync = struct {
    /// What sync last handed the tap's thread; null until it first does, so a recreated manager sends it again.
    sent: ?Focus = null,

    pub fn sync(self: *FocusSync, is_required: bool, exempt_id: c_int, windows: []const scout.EveWindow) void {
        var focus: Focus = .{ .filter = .{ .is_required = is_required, .exempt_id = exempt_id }, .foreground = if (is_required) .foreground() else null };
        const is_complete = for (windows) |eve_window| {
            if (!focus.filter.add(eve_window.window)) break false;
        } else true;
        if (self.sent) |*sent| {
            if (sent.eql(&focus)) return;
        }
        if (!is_complete) slog.warn("Failed to pass every window to the require-EVE-focus check: over {} tracked, so hotkeys pass through in the rest", .{focus.filter.window_count});
        if (native.maj_tap_call(storeFocus, &focus)) self.sent = focus;
    }
};

/// The require-EVE-focus check and what it checks, as only the main thread can ask for the foreground.
const Focus = struct {
    filter: FocusFilter = .{},
    foreground: ?WindowId = null,

    fn eql(self: *const Focus, other: *const Focus) bool {
        return self.foreground == other.foreground and self.filter.eql(&other.filter);
    }
};

/// Every binding, and the presses it has decided on; the tap's thread only, so the main thread changes it through `send`.
const Bindings = struct {
    /// Null until setAllocator and after deinit, so register fails then.
    allocator: ?std.mem.Allocator = null,
    /// Combined vk to hotkey ID.
    map: std.AutoHashMapUnmanaged(u32, c_int) = .empty,
    mailbox: ?Mailbox = null,
    /// Disables the bare-key fallback, so an unbound combo passes through.
    requires_exact_modifiers: bool = false,
    /// While the configuration window records, so it hears the combos macOS would act on first.
    is_recording: bool = false,
    /// Nested holds keeping the tap while bindings are swapped, so presses still held keep their verdict.
    hold_count: u32 = 0,
    is_tapping: bool = false,
    focus: Focus = .{},
    presses: press_rules.KeyPresses = .{},
    /// Whether each button's current press was swallowed, by its number, so its release follows it.
    swallowed_buttons: std.bit_set.Static(BUTTON_COUNT) = .empty,

    /// Past the last button a hotkey can bind.
    const BUTTON_COUNT = 5;

    fn apply(self: *Bindings, change: Change) !void {
        switch (change) {
            .register => |binding| {
                const allocator = self.allocator orelse return error.MissingAllocator;
                if (self.map.get(binding.combined_vk)) |bound_id| {
                    if (bound_id != binding.id) return error.AlreadyBound;
                }
                self.mailbox = binding.mailbox;
                try self.map.put(allocator, binding.combined_vk, binding.id);
            },
            .unregister => |combined_vk| _ = self.map.remove(combined_vk),
            .unregister_all => self.map.clearRetainingCapacity(),
            .requires_exact_modifiers => |is_exact| self.requires_exact_modifiers = is_exact,
            .record => |mailbox| {
                self.mailbox = mailbox;
                self.is_recording = true;
            },
            .stop_recording => self.is_recording = false,
            .hold => self.hold_count += 1,
            .release_hold => self.hold_count -|= 1,
            .follow_permission => {},
            .deinit => {
                if (self.allocator) |allocator| self.map.deinit(allocator);
                self.* = .{ .is_tapping = self.is_tapping };
            },
        }
    }

    fn isInUse(self: *const Bindings) bool {
        return self.is_recording or self.hold_count > 0 or self.map.count() > 0;
    }

    /// Taps only while something needs it, as every key and click waits for the tap.
    fn followUse(self: *Bindings) void {
        const is_wanted = self.isInUse();
        const should_tap = is_wanted and native.maj_permission_is_granted(.accessibility);
        if (should_tap != self.is_tapping and native.maj_tap_enable(should_tap)) {
            self.is_tapping = should_tap;
            self.forgetPresses();
        }
        g_tap_state.store(if (!is_wanted) .unused else if (self.is_tapping) .listening else .missing, .monotonic);
    }

    fn forgetPresses(self: *Bindings) void {
        self.presses = .{};
        self.swallowed_buttons = .empty;
    }

    /// Whether a binding matched and the focus check let it through.
    fn dispatch(self: *const Bindings, base_vk: u32, modifiers: u32, is_repeat: bool) bool {
        const id = press_rules.bindingFor(&self.map, base_vk, modifiers, self.requires_exact_modifiers) orelse return false;
        if (!self.focus.filter.allows(id, self.focus.foreground)) return false;
        self.post(.{ .hotkey = .{ .id = id, .is_repeat = is_repeat } });
        return true;
    }

    fn post(self: *const Bindings, event: events.AppEvent) void {
        const mailbox = self.mailbox orelse return;
        events.AppEvent.post(event, mailbox) catch {
            _ = g_failed_post_count.fetchAdd(1, .monotonic);
        };
    }

    /// Whether to swallow it.
    fn receive(self: *Bindings, event: native.TapEvent) bool {
        switch (event.kind) {
            .key_down => {
                const vk_code = keyVk(event.code) orelse return false;
                // A new press of a key still held means its release went unseen, as in a password field.
                if (!event.is_repeat) _ = self.presses.keyUp(vk_code);
                return self.keyDown(vk_code, event.modifiers);
            },
            .key_up => return self.presses.keyUp(keyVk(event.code) orelse return false),
            .button_down => {
                const button_vk = key_codes.buttonVk(event.code) orelse return false;
                const is_swallowed = self.dispatch(button_vk, event.modifiers, false);
                self.swallowed_buttons.setValue(@intCast(event.code), is_swallowed);
                return is_swallowed;
            },
            .button_up => {
                if (key_codes.buttonVk(event.code) == null) return false;
                const button: usize = @intCast(event.code);
                defer self.swallowed_buttons.unset(button);
                return self.swallowed_buttons.isSet(button);
            },
            .wheel => return self.dispatch(if (event.code > 0) vk.VK_WHEELUP else vk.VK_WHEELDOWN, event.modifiers, false),
            .reset => {
                self.forgetPresses();
                return false;
            },
        }
    }

    /// A repeat follows its press even if the key's binding changed meanwhile.
    fn keyDown(self: *Bindings, vk_code: u8, held_modifiers: u32) bool {
        const base_vk = key_codes.genericVk(vk_code);
        const modifiers = held_modifiers & ~ownModifier(base_vk);
        switch (self.presses.keyDown(vk_code, false)) {
            .pass => return false,
            .repeat => {
                _ = self.dispatch(base_vk, modifiers, true);
                return true;
            },
            .first => {
                const is_swallowed = self.recordSystemCombo(base_vk, modifiers) or self.dispatch(base_vk, modifiers, false);
                self.presses.decide(vk_code, is_swallowed);
                return is_swallowed;
            },
        }
    }

    /// While the configuration window records: whether to swallow a press, reporting a combo the window would never see.
    fn recordSystemCombo(self: *const Bindings, base_vk: u32, modifiers: u32) bool {
        if (!self.is_recording or !isSystemCombo(base_vk, modifiers)) return false;
        self.post(.{ .key_captured = vk.combineKey(base_vk, modifiers) });
        return true;
    }
};

const Change = union(enum) {
    register: struct { mailbox: Mailbox, combined_vk: u32, id: c_int },
    unregister: u32,
    unregister_all,
    requires_exact_modifiers: bool,
    record: Mailbox,
    stop_recording,
    hold,
    release_hold,
    /// Only starts or removes the tap, as its permission was granted or revoked.
    follow_permission,
    deinit,
};

const TapState = enum(u8) {
    unused,
    listening,
    /// Wanted, but Accessibility isn't granted.
    missing,
};

const ChangeRequest = struct {
    change: Change,
    /// Stays an error unless the tap's thread runs the change.
    result: anyerror!void = error.TapThreadUnreachable,

    fn run(context: *anyopaque) callconv(.c) void {
        const request: *ChangeRequest = @ptrCast(@alignCast(context));
        request.result = g_bindings.apply(request.change);
        g_bindings.followUse();
    }
};

/// The tap's thread only, once it has started.
var g_bindings: Bindings = .{};
/// Presses the tap's thread couldn't post; logFailedPosts logs and clears them on the main thread.
var g_failed_post_count: std.atomic.Value(u32) = .init(0);
/// Written by the tap's thread.
var g_tap_state: std.atomic.Value(TapState) = .init(.unused);
/// Main thread only: whether that was logged since it last worked.
var g_is_missing_logged: bool = false;
/// Main thread only: given each combo recorded by the tap; set by the configuration window.
var g_on_key_captured: ?*const fn (combo: u32) void = null;

/// Starts the tap's thread too, which taps nothing until something is bound.
pub fn setAllocator(allocator: std.mem.Allocator) void {
    g_bindings.allocator = allocator;
    native.maj_tap_start(onTap);
}

/// Succeeds without the Accessibility permission too, as the hotkey works once it's granted.
pub fn register(mailbox: Mailbox, combined_vk: u32, id: c_int) !void {
    return send(.{ .register = .{ .mailbox = mailbox, .combined_vk = combined_vk, .id = id } });
}

pub fn unregister(combined_vk: u32) void {
    sendLogged(.{ .unregister = combined_vk });
}

pub fn unregisterAll() void {
    sendLogged(.unregister_all);
}

pub fn setExactModifiers(is_exact: bool) void {
    sendLogged(.{ .requires_exact_modifiers = is_exact });
}

pub fn hold() void {
    sendLogged(.hold);
}

pub fn releaseHold() void {
    sendLogged(.release_hold);
}

pub fn deinit() void {
    sendLogged(.deinit);
    native.maj_tap_stop();
}

/// Also starts the tap once its permission is granted, and removes it once that's revoked.
pub fn logFailedPosts() void {
    const failed_count = g_failed_post_count.swap(0, .monotonic);
    if (failed_count > 0) slog.err("Failed to pass on {d} hotkey press(es)", .{failed_count});
    const state = g_tap_state.load(.monotonic);
    if (state == .missing and !g_is_missing_logged) slog.warn("Failed to listen for hotkeys: the Accessibility permission isn't granted", .{});
    g_is_missing_logged = state == .missing;
    if (state == .unused) return;
    if (native.maj_permission_is_granted(.accessibility) != (state == .listening)) sendLogged(.follow_permission);
}

pub fn setKeyCapturedHandler(handler: ?*const fn (combo: u32) void) void {
    g_on_key_captured = handler;
}

pub fn onKeyCaptured(combo: u32) void {
    const on_key_captured = g_on_key_captured orelse return;
    on_key_captured(combo);
}

pub fn armKeyCapture(mailbox: Mailbox) void {
    sendLogged(.{ .record = mailbox });
}

pub fn disarmKeyCapture() void {
    sendLogged(.stop_recording);
}

// Only Windows' switch-backs need the press's time.
pub fn lastPassedPressMs() u32 {
    return 0;
}

fn send(change: Change) !void {
    var request: ChangeRequest = .{ .change = change };
    _ = native.maj_tap_call(ChangeRequest.run, &request);
    return request.result;
}

fn sendLogged(change: Change) void {
    send(change) catch |err| slog.err("Failed to change the hotkeys: {}", .{err});
}

fn storeFocus(context: *anyopaque) callconv(.c) void {
    const focus: *const Focus = @ptrCast(@alignCast(context));
    g_bindings.focus = focus.*;
}

fn onTap(event: native.TapEvent) callconv(.c) bool {
    return g_bindings.receive(event);
}

/// Null for a key without a virtual key code.
fn keyVk(code: i32) ?u8 {
    return @intCast(key_codes.vkFor(std.math.cast(u16, code) orelse return null) orelse return null);
}

/// A bare modifier's own bit, which is among the held ones by the time it's reported.
fn ownModifier(base_vk: u32) u32 {
    return switch (base_vk) {
        vk.VK_CONTROL => vk.MOD_CONTROL,
        vk.VK_MENU => vk.MOD_ALT,
        vk.VK_SHIFT => vk.MOD_SHIFT,
        vk.VK_LWIN => vk.MOD_WIN,
        else => 0,
    };
}

/// Combos macOS acts on itself: switching apps and windows, Spotlight, Mission Control and its spaces.
fn isSystemCombo(base_vk: u32, modifiers: u32) bool {
    return switch (base_vk) {
        vk.VK_TAB, vk.VK_SPACE, vk.VK_OEM_3 => modifiers & vk.MOD_WIN != 0,
        vk.VK_LEFT, vk.VK_RIGHT, vk.VK_UP, vk.VK_DOWN => modifiers & vk.MOD_CONTROL != 0,
        else => false,
    };
}

const testing = std.testing;

fn testBindings(entries: []const struct { u32, c_int }) !Bindings {
    var bindings: Bindings = .{ .allocator = testing.allocator };
    errdefer bindings.map.deinit(testing.allocator);
    for (entries) |entry| try bindings.map.put(testing.allocator, entry[0], entry[1]);
    return bindings;
}

fn keyEvent(kind: native.TapKind, vk_code: u32, modifiers: u32) native.TapEvent {
    return .{ .kind = kind, .code = key_codes.codeFor(vk_code).?, .modifiers = modifiers, .is_repeat = false };
}

test "a bound key is swallowed from its press to its release, and others pass" {
    var bindings = try testBindings(&.{.{ vk.combineKey('A', vk.MOD_CONTROL), 1 }});
    defer bindings.map.deinit(testing.allocator);
    try testing.expect(bindings.receive(keyEvent(.key_down, 'A', vk.MOD_CONTROL)));
    var repeat = keyEvent(.key_down, 'A', vk.MOD_CONTROL);
    repeat.is_repeat = true;
    try testing.expect(bindings.receive(repeat));
    try testing.expect(bindings.receive(keyEvent(.key_up, 'A', 0)));
    try testing.expect(!bindings.receive(keyEvent(.key_down, 'S', vk.MOD_CONTROL)));
    try testing.expect(!bindings.receive(keyEvent(.key_up, 'S', vk.MOD_CONTROL)));
}

test "a press after an unseen release is a new one" {
    var bindings = try testBindings(&.{.{ vk.combineKey('A', vk.MOD_CONTROL), 1 }});
    defer bindings.map.deinit(testing.allocator);
    try testing.expect(!bindings.receive(keyEvent(.key_down, 'A', 0)));
    try testing.expect(bindings.receive(keyEvent(.key_down, 'A', vk.MOD_CONTROL)));
}

test "a bare modifier is matched without its own bit" {
    var bindings = try testBindings(&.{.{ vk.combineKey(vk.VK_CONTROL, 0), 1 }});
    defer bindings.map.deinit(testing.allocator);
    bindings.requires_exact_modifiers = true;
    try testing.expect(bindings.receive(keyEvent(.key_down, vk.VK_RCONTROL, vk.MOD_CONTROL)));
}

test "a button's release is swallowed only after its press was" {
    var bindings = try testBindings(&.{.{ vk.combineKey(vk.VK_XBUTTON1, 0), 1 }});
    defer bindings.map.deinit(testing.allocator);
    try testing.expect(!bindings.receive(.{ .kind = .button_up, .code = 3, .modifiers = 0, .is_repeat = false }));
    try testing.expect(bindings.receive(.{ .kind = .button_down, .code = 3, .modifiers = 0, .is_repeat = false }));
    try testing.expect(bindings.receive(.{ .kind = .button_up, .code = 3, .modifiers = 0, .is_repeat = false }));
    try testing.expect(!bindings.receive(.{ .kind = .button_up, .code = 3, .modifiers = 0, .is_repeat = false }));
}

test "after missed input, no press counts as held" {
    var bindings = try testBindings(&.{.{ vk.combineKey('A', 0), 1 }});
    defer bindings.map.deinit(testing.allocator);
    try testing.expect(bindings.receive(keyEvent(.key_down, 'A', 0)));
    _ = bindings.receive(.{ .kind = .reset, .code = 0, .modifiers = 0, .is_repeat = false });
    try testing.expect(!bindings.receive(keyEvent(.key_up, 'A', 0)));
}

test "with EVE focus required, a hotkey passes through elsewhere" {
    var bindings = try testBindings(&.{.{ vk.combineKey('A', 0), 1 }});
    defer bindings.map.deinit(testing.allocator);
    bindings.focus = .{ .filter = .{ .is_required = true }, .foreground = .fromInt(5) };
    try testing.expect(!bindings.receive(keyEvent(.key_down, 'A', 0)));
}

test "a system combo is taken only while recording" {
    var bindings = try testBindings(&.{});
    defer bindings.map.deinit(testing.allocator);
    try testing.expect(!bindings.receive(keyEvent(.key_down, vk.VK_TAB, vk.MOD_WIN)));
    _ = bindings.receive(keyEvent(.key_up, vk.VK_TAB, vk.MOD_WIN));
    bindings.is_recording = true;
    try testing.expect(bindings.receive(keyEvent(.key_down, vk.VK_TAB, vk.MOD_WIN)));
}
