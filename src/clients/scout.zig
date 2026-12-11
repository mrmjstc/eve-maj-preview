//! Finds EVE client windows and the character in each, via WinEvent hooks between periodic scans.
const std = @import("std");
const win32 = @import("../platform/win32.zig");
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const config_mod = @import("../config.zig");
const log = @import("../log.zig");

const WindowFilter = config_mod.WindowFilter;
const WindowId = window_id.WindowId;
const slog = log.Scoped("scout");

/// character_name before login or after logout while the client window stays open.
const GENERIC_CHARACTER_NAME = "EVE";

/// An EVE client's window class; windows of any other class come from user-added window filters.
const EVE_WINDOW_CLASS = "trinityWindow";

/// Long enough for "EVE - " plus any character name.
const MAX_TITLE_LENGTH = 64;
const MAX_CLASS_NAME_LENGTH = 64;
/// Far past any real desktop's few hundred top-level windows, so only a walk looping through a z-order change reaches it.
const MAX_WALKED_WINDOWS = 10_000;

pub const EveWindow = struct {
    window: WindowId,
    /// Owned by Scout; a copy of an EveWindow borrows it until Scout drops the window.
    character_name: []const u8,
    process_id: win32.DWORD,
    is_eve_client: bool,
    /// When this window last went to the login screen, from Scout.next_logout_order; 0 while logged in.
    logged_out_order: u64 = 0,
    /// Zero at the login screen and for filter windows.
    logged_in_at: clock.Ticks = .{},
    /// False while logged_in_at is when the character was first seen rather than when it logged in.
    is_login_time_exact: bool = false,
};

pub const NameChange = struct {
    window: WindowId,
    /// Owned; freed by UpdateResult.deinit.
    old_name: []const u8,
    /// Owned; freed by UpdateResult.deinit.
    new_name: []const u8,
    logged_in_at: clock.Ticks,
};

/// character_name isn't unique (several windows can report "EVE"), so the window travels with it.
pub const ClosedWindow = struct {
    window: WindowId,
    /// Owned; freed by UpdateResult.deinit.
    character_name: []const u8,
};

pub const UpdateResult = struct {
    /// Borrows Scout.windows; valid until the next update.
    windows: []const EveWindow,
    closed_windows: std.ArrayList(ClosedWindow),
    name_changes: std.ArrayList(NameChange),

    pub fn deinit(self: *UpdateResult, allocator: std.mem.Allocator) void {
        freeClosedWindows(allocator, &self.closed_windows);
        freeNameChanges(allocator, &self.name_changes);
    }
};

pub const Scout = struct {
    allocator: std.mem.Allocator,
    windows: std.ArrayList(EveWindow),
    /// Windows the destroy hook saw close; update() drops them, since the hook can run while a tick still borrows `windows`.
    pending_destroyed: std.ArrayList(win32.HWND),
    /// Handed over by update().
    pending_closed: std.ArrayList(ClosedWindow),
    pending_name_changes: std.ArrayList(NameChange),
    next_logout_order: u64 = 1,
    /// Title-change, minimize and destroy hooks per tracked process, so other apps' events never wake us.
    process_hooks: std.AutoHashMapUnmanaged(win32.DWORD, ProcessHooks),
    /// Set when a window stops being tracked; update() then unhooks processes left with none, outside any hook callback.
    has_stale_process_hooks: bool = false,
    /// Called from the hooks when a tracked window is renamed, minimized, restored or closed; null until listenForEvents.
    on_event: ?*const fn () void = null,

    const ProcessHooks = struct {
        name_change: ?win32.HWINEVENTHOOK,
        destroy: ?win32.HWINEVENTHOOK,
        minimize: ?win32.HWINEVENTHOOK,

        fn unhook(self: ProcessHooks) void {
            if (self.name_change) |hook| _ = win32.UnhookWinEvent(hook);
            if (self.destroy) |hook| _ = win32.UnhookWinEvent(hook);
            if (self.minimize) |hook| _ = win32.UnhookWinEvent(hook);
        }
    };

    pub fn init(allocator: std.mem.Allocator) Scout {
        return .{
            .allocator = allocator,
            .windows = .empty,
            .pending_destroyed = .empty,
            .pending_closed = .empty,
            .pending_name_changes = .empty,
            .process_hooks = .empty,
        };
    }

    fn watchProcess(self: *Scout, process_id: win32.DWORD) void {
        if (self.process_hooks.contains(process_id)) return;

        const hooks: ProcessHooks = .{
            .name_change = win32.setWinEventHookForProcess(win32.EVENT_OBJECT_NAMECHANGE, nameChangeCallback, process_id),
            .destroy = win32.setWinEventHookForProcess(win32.EVENT_OBJECT_DESTROY, windowDestroyCallback, process_id),
            .minimize = win32.setWinEventRangeHookForProcess(win32.EVENT_SYSTEM_MINIMIZESTART, win32.EVENT_SYSTEM_MINIMIZEEND, minimizeCallback, process_id),
        };
        if (hooks.name_change == null) slog.warn("Failed to hook title changes for pid {} - character name changes will be noticed within a second instead", .{process_id});
        if (hooks.destroy == null) slog.warn("Failed to hook window destroys for pid {} - closed windows will be noticed within a second instead", .{process_id});
        if (hooks.minimize == null) slog.warn("Failed to hook minimizes for pid {} - minimized clients may be noticed a second late", .{process_id});

        self.process_hooks.put(self.allocator, process_id, hooks) catch |err| {
            slog.warn("Failed to record event hooks for pid {}, falling back to scans: {}", .{ process_id, err });
            hooks.unhook();
        };
    }

    fn unwatchUnusedProcesses(self: *Scout) void {
        if (!self.has_stale_process_hooks) return;
        self.has_stale_process_hooks = false;

        var it = self.process_hooks.iterator();
        while (it.next()) |entry| {
            if (self.tracksProcess(entry.key_ptr.*)) continue;
            entry.value_ptr.unhook();
            self.process_hooks.removeByPtr(entry.key_ptr);
            // Removal invalidates the iterator.
            it = self.process_hooks.iterator();
        }
    }

    fn tracksProcess(self: *const Scout, process_id: win32.DWORD) bool {
        for (self.windows.items) |window| {
            if (window.process_id == process_id) return true;
        }
        return false;
    }

    /// Points the WinEvent callbacks at this Scout, which mustn't move afterwards.
    pub fn listenForEvents(self: *Scout, on_event: *const fn () void) void {
        self.on_event = on_event;
        g_event_scout = self;
    }

    fn reportEvent(self: *const Scout) void {
        if (self.on_event) |on_event| on_event();
    }

    pub fn deinit(self: *Scout) void {
        if (g_event_scout == self) g_event_scout = null;

        var hooks = self.process_hooks.valueIterator();
        while (hooks.next()) |process_hooks| process_hooks.unhook();
        self.process_hooks.deinit(self.allocator);

        self.pending_destroyed.deinit(self.allocator);
        freeClosedWindows(self.allocator, &self.pending_closed);
        freeNameChanges(self.allocator, &self.pending_name_changes);

        for (self.windows.items) |window| self.freeWindow(window);
        self.windows.deinit(self.allocator);
    }

    fn freeWindow(self: *const Scout, window: EveWindow) void {
        self.allocator.free(window.character_name);
    }

    fn removeWindowAt(self: *Scout, index: usize) void {
        self.freeWindow(self.windows.orderedRemove(index));
        self.has_stale_process_hooks = true;
    }

    /// Hands `window` to the next update's closed_windows, so the thumbnails and chatlog let it go; false, already logged, if it couldn't.
    fn reportClosed(self: *Scout, window: EveWindow) bool {
        const name = self.allocator.dupe(u8, window.character_name) catch |err| {
            slog.err("Failed to allocate closed character name '{s}': {}", .{ window.character_name, err });
            return false;
        };
        self.pending_closed.append(self.allocator, .{ .window = window.window, .character_name = name }) catch |err| {
            slog.err("Failed to add '{s}' to pending closed list: {}", .{ name, err });
            self.allocator.free(name);
            return false;
        };
        return true;
    }

    fn logoutOrder(self: *Scout, character_name: []const u8) u64 {
        if (!isGenericCharacterName(character_name)) return 0;
        defer self.next_logout_order += 1;
        return self.next_logout_order;
    }

    /// Windows at the login screen, oldest logout first; caller frees with allocator.
    pub fn getNotLoggedInWindows(self: *const Scout, allocator: std.mem.Allocator) !std.ArrayList(WindowId) {
        var logged_out: std.ArrayList(EveWindow) = .empty;
        defer logged_out.deinit(allocator);
        for (self.windows.items) |window| {
            if (window.logged_out_order != 0) try logged_out.append(allocator, window);
        }
        std.sort.pdq(EveWindow, logged_out.items, {}, struct {
            fn lessThan(_: void, first: EveWindow, second: EveWindow) bool {
                return first.logged_out_order < second.logged_out_order;
            }
        }.lessThan);

        var result: std.ArrayList(WindowId) = .empty;
        errdefer result.deinit(allocator);
        for (logged_out.items) |window| try result.append(allocator, window.window);
        return result;
    }

    /// Tracks the windows `filters` match; borrows `filters` for the call alone.
    pub fn scanForEveWindows(self: *Scout, filters: []const WindowFilter) !void {
        var scan: Scan = .{ .scout = self, .filters = filters };
        if (walkTopLevelWindows(&scan)) return;
        slog.debug("Window walk cut short, scanning with EnumWindows instead", .{});
        if (!win32.toBool(win32.EnumWindows(enumWindowsCallback, win32.ptrToLparam(&scan)))) return error.EnumWindowsFailed;
    }

    pub fn getWindows(self: *const Scout) []const EveWindow {
        return self.windows.items;
    }

    fn updateWindowTitle(self: *Scout, hwnd: win32.HWND) void {
        const index = self.indexOf(hwnd) orelse return;
        const eve_window = &self.windows.items[index];
        // A filter's windows are named after the filter, not their title.
        if (!eve_window.is_eve_client) return;

        var title_buffer: [MAX_TITLE_LENGTH]u8 = undefined;
        const current_title = win32.getWindowTitle(eve_window.window.toHwnd(), &title_buffer) catch |err| switch (err) {
            error.MissingWindowTitle => return,
            else => {
                slog.err("Failed to get window title for '{s}': {}", .{ eve_window.character_name, err });
                return;
            },
        };

        const new_character_name = extractCharacterName(current_title);
        if (!std.mem.eql(u8, eve_window.character_name, new_character_name)) {
            self.renameWindow(eve_window, new_character_name);
        }
    }

    fn renameWindow(self: *Scout, eve_window: *EveWindow, new_name: []const u8) void {
        const window_name = self.allocator.dupe(u8, new_name) catch |err| {
            slog.err("Failed to allocate character name '{s}': {}", .{ new_name, err });
            return;
        };
        const change_name = self.allocator.dupe(u8, new_name) catch |err| {
            slog.err("Failed to duplicate new character name '{s}': {}", .{ new_name, err });
            self.allocator.free(window_name);
            return;
        };

        // The old name moves into the NameChange rather than being copied.
        const old_name = eve_window.character_name;
        eve_window.character_name = window_name;

        eve_window.logged_out_order = self.logoutOrder(window_name);
        eve_window.logged_in_at = loginTime(eve_window.is_eve_client, window_name);
        eve_window.is_login_time_exact = true;

        slog.info("Character changed: {s} -> {s}", .{ old_name, new_name });

        self.pending_name_changes.append(self.allocator, .{
            .window = eve_window.window,
            .old_name = old_name,
            .new_name = change_name,
            .logged_in_at = eve_window.logged_in_at,
        }) catch |err| {
            slog.err("Failed to track name change '{s}' -> '{s}': {}", .{ old_name, new_name, err });
            self.allocator.free(old_name);
            self.allocator.free(change_name);
        };
    }

    fn dropDestroyedWindows(self: *Scout) void {
        defer self.pending_destroyed.clearRetainingCapacity();
        for (self.pending_destroyed.items) |hwnd| {
            const index = self.indexOf(hwnd) orelse continue;
            const window = self.windows.items[index];
            if (!self.reportClosed(window)) continue;
            slog.debug("Window destroyed: '{s}' (hwnd {*})", .{ window.character_name, hwnd });
            self.removeWindowAt(index);
        }
    }

    /// Catches windows closed without a destroy event, e.g. when that hook couldn't be installed.
    fn dropClosedWindows(self: *Scout) void {
        var i: usize = self.windows.items.len;
        while (i > 0) {
            i -= 1;
            const window = self.windows.items[i];
            if (win32.isWindow(window.window.toHwnd())) continue;
            if (!self.reportClosed(window)) continue;
            slog.info("Window closed without a destroy event: '{s}' (window {x})", .{ window.character_name, window.window.toInt() });
            self.removeWindowAt(i);
        }
    }

    /// Only for windows whose process has no title-change hook, since the hook catches every other rename.
    fn refreshUnhookedWindowTitles(self: *Scout) void {
        // Iterating by copy is safe: updateWindowTitle may rename entries but never adds or removes them.
        for (self.windows.items) |eve_window| {
            if (self.process_hooks.get(eve_window.process_id)) |hooks| {
                if (hooks.name_change != null) continue;
            }
            self.updateWindowTitle(eve_window.window.toHwnd());
        }
    }

    /// Once per tick; caller deinits the result, and `filters` are only read while scanning.
    pub fn update(self: *Scout, should_scan: bool, filters: []const WindowFilter) UpdateResult {
        self.dropDestroyedWindows();
        if (should_scan) self.dropClosedWindows();
        const closed = self.pending_closed;
        self.pending_closed = .empty;
        const name_changes = self.pending_name_changes;
        self.pending_name_changes = .empty;

        // The only place new windows are found; a creation hook would wake us for every window on the desktop.
        if (should_scan) {
            self.scanForEveWindows(filters) catch |err| {
                slog.warn("Failed to scan for windows, retrying on the next scan: {}", .{err});
            };
            self.refreshUnhookedWindowTitles();
        }
        self.unwatchUnusedProcesses();

        return .{
            .windows = self.getWindows(),
            .closed_windows = closed,
            .name_changes = name_changes,
        };
    }

    /// Null if `started_at_seconds` (UTC Unix) is outside the client's lifetime.
    pub fn backdateLogin(self: *Scout, window: WindowId, started_at_seconds: i64, now_seconds: i64) ?clock.Ticks {
        const index = self.indexOf(window.toHwnd()) orelse return null;
        const eve_window = &self.windows.items[index];
        if (eve_window.logged_in_at.isZero() or eve_window.is_login_time_exact) return null;

        const process_started = win32.processStartTime(eve_window.process_id) orelse {
            slog.warn("Failed to read when the client for '{s}' started, keeping its first-seen login time", .{eve_window.character_name});
            return null;
        };
        // Log names are whole seconds.
        if (started_at_seconds < process_started.toUnixSeconds() - 1 or started_at_seconds > now_seconds) {
            slog.debug("Ignoring gamelog session start for {s}: outside its client's lifetime", .{eve_window.character_name});
            return null;
        }

        const session_ms: u64 = @intCast((now_seconds - started_at_seconds) * std.time.ms_per_s);
        const backdated: clock.Ticks = .{ .ms = clock.Ticks.now().ms -| session_ms };
        if (backdated.isZero() or backdated.ms >= eve_window.logged_in_at.ms) return null;

        eve_window.logged_in_at = backdated;
        eve_window.is_login_time_exact = true;
        slog.info("Backdated login for {s} by {}s to its gamelog's session start", .{ eve_window.character_name, session_ms / std.time.ms_per_s });
        return backdated;
    }

    /// First live window with this name, which a filter's windows and logged-out clients share.
    pub fn getWindowByName(self: *const Scout, name: []const u8) ?WindowId {
        for (self.windows.items) |window| {
            if (std.mem.eql(u8, window.character_name, name) and win32.isWindow(window.window.toHwnd())) return window.window;
        }
        return null;
    }

    fn indexOf(self: *const Scout, hwnd: win32.HWND) ?usize {
        const target: WindowId = .fromHwnd(hwnd);
        for (self.windows.items, 0..) |window, index| {
            if (window.window == target) return index;
        }
        return null;
    }

    /// After a reload, before thumbnails rebuild: drops windows no filter matches now, as scans skip tracked ones, and renames those whose filter was.
    pub fn pruneNonMatchingWindows(self: *Scout, filters: []const WindowFilter) void {
        var i: usize = self.windows.items.len;
        while (i > 0) {
            i -= 1;
            const window = &self.windows.items[i];
            const filter = currentFilter(filters, window.window.toHwnd(), window.process_id) orelse {
                if (!self.reportClosed(window.*)) continue;
                self.removeWindowAt(i);
                continue;
            };
            if (!window.is_eve_client and !std.mem.eql(u8, window.character_name, filter.name)) self.renameWindow(window, filter.name);
        }
    }
};

/// What scanForEveWindows checks each window against.
const Scan = struct {
    scout: *Scout,
    /// Borrowed for the scan.
    filters: []const WindowFilter,
};

/// Set by listenForEvents, for the WinEvent callbacks alone.
var g_event_scout: ?*Scout = null;

pub fn isGenericCharacterName(name: []const u8) bool {
    return std.mem.eql(u8, name, GENERIC_CHARACTER_NAME);
}

/// Whether any window is an EVE client, at the login screen or not.
pub fn anyEveClient(windows: []const EveWindow) bool {
    for (windows) |window| {
        if (window.is_eve_client) return true;
    }
    return false;
}

/// Whether any window is past the login screen; a window filter's window counts, as it's never at one.
pub fn anyCharacterLoggedIn(windows: []const EveWindow) bool {
    for (windows) |window| {
        if (!isGenericCharacterName(window.character_name)) return true;
    }
    return false;
}

/// Whether a scan would track `hwnd`, for a window focused before a scan has found it.
pub fn matchesFilters(filters: []const WindowFilter, hwnd: win32.HWND) bool {
    // Class first, as in a scan: most windows focused fail it, sparing their process a query.
    var class_name_buffer: [MAX_CLASS_NAME_LENGTH:0]u8 = undefined;
    const class_name = win32.getClassName(hwnd, &class_name_buffer) orelse return false;
    if (matchingFilter(filters, class_name, null) == null) return false;
    var process_id: win32.DWORD = 0;
    _ = win32.GetWindowThreadProcessId(hwnd, &process_id);
    var executable_path_buffer: [win32.MAX_PATH:0]u8 = undefined;
    const executable_path = win32.queryProcessExecutablePath(process_id, &executable_path_buffer) orelse return false;
    return matchingFilter(filters, class_name, executable_path) != null;
}

/// "EVE - CharacterName" gives "CharacterName"; the whole title when nothing follows a " - ".
fn extractCharacterName(title: []const u8) []const u8 {
    const dash_index = std.mem.find(u8, title, " - ") orelse return title;
    const name = title[dash_index + " - ".len ..];
    return if (name.len == 0) title else name;
}

fn loginTime(is_eve_client: bool, character_name: []const u8) clock.Ticks {
    return if (is_eve_client and !isGenericCharacterName(character_name)) clock.Ticks.now() else .{};
}

fn freeClosedWindows(allocator: std.mem.Allocator, list: *std.ArrayList(ClosedWindow)) void {
    for (list.items) |closed_window| allocator.free(closed_window.character_name);
    list.deinit(allocator);
}

fn freeNameChanges(allocator: std.mem.Allocator, list: *std.ArrayList(NameChange)) void {
    for (list.items) |change| {
        allocator.free(change.old_name);
        allocator.free(change.new_name);
    }
    list.deinit(allocator);
}

/// First filter matching both class and executable; a null executable_path checks the class alone.
fn matchingFilter(filters: []const WindowFilter, class_name: []const u8, executable_path: ?[]const u8) ?*const WindowFilter {
    for (filters) |*filter| {
        if (!filter.matchesClass(class_name)) continue;
        if (executable_path) |path| {
            if (!filter.matchesExecutable(path)) continue;
        }
        return filter;
    }
    return null;
}

fn currentFilter(filters: []const WindowFilter, hwnd: win32.HWND, process_id: win32.DWORD) ?*const WindowFilter {
    var class_name_buffer: [MAX_CLASS_NAME_LENGTH:0]u8 = undefined;
    const class_name = win32.getClassName(hwnd, &class_name_buffer) orelse return null;

    var executable_path_buffer: [win32.MAX_PATH:0]u8 = undefined;
    const executable_path = win32.queryProcessExecutablePath(process_id, &executable_path_buffer) orelse return null;

    return matchingFilter(filters, class_name, executable_path);
}

/// False if a window closing under it, or a loop through a z-order change, cut it short; the windows it reached are still checked.
fn walkTopLevelWindows(scan: *const Scan) bool {
    // GetWindow sets an error only when the window it's asked about has gone, not at the end of the list.
    win32.SetLastError(0);
    var next = win32.GetTopWindow(null);
    var walked_count: usize = 0;
    while (next) |hwnd| : (walked_count += 1) {
        if (walked_count == MAX_WALKED_WINDOWS) return false;
        trackIfMatching(scan, hwnd);
        win32.SetLastError(0);
        next = win32.GetWindow(hwnd, win32.GW_HWNDNEXT);
    }
    return win32.GetLastError() == 0;
}

fn enumWindowsCallback(hwnd: win32.HWND, lParam: win32.LPARAM) callconv(.c) win32.BOOL {
    trackIfMatching(win32.lparamToPtr(Scan, lParam), hwnd);
    return win32.TRUE;
}

fn trackIfMatching(scan: *const Scan, hwnd: win32.HWND) void {
    const scout = scan.scout;

    if (!win32.isWindowVisible(hwnd)) return;

    if (scout.indexOf(hwnd) != null) return;

    // Class first, since it's much cheaper than opening the process for its executable path.
    var class_name_buffer: [MAX_CLASS_NAME_LENGTH:0]u8 = undefined;
    const class_name = win32.getClassName(hwnd, &class_name_buffer) orelse return;
    if (matchingFilter(scan.filters, class_name, null) == null) return;

    var process_id: win32.DWORD = 0;
    _ = win32.GetWindowThreadProcessId(hwnd, &process_id);

    var executable_path_buffer: [win32.MAX_PATH:0]u8 = undefined;
    const executable_path = win32.queryProcessExecutablePath(process_id, &executable_path_buffer) orelse return;
    const matching_filter = matchingFilter(scan.filters, class_name, executable_path) orelse return;

    var title_buffer: [MAX_TITLE_LENGTH]u8 = undefined;
    const title = win32.getWindowTitle(hwnd, &title_buffer) catch |err| switch (err) {
        error.MissingWindowTitle => return,
        else => {
            slog.err("Failed to get window title for hwnd {*}: {}", .{ hwnd, err });
            return;
        },
    };

    // Non-EVE titles aren't a stable per-window identity, so fall back to the filter's own name.
    const is_eve_client = std.mem.eql(u8, class_name, EVE_WINDOW_CLASS);
    const character_name_slice = if (is_eve_client) extractCharacterName(title) else matching_filter.name;
    const character_name = scout.allocator.dupe(u8, character_name_slice) catch |err| {
        slog.err("Failed to allocate character name '{s}' for hwnd {*}: {}", .{ character_name_slice, hwnd, err });
        return;
    };

    const eve_window: EveWindow = .{
        .window = .fromHwnd(hwnd),
        .character_name = character_name,
        .process_id = process_id,
        .is_eve_client = is_eve_client,
        .logged_out_order = scout.logoutOrder(character_name),
        .logged_in_at = loginTime(is_eve_client, character_name),
    };

    scout.windows.append(scout.allocator, eve_window) catch |err| {
        slog.err("Failed to add EVE window '{s}' (hwnd {*}) to list: {}", .{ character_name, hwnd, err });
        scout.freeWindow(eve_window);
        return;
    };
    scout.watchProcess(process_id);
    // Read again now its process is hooked, so a rename between the first read and the hook isn't missed.
    scout.updateWindowTitle(hwnd);
}

fn nameChangeCallback(_: win32.HWINEVENTHOOK, _: win32.DWORD, hwnd: win32.HWND, id_object: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    // The main window only, not child controls.
    if (id_object != 0) return;

    const scout = g_event_scout orelse return;
    if (scout.indexOf(hwnd) == null) return;
    scout.updateWindowTitle(hwnd);
    scout.reportEvent();
}

fn minimizeCallback(_: win32.HWINEVENTHOOK, _: win32.DWORD, hwnd: win32.HWND, id_object: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    // The main window only, not child controls.
    if (id_object != 0) return;

    const scout = g_event_scout orelse return;
    if (scout.indexOf(hwnd) == null) return;
    // The tick reads the new state, so a minimize only needs to wake it.
    scout.reportEvent();
}

fn windowDestroyCallback(_: win32.HWINEVENTHOOK, _: win32.DWORD, hwnd: win32.HWND, id_object: win32.LONG, _: win32.LONG, _: win32.DWORD, _: win32.DWORD) callconv(.c) void {
    // The main window only, not child controls.
    if (id_object != 0) return;

    const scout = g_event_scout orelse return;

    // By hwnd alone, since a partially-destroyed window can fail GetClassNameA.
    if (scout.indexOf(hwnd) == null) return;
    scout.pending_destroyed.append(scout.allocator, hwnd) catch |err| {
        slog.warn("Failed to note destroyed window {*}, so it's dropped at the next scan instead: {}", .{ hwnd, err });
    };
    scout.reportEvent();
}

const testing = std.testing;

test "anyCharacterLoggedIn counts any window past the login screen, including a filter's" {
    const window: WindowId = .fromInt(0x1000);
    const login_screen = [_]EveWindow{.{ .window = window, .character_name = GENERIC_CHARACTER_NAME, .process_id = 1, .is_eve_client = true }};
    try testing.expect(!anyCharacterLoggedIn(&login_screen));
    const filtered = [_]EveWindow{ login_screen[0], .{ .window = window, .character_name = "Discord", .process_id = 2, .is_eve_client = false } };
    try testing.expect(anyCharacterLoggedIn(&filtered));
}

test "extractCharacterName takes what follows ' - ', else the whole title" {
    try testing.expectEqualStrings("Some Pilot", extractCharacterName("EVE - Some Pilot"));
    try testing.expectEqualStrings("A - B", extractCharacterName("EVE - A - B"));
    try testing.expectEqualStrings("EVE", extractCharacterName("EVE"));
    try testing.expectEqualStrings("EVE - ", extractCharacterName("EVE - "));
}
