//! Finds EVE client windows and the character in each, through the OS's window events between periodic scans.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const window_scan = @import("../platform/window_scan.zig");
const config = @import("../config.zig");
const log = @import("../log.zig");

const ProcessWatch = window_scan.ProcessWatch;
const WindowFilter = config.WindowFilter;
const WindowId = window_id.WindowId;
const slog = log.Scoped("scout");

/// character_name before login or after logout while the client window stays open.
const GENERIC_CHARACTER_NAME = "EVE";

/// An EVE client's window class; windows of any other class come from user-added window filters.
const EVE_WINDOW_CLASS = "trinityWindow";
/// What tells an EVE client apart where windows have no class name.
const EVE_EXECUTABLE_NAME = "exefile.exe";

/// Long enough for "EVE - " plus any character name.
const MAX_TITLE_LENGTH = 64;

pub const EveWindow = struct {
    window: WindowId,
    /// Owned by Scout; a copy of an EveWindow borrows it until Scout drops the window.
    character_name: []const u8,
    process_id: u32,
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

    /// A client joined, left, or logged in or out since the caller last looked, when there were `known_count`.
    pub fn hasClientChanges(self: *const UpdateResult, known_count: usize) bool {
        return self.windows.len != known_count or self.name_changes.items.len > 0 or self.closed_windows.items.len > 0;
    }
};

pub const Scout = struct {
    allocator: std.mem.Allocator,
    windows: std.ArrayList(EveWindow),
    /// Windows the destroy hook saw close; update() drops them, since the hook can run while a tick still borrows `windows`.
    pending_destroyed: std.ArrayList(WindowId),
    /// Handed over by update().
    pending_closed: std.ArrayList(ClosedWindow),
    /// Handed over by update().
    pending_name_changes: std.ArrayList(NameChange),
    next_logout_order: u64 = 1,
    /// Title-change, minimize and destroy watches per tracked process, so other apps' events never wake us.
    process_hooks: std.AutoHashMapUnmanaged(u32, ProcessWatch),
    /// Set when a window stops being tracked; update() then stops watching processes left with none, outside any report.
    has_stale_process_hooks: bool = false,
    /// Called from the watches when a tracked window is renamed, minimized, restored or closed; null until listenForEvents.
    on_event: ?*const fn () void = null,
    /// Windows the filters rejected, each with the last scan that saw it, so a scan doesn't ask their processes again.
    rejected_windows: std.array_hash_map.Auto(WindowId, u32) = .empty,
    /// Of the filters rejected_windows were judged by; a scan with other filters clears it.
    rejected_filters_hash: u64 = 0,
    /// Counts scans, so a rejected window no scan sees any more is forgotten.
    scan_count: u32 = 0,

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

    fn watchProcess(self: *Scout, window: WindowId, process_id: u32) void {
        if (self.process_hooks.contains(process_id)) return;

        const hooks: ProcessWatch = .open(window, process_id);
        if (!hooks.hearsRenames()) slog.warn("Failed to hook title changes for pid {} - character name changes will be noticed within a second instead", .{process_id});
        if (!hooks.hearsDestroys()) slog.warn("Failed to hook window destroys for pid {} - closed windows will be noticed within a second instead", .{process_id});
        if (!hooks.hearsMinimizes()) slog.warn("Failed to hook minimizes for pid {} - minimized clients may be noticed a second late", .{process_id});

        self.process_hooks.put(self.allocator, process_id, hooks) catch |err| {
            slog.warn("Failed to record event hooks for pid {}, falling back to scans: {}", .{ process_id, err });
            hooks.close();
        };
    }

    fn unwatchUnusedProcesses(self: *Scout) void {
        if (!self.has_stale_process_hooks) return;
        self.has_stale_process_hooks = false;

        var it = self.process_hooks.iterator();
        while (it.next()) |entry| {
            if (self.tracksProcess(entry.key_ptr.*)) continue;
            entry.value_ptr.close();
            self.process_hooks.removeByPtr(entry.key_ptr);
            // Removal invalidates the iterator.
            it = self.process_hooks.iterator();
        }
    }

    fn tracksProcess(self: *const Scout, process_id: u32) bool {
        for (self.windows.items) |window| {
            if (window.process_id == process_id) return true;
        }
        return false;
    }

    /// Points the window events at this Scout, which mustn't move afterwards.
    pub fn listenForEvents(self: *Scout, on_event: *const fn () void) void {
        self.on_event = on_event;
        g_event_scout = self;
        window_scan.setReports(.{ .renamed = onRenamed, .minimized = onMinimized, .destroyed = onDestroyed });
    }

    fn reportEvent(self: *const Scout) void {
        if (self.on_event) |on_event| on_event();
    }

    pub fn deinit(self: *Scout) void {
        if (g_event_scout == self) {
            g_event_scout = null;
            window_scan.setReports(null);
        }

        var hooks = self.process_hooks.valueIterator();
        while (hooks.next()) |process_hooks| process_hooks.close();
        self.process_hooks.deinit(self.allocator);

        self.pending_destroyed.deinit(self.allocator);
        freeClosedWindows(self.allocator, &self.pending_closed);
        freeNameChanges(self.allocator, &self.pending_name_changes);

        for (self.windows.items) |window| self.freeWindow(window);
        self.windows.deinit(self.allocator);
        self.rejected_windows.deinit(self.allocator);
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
    pub fn notLoggedInWindows(self: *const Scout, allocator: std.mem.Allocator) !std.ArrayList(WindowId) {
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
        const filters_hash = hashFilters(filters);
        if (filters_hash != self.rejected_filters_hash) {
            self.rejected_windows.clearRetainingCapacity();
            self.rejected_filters_hash = filters_hash;
        }
        self.scan_count +%= 1;
        var scan: Scan = .{ .scout = self, .filters = filters };
        try window_scan.forEachTopLevel(&scan, visitWindow);
        self.forgetUnseenRejections();
    }

    fn rejectWindow(self: *Scout, window: WindowId) void {
        self.rejected_windows.put(self.allocator, window, self.scan_count) catch |err| {
            slog.warn("Failed to remember a window the filters rejected, so the next scan checks it again: {}", .{err});
        };
    }

    /// Their ids can be reused for new windows, which must be judged afresh.
    fn forgetUnseenRejections(self: *Scout) void {
        var index: usize = self.rejected_windows.count();
        while (index > 0) {
            index -= 1;
            if (self.rejected_windows.values()[index] != self.scan_count) self.rejected_windows.swapRemoveAt(index);
        }
    }

    pub fn eveWindows(self: *const Scout) []const EveWindow {
        return self.windows.items;
    }

    fn updateWindowTitle(self: *Scout, window: WindowId) void {
        const index = self.indexOf(window) orelse return;
        const eve_window = &self.windows.items[index];
        // A filter's windows are named after the filter, not their title.
        if (!eve_window.is_eve_client) return;

        var title_buffer: [MAX_TITLE_LENGTH]u8 = undefined;
        const current_title = window_scan.title(eve_window.window, &title_buffer) catch |err| switch (err) {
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
        hideCharacterName(eve_window.is_eve_client, new_name);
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
        for (self.pending_destroyed.items) |destroyed| {
            const index = self.indexOf(destroyed) orelse continue;
            const window = self.windows.items[index];
            if (!self.reportClosed(window)) continue;
            slog.debug("Window destroyed: '{s}' (window {x})", .{ window.character_name, destroyed.toInt() });
            self.removeWindowAt(index);
        }
    }

    /// Catches windows closed without a destroy event, e.g. when that hook couldn't be installed.
    fn dropClosedWindows(self: *Scout) void {
        var index: usize = self.windows.items.len;
        while (index > 0) {
            index -= 1;
            const window = self.windows.items[index];
            if (window.window.exists()) continue;
            if (!self.reportClosed(window)) continue;
            slog.info("Window closed without a destroy event: '{s}' (window {x})", .{ window.character_name, window.window.toInt() });
            self.removeWindowAt(index);
        }
    }

    /// Only for windows whose process has no title-change hook, since the hook catches every other rename.
    fn refreshUnhookedWindowTitles(self: *Scout) void {
        // Iterating by copy is safe: updateWindowTitle may rename entries but never adds or removes them.
        for (self.windows.items) |eve_window| {
            if (self.process_hooks.get(eve_window.process_id)) |hooks| {
                if (hooks.hearsRenames()) continue;
            }
            self.updateWindowTitle(eve_window.window);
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
            .windows = self.eveWindows(),
            .closed_windows = closed,
            .name_changes = name_changes,
        };
    }

    /// Null if `started_at_seconds` (UTC Unix) is outside the client's lifetime.
    pub fn backdateLogin(self: *Scout, window: WindowId, started_at_seconds: i64, now_seconds: i64) ?clock.Ticks {
        const index = self.indexOf(window) orelse return null;
        const eve_window = &self.windows.items[index];
        if (eve_window.logged_in_at.isZero() or eve_window.is_login_time_exact) return null;

        const process_started_seconds = window_scan.processStartSeconds(eve_window.process_id) orelse {
            slog.warn("Failed to read when the client for '{s}' started, keeping its first-seen login time", .{eve_window.character_name});
            return null;
        };
        // Log names are whole seconds.
        if (started_at_seconds < process_started_seconds - 1 or started_at_seconds > now_seconds) {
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
    pub fn windowByName(self: *const Scout, name: []const u8) ?WindowId {
        for (self.windows.items) |window| {
            if (std.mem.eql(u8, window.character_name, name) and window.window.exists()) return window.window;
        }
        return null;
    }

    fn indexOf(self: *const Scout, target: WindowId) ?usize {
        for (self.windows.items, 0..) |window, index| {
            if (window.window == target) return index;
        }
        return null;
    }

    /// After a reload, before thumbnails rebuild: drops windows no filter matches now, as scans skip tracked ones, and renames those whose filter was.
    pub fn pruneNonMatchingWindows(self: *Scout, filters: []const WindowFilter) void {
        var index: usize = self.windows.items.len;
        while (index > 0) {
            index -= 1;
            const window = &self.windows.items[index];
            const filter = switch (verdictOf(filters, window.window, window.process_id)) {
                .matched => |matched| matched,
                .rejected, .undecided => {
                    if (!self.reportClosed(window.*)) continue;
                    self.removeWindowAt(index);
                    continue;
                },
            };
            if (!window.is_eve_client and !std.mem.eql(u8, window.character_name, filter.name)) self.renameWindow(window, filter.name);
        }
    }
};

/// What the filters make of a window; undecided while what they match on can't be read.
const Verdict = union(enum) {
    matched: *const WindowFilter,
    rejected,
    undecided,
};

/// What scanForEveWindows checks each window against.
const Scan = struct {
    scout: *Scout,
    /// Borrowed for the scan.
    filters: []const WindowFilter,
};

/// Set by listenForEvents, for the window event reports alone.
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

/// Whether a scan would track `window`, for a window focused before a scan has found it.
pub fn matchesFilters(filters: []const WindowFilter, window: WindowId) bool {
    return verdictOf(filters, window, window_scan.processId(window)) == .matched;
}

/// "EVE - CharacterName" gives "CharacterName"; the whole title when nothing follows a " - ".
fn extractCharacterName(title: []const u8) []const u8 {
    const dash_index = std.mem.find(u8, title, " - ") orelse return title;
    const name = title[dash_index + " - ".len ..];
    return if (name.len == 0) title else name;
}

/// Leaves the login screen's "EVE" and other apps' filter names showing in the log.
fn hideCharacterName(is_eve_client: bool, name: []const u8) void {
    if (is_eve_client and !isGenericCharacterName(name)) log.hideName(.character, name);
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

/// A null `class_name` leaves only filters naming an executable; a null `executable_path` checks the class alone.
fn matchingFilter(filters: []const WindowFilter, class_name: ?[]const u8, executable_path: ?[]const u8) ?*const WindowFilter {
    for (filters) |*filter| {
        if (class_name) |class| {
            if (!filter.matchesClass(class)) continue;
        } else if (filter.executable_names.items.len == 0) continue;
        if (executable_path) |path| {
            if (!filter.matchesExecutable(path)) continue;
        }
        return filter;
    }
    return null;
}

/// The class first where windows have one, since it's much cheaper than asking the process for its executable path.
fn verdictOf(filters: []const WindowFilter, window: WindowId, process_id: u32) Verdict {
    var class_name_buffer: [window_scan.MAX_CLASS_NAME_LENGTH:0]u8 = undefined;
    const class_name: ?[]const u8 = if (window_scan.HAS_CLASS_NAMES) window_scan.className(window, &class_name_buffer) orelse return .undecided else null;
    if (class_name != null and matchingFilter(filters, class_name, null) == null) return .rejected;

    // Unreadable for a window that doesn't name its process yet, or one whose process has just gone.
    var executable_path_buffer: [window_scan.MAX_PATH_LENGTH:0]u8 = undefined;
    const executable_path = window_scan.executablePath(process_id, &executable_path_buffer) orelse return .undecided;
    const filter = matchingFilter(filters, class_name, executable_path) orelse return .rejected;
    return .{ .matched = filter };
}

/// Changes with what the filters match on, but not their names.
fn hashFilters(filters: []const WindowFilter) u64 {
    var hasher: std.hash.Wyhash = .init(0);
    hasher.update(std.mem.asBytes(&filters.len));
    for (filters) |*filter| {
        hasher.update(std.mem.asBytes(&filter.enabled));
        hashStrings(&hasher, filter.class_names.items);
        hashStrings(&hasher, filter.executable_names.items);
    }
    return hasher.final();
}

/// Each with its length, so ["ab", "c"] and ["a", "bc"] differ.
fn hashStrings(hasher: *std.hash.Wyhash, strings: []const []const u8) void {
    hasher.update(std.mem.asBytes(&strings.len));
    for (strings) |string| {
        hasher.update(std.mem.asBytes(&string.len));
        hasher.update(string);
    }
}

/// By its class where windows have one, else by its executable.
fn isEveClient(window: WindowId, process_id: u32) bool {
    if (window_scan.HAS_CLASS_NAMES) {
        var class_name_buffer: [window_scan.MAX_CLASS_NAME_LENGTH:0]u8 = undefined;
        const class_name = window_scan.className(window, &class_name_buffer) orelse return false;
        return std.mem.eql(u8, class_name, EVE_WINDOW_CLASS);
    }
    var executable_path_buffer: [window_scan.MAX_PATH_LENGTH:0]u8 = undefined;
    const executable_path = window_scan.executablePath(process_id, &executable_path_buffer) orelse return false;
    return std.ascii.endsWithIgnoreCase(executable_path, EVE_EXECUTABLE_NAME);
}

fn visitWindow(context: *anyopaque, window: WindowId) void {
    const scan: *const Scan = @ptrCast(@alignCast(context));
    trackIfMatching(scan, window);
}

fn trackIfMatching(scan: *const Scan, window: WindowId) void {
    const scout = scan.scout;
    if (!window_scan.isShown(window)) return;
    if (scout.indexOf(window) != null) return;
    if (scout.rejected_windows.getPtr(window)) |last_scan| {
        last_scan.* = scout.scan_count;
        return;
    }

    const process_id = window_scan.processId(window);
    const matching_filter = switch (verdictOf(scan.filters, window, process_id)) {
        .matched => |filter| filter,
        .rejected => return scout.rejectWindow(window),
        .undecided => return,
    };

    var title_buffer: [MAX_TITLE_LENGTH]u8 = undefined;
    const title = window_scan.title(window, &title_buffer) catch |err| switch (err) {
        error.MissingWindowTitle => return,
        else => {
            slog.err("Failed to get window title for window {x}: {}", .{ window.toInt(), err });
            return;
        },
    };

    // Non-EVE titles aren't a stable per-window identity, so fall back to the filter's own name.
    const is_eve_client = isEveClient(window, process_id);
    const character_name_slice = if (is_eve_client) extractCharacterName(title) else matching_filter.name;
    hideCharacterName(is_eve_client, character_name_slice);
    const character_name = scout.allocator.dupe(u8, character_name_slice) catch |err| {
        slog.err("Failed to allocate character name '{s}' for window {x}: {}", .{ character_name_slice, window.toInt(), err });
        return;
    };

    const eve_window: EveWindow = .{
        .window = window,
        .character_name = character_name,
        .process_id = process_id,
        .is_eve_client = is_eve_client,
        .logged_out_order = scout.logoutOrder(character_name),
        .logged_in_at = loginTime(is_eve_client, character_name),
    };

    scout.windows.append(scout.allocator, eve_window) catch |err| {
        slog.err("Failed to add EVE window '{s}' (window {x}) to list: {}", .{ character_name, window.toInt(), err });
        scout.freeWindow(eve_window);
        return;
    };
    scout.watchProcess(window, process_id);
    // Read again now its process is watched, so a rename between the first read and the watch isn't missed.
    scout.updateWindowTitle(window);
}

fn onRenamed(window: WindowId) void {
    const scout = g_event_scout orelse return;
    if (scout.indexOf(window) == null) return;
    scout.updateWindowTitle(window);
    scout.reportEvent();
}

fn onMinimized(window: WindowId) void {
    const scout = g_event_scout orelse return;
    if (scout.indexOf(window) == null) return;
    // The tick reads the new state, so a minimize only needs to wake it.
    scout.reportEvent();
}

/// By the window alone, since a partly destroyed window can't say what it was.
fn onDestroyed(window: WindowId) void {
    const scout = g_event_scout orelse return;
    if (scout.indexOf(window) == null) return;
    scout.pending_destroyed.append(scout.allocator, window) catch |err| {
        slog.warn("Failed to note destroyed window {x}, so it's dropped at the next scan instead: {}", .{ window.toInt(), err });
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

test "without a class, only a filter naming an executable can match" {
    var class_names: std.ArrayList([]const u8) = .empty;
    defer class_names.deinit(testing.allocator);
    try class_names.append(testing.allocator, "trinityWindow");
    var executable_names: std.ArrayList([]const u8) = .empty;
    defer executable_names.deinit(testing.allocator);
    try executable_names.append(testing.allocator, "exefile.exe");
    const filters = [_]WindowFilter{
        .{ .name = "class only", .class_names = class_names },
        .{ .name = "executable", .executable_names = executable_names },
    };
    try testing.expectEqualStrings("executable", matchingFilter(&filters, null, "C:\\EVE\\bin64\\exefile.exe").?.name);
    try testing.expectEqual(null, matchingFilter(&filters, null, "/usr/bin/firefox"));
}

test "hashFilters changes with what a filter matches on, but not its name" {
    var one_name: std.ArrayList([]const u8) = .empty;
    defer one_name.deinit(testing.allocator);
    try one_name.append(testing.allocator, "exefile.exe");
    var two_names: std.ArrayList([]const u8) = .empty;
    defer two_names.deinit(testing.allocator);
    try two_names.appendSlice(testing.allocator, &.{ "exefile.exe", "discord" });

    const original = hashFilters(&.{.{ .name = "EVE", .executable_names = one_name }});
    try testing.expectEqual(original, hashFilters(&.{.{ .name = "Renamed", .executable_names = one_name }}));
    try testing.expect(hashFilters(&.{.{ .name = "EVE", .executable_names = one_name, .enabled = false }}) != original);
    try testing.expect(hashFilters(&.{.{ .name = "EVE", .executable_names = two_names }}) != original);
}

test "hashFilters tells strings apart by where they split" {
    var first_names: std.ArrayList([]const u8) = .empty;
    defer first_names.deinit(testing.allocator);
    try first_names.appendSlice(testing.allocator, &.{ "ab", "c" });
    var second_names: std.ArrayList([]const u8) = .empty;
    defer second_names.deinit(testing.allocator);
    try second_names.appendSlice(testing.allocator, &.{ "a", "bc" });
    const first = [_]WindowFilter{.{ .executable_names = first_names }};
    const second = [_]WindowFilter{.{ .executable_names = second_names }};
    try testing.expect(hashFilters(&first) != hashFilters(&second));
}
