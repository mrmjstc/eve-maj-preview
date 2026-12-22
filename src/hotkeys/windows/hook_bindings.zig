//! Bindings for one low-level input hook, installed only while something is bound, posting each match as a hotkey event from hook_thread.zig's thread.
const std = @import("std");
const win32 = @import("../../platform/windows/win32.zig");
const mailbox_mod = @import("../../platform/mailbox.zig");
const window_id = @import("../../platform/window_id.zig");
const hook_thread = @import("hook_thread.zig");
const press_rules = @import("../press_rules.zig");
const events = @import("../../events.zig");
const log = @import("../../log.zig");

const Mailbox = mailbox_mod.Mailbox;
const WindowId = window_id.WindowId;
const slog = log.Scoped("hotkeys");

/// Built by windows.zig's FocusSync and handed over through setFocusFilter.
pub const FocusFilter = press_rules.FocusFilter;

/// Owned by the hook thread: the main thread changes it only through the pub methods, which run there by hook_thread.call.
pub const HookBindings = struct {
    hook_type: c_int,
    proc: win32.HOOKPROC,
    name: []const u8,
    /// Resets hook-specific state that mustn't outlive the hook, like presses still held.
    on_uninstall: *const fn () void,
    /// Null until setAllocator and after deinit, so register fails then.
    allocator: ?std.mem.Allocator = null,
    /// Combined vk to hotkey ID.
    map: std.AutoHashMapUnmanaged(u32, c_int) = .empty,
    hook: ?win32.HHOOK = null,
    mailbox: ?Mailbox = null,
    /// Disables dispatch's bare-key fallback, so an unbound combo passes through.
    requires_exact_modifiers: bool = false,
    /// Keeps the hook installed with nothing bound, e.g. while the config dialog records a key.
    is_pinned: bool = false,
    /// Nested holds keeping the hook installed while bindings are swapped, so presses still held keep their verdict.
    hold_count: u32 = 0,

    const Change = union(enum) {
        register: struct { mailbox: Mailbox, combined_vk: u32, id: c_int },
        unregister: u32,
        unregister_all,
        requires_exact_modifiers: bool,
        pin: Mailbox,
        unpin,
        hold,
        release_hold,
        deinit,
    };

    const HookChange = enum { none, installed, removed };

    const ChangeRequest = struct {
        bindings: *HookBindings,
        change: Change,
        /// Stays an error unless the hook thread runs the change.
        result: anyerror!void = error.HookThreadUnreachable,
        /// What the change did to the hook, for the main thread to log once the call returns.
        hook_change: HookChange = .none,
        /// GetLastError of a failed install, for the main thread to log.
        install_error: ?win32.DWORD = null,

        fn run(request: *ChangeRequest) void {
            request.result = request.bindings.apply(request.change, request);
        }
    };

    /// Once at startup, before hook_thread.start, so no other thread can reach the map yet; `allocator` must outlive deinit.
    pub fn setAllocator(self: *HookBindings, allocator: std.mem.Allocator) void {
        self.allocator = allocator;
    }

    /// Installs the hook on first registration, logging if that fails; error.AlreadyBound, unlogged, when another ID holds the combo, which keeps it.
    pub fn register(self: *HookBindings, mailbox: Mailbox, combined_vk: u32, id: c_int) !void {
        var pending: ChangeRequest = .{
            .bindings = self,
            .change = .{ .register = .{ .mailbox = mailbox, .combined_vk = combined_vk, .id = id } },
        };
        _ = hook_thread.call(&pending, ChangeRequest.run);
        self.logHookChange(&pending);
        return pending.result;
    }

    pub fn unregister(self: *HookBindings, combined_vk: u32) void {
        self.send(.{ .unregister = combined_vk });
    }

    /// Safe to call even if nothing was ever registered.
    pub fn unregisterAll(self: *HookBindings) void {
        self.send(.unregister_all);
    }

    pub fn setExactModifiers(self: *HookBindings, is_exact: bool) void {
        self.send(.{ .requires_exact_modifiers = is_exact });
    }

    /// Keeps the hook installed with nothing bound, posting what it reports to `mailbox`.
    pub fn pin(self: *HookBindings, mailbox: Mailbox) void {
        self.send(.{ .pin = mailbox });
    }

    pub fn unpin(self: *HookBindings) void {
        self.send(.unpin);
    }

    /// Keeps an installed hook installed until the matching releaseHold, even with nothing bound.
    pub fn hold(self: *HookBindings) void {
        self.send(.hold);
    }

    pub fn releaseHold(self: *HookBindings) void {
        self.send(.release_hold);
    }

    /// Call only once at true process shutdown, before hook_thread.stop, never from a reload path that may register() again.
    pub fn deinit(self: *HookBindings) void {
        self.send(.deinit);
    }

    /// Hook thread only; whether a binding matched (see press_rules.bindingFor) and the focus filter let it through.
    pub fn dispatch(self: *const HookBindings, base_vk: u32, modifiers: u32, is_repeat: bool) bool {
        const id = press_rules.bindingFor(&self.map, base_vk, modifiers, self.requires_exact_modifiers) orelse return false;
        if (!g_focus_filter.allows(id, WindowId.foreground())) return false;

        if (self.mailbox) |mailbox| {
            events.AppEvent.post(.{ .hotkey = .{ .id = id, .is_repeat = is_repeat } }, mailbox) catch countFailedPost();
        }
        return true;
    }

    /// For changes the caller needs nothing back from: a failed install is logged by logHookChange.
    fn send(self: *HookBindings, change: Change) void {
        var pending: ChangeRequest = .{ .bindings = self, .change = change };
        _ = hook_thread.call(&pending, ChangeRequest.run);
        self.logHookChange(&pending);
    }

    /// Main thread, once `call` returns; `name` never changes, so reading it here is safe.
    fn logHookChange(self: *const HookBindings, request: *const ChangeRequest) void {
        if (request.install_error) |install_error| slog.err("Failed to install low-level {s} hook: error {d}", .{ self.name, install_error });
        switch (request.hook_change) {
            .none => {},
            .installed => slog.debug("Low-level {s} hook installed", .{self.name}),
            .removed => slog.debug("Low-level {s} hook removed", .{self.name}),
        }
    }

    fn apply(self: *HookBindings, change: Change, request: *ChangeRequest) !void {
        switch (change) {
            .register => |binding| try self.add(binding.mailbox, binding.combined_vk, binding.id, request),
            .unregister => |combined_vk| {
                _ = self.map.remove(combined_vk);
                self.uninstallIfUnused(request);
            },
            .unregister_all => {
                self.map.clearRetainingCapacity();
                self.uninstallIfUnused(request);
            },
            .requires_exact_modifiers => |is_exact| self.requires_exact_modifiers = is_exact,
            .pin => |mailbox| {
                self.mailbox = mailbox;
                if (self.hook == null) try self.install(request);
                self.is_pinned = true;
            },
            .unpin => {
                self.is_pinned = false;
                self.uninstallIfUnused(request);
            },
            .hold => self.hold_count += 1,
            .release_hold => {
                self.hold_count -|= 1;
                self.uninstallIfUnused(request);
            },
            .deinit => {
                self.uninstall(request);
                if (self.allocator) |allocator| self.map.deinit(allocator);
                self.map = .empty;
                self.allocator = null;
            },
        }
    }

    fn add(self: *HookBindings, mailbox: Mailbox, combined_vk: u32, id: c_int, request: *ChangeRequest) !void {
        const allocator = self.allocator orelse return error.MissingAllocator;
        if (self.map.get(combined_vk)) |bound_id| {
            if (bound_id != id) return error.AlreadyBound;
        }
        self.mailbox = mailbox;
        try self.map.put(allocator, combined_vk, id);
        if (self.hook == null) {
            self.install(request) catch |err| {
                _ = self.map.remove(combined_vk);
                return err;
            };
        }
    }

    fn isEmpty(self: *const HookBindings) bool {
        return self.map.count() == 0;
    }

    /// Records a failure in `request` for logHookChange rather than logging it here.
    fn install(self: *HookBindings, request: *ChangeRequest) !void {
        self.hook = win32.SetWindowsHookExA(self.hook_type, self.proc, win32.GetModuleHandleA(null), 0);
        if (self.hook == null) {
            request.install_error = win32.GetLastError();
            return error.HookInstallFailed;
        }
        request.hook_change = .installed;
    }

    /// A pin, a hold or a binding keeps the hook installed.
    fn isInUse(self: *const HookBindings) bool {
        return self.is_pinned or self.hold_count > 0 or !self.isEmpty();
    }

    fn uninstallIfUnused(self: *HookBindings, request: *ChangeRequest) void {
        if (self.isInUse()) return;
        self.uninstall(request);
    }

    fn uninstall(self: *HookBindings, request: *ChangeRequest) void {
        if (self.hook) |hook| {
            _ = win32.UnhookWindowsHookEx(hook);
            self.hook = null;
            request.hook_change = .removed;
        }
        self.on_uninstall();
    }
};

/// Hook thread only.
var g_focus_filter: FocusFilter = .{};
/// Matches the hook thread couldn't post; it counts them rather than logging, and logFailedPosts logs and clears them on the main thread.
var g_failed_post_count: std.atomic.Value(u32) = .init(0);
/// GetLastError of the latest failed post; written by the hook thread, read by logFailedPosts.
var g_last_post_error: std.atomic.Value(win32.DWORD) = .init(0);

/// Hook thread only: counts a post that failed, for logFailedPosts, since the hook thread doesn't log.
pub fn countFailedPost() void {
    g_last_post_error.store(win32.GetLastError(), .monotonic);
    _ = g_failed_post_count.fetchAdd(1, .monotonic);
}

/// Main thread, per tick: logs the hotkey presses the hook thread couldn't pass on since the last call.
pub fn logFailedPosts() void {
    const failed_count = g_failed_post_count.swap(0, .monotonic);
    if (failed_count == 0) return;
    slog.err("Failed to pass on {d} hotkey press(es): error {d}", .{ failed_count, g_last_post_error.load(.monotonic) });
}

/// Replaces the hook thread's copy; false if it couldn't, which hook_thread.call logs.
pub fn setFocusFilter(filter: FocusFilter) bool {
    var copy = filter;
    return hook_thread.call(&copy, storeFocusFilter);
}

fn storeFocusFilter(filter: *FocusFilter) void {
    g_focus_filter = filter.*;
}

const testing = std.testing;

fn testProc(_: c_int, _: win32.WPARAM, _: win32.LPARAM) callconv(.c) win32.LRESULT {
    return 0;
}

fn testOnUninstall() void {}

/// Never installed, so applying a change touches no hook.
fn testBindings() HookBindings {
    var bindings: HookBindings = .{ .hook_type = 0, .proc = testProc, .name = "test", .on_uninstall = testOnUninstall };
    bindings.setAllocator(testing.allocator);
    return bindings;
}

test "a hold keeps the hook in use with nothing bound until it's released" {
    var bindings = testBindings();
    defer bindings.map.deinit(testing.allocator);
    var request: HookBindings.ChangeRequest = .{ .bindings = &bindings, .change = .hold };
    try testing.expect(!bindings.isInUse());

    try bindings.apply(.hold, &request);
    try bindings.apply(.unregister_all, &request);
    try testing.expect(bindings.isInUse());

    try bindings.apply(.release_hold, &request);
    try testing.expect(!bindings.isInUse());
}

test "holds nest, and an unmatched release leaves the count at zero" {
    var bindings = testBindings();
    defer bindings.map.deinit(testing.allocator);
    var request: HookBindings.ChangeRequest = .{ .bindings = &bindings, .change = .hold };

    try bindings.apply(.hold, &request);
    try bindings.apply(.hold, &request);
    try bindings.apply(.release_hold, &request);
    try testing.expect(bindings.isInUse());
    try bindings.apply(.release_hold, &request);
    try bindings.apply(.release_hold, &request);
    try testing.expectEqual(0, bindings.hold_count);
    try testing.expect(!bindings.isInUse());
}

test "a binding keeps the hook in use without a hold" {
    var bindings = testBindings();
    defer bindings.map.deinit(testing.allocator);
    try bindings.map.put(testing.allocator, 0x41, 7);
    try testing.expect(bindings.isInUse());
}
