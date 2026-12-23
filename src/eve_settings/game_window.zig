//! Keeps the monitor and UI scale EVE starts with as the monitor setup in use has them, in the settings the clients of a settings profile share; main thread only.
const std = @import("std");
const clock = @import("../platform/clock.zig");
const atomic_file = @import("../platform/atomic_file.zig");
const read_only_file = @import("../platform/read_only_file.zig");
const monitor_id = @import("../platform/monitor_id.zig");
const config_mod = @import("../config.zig");
const game_monitors = @import("../layout/game_monitors.zig");
const schedule = @import("../util/schedule.zig");
const dated_backup = @import("dated_backup.zig");
const settings_profiles = @import("settings_profiles.zig");
const shared_settings = @import("shared_settings.zig");
const log = @import("../log.zig");

const Plan = shared_settings.WindowPlan;
const slog = log.Scoped("game_window");

const CHECK_INTERVAL_MS = 60 * 1000;
/// Between checks just after a client's window closed: it writes its own window back some seconds later.
const CLOSING_CHECK_INTERVAL_MS = 5 * 1000;
const CLOSING_CHECK_MS = 60 * 1000;
const MAX_FILE_SIZE = 4 * 1024 * 1024;

/// The tick follow runs on.
pub const Tick = struct {
    /// The running ones, which know the monitor setup in use.
    global_settings: *const config_mod.Global,
    start: clock.Ticks,
    interval_ms: u32,
    /// The monitors are looked up only then.
    is_full_scan: bool,
    has_closed_client: bool,
};

pub const GameWindow = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    /// What the files were last checked for.
    checked_plan: ?Plan = null,
    checked_at: clock.Ticks = .{},
    /// When a client last closed.
    closed_at: clock.Ticks = .{},

    pub fn init(allocator: std.mem.Allocator, io: std.Io) GameWindow {
        return .{ .allocator = allocator, .io = io };
    }

    /// Each tick. A running client keeps its window until it's started again.
    pub fn follow(self: *GameWindow, tick: *const Tick) void {
        if (!monitor_id.LISTS_IN_EVE_ORDER) return;
        if (tick.has_closed_client) self.closed_at = tick.start;
        if (!tick.is_full_scan) return;
        const setup = tick.global_settings.currentSetup() orelse return;
        if (setup.game_monitor.len == 0) {
            self.checked_plan = null;
            return;
        }
        var arena_state: std.heap.ArenaAllocator = .init(self.allocator);
        defer arena_state.deinit();
        const arena = arena_state.allocator();
        // Null while the monitors are changing.
        const plan = planFor(arena, setup) catch |err| {
            slog.err("Failed to look up the monitor EVE starts on: {}", .{err});
            return;
        } orelse return;
        if (!self.isCheckDue(tick, plan)) return;
        self.checked_plan = plan;
        self.checked_at = tick.start;
        self.applyToProfiles(arena, plan) catch |err| slog.err("Failed to set the monitor EVE starts on: {}", .{err});
    }

    fn isCheckDue(self: *const GameWindow, tick: *const Tick, plan: Plan) bool {
        if (!std.meta.eql(self.checked_plan, @as(?Plan, plan))) return true;
        const is_closing = !self.closed_at.isZero() and tick.start.elapsedSince(self.closed_at) <= CLOSING_CHECK_MS;
        return schedule.isDue(tick.start.elapsedSince(self.checked_at), if (is_closing) CLOSING_CHECK_INTERVAL_MS else CHECK_INTERVAL_MS, tick.interval_ms);
    }

    fn applyToProfiles(self: *GameWindow, arena: std.mem.Allocator, plan: Plan) !void {
        const environ_map = config_mod.environMap() orelse return error.EnvironmentNotLoaded;
        for (try settings_profiles.scanProfiles(arena, self.io, environ_map)) |profile| {
            const is_changed = applyToFile(arena, self.io, profile.path, plan) catch |err| {
                slog.err("Failed to set the monitor EVE starts on in '{s}': {}", .{ profile.path, err });
                continue;
            };
            if (is_changed) slog.info("EVE starts on monitor {d} at {d}x{d} with settings profile '{s}'", .{ plan.adapter, plan.width, plan.height, profile.label });
        }
    }
};

/// Null when the setup's game monitor isn't connected.
fn planFor(arena: std.mem.Allocator, setup: *const config_mod.MonitorSetup) !?Plan {
    for (try game_monitors.connected(arena)) |monitor| {
        if (!std.mem.eql(u8, monitor.label, setup.game_monitor)) continue;
        return .{ .adapter = monitor.eve_index, .width = monitor.pixels.width, .height = monitor.pixels.height, .ui_scale_percent = setup.game_ui_scale_percent };
    }
    return null;
}

/// Returns whether the file changed. A locked file stays locked: the lock is against EVE's changes, and this is the user's own.
fn applyToFile(arena: std.mem.Allocator, io: std.Io, path: []const u8, plan: Plan) !bool {
    const original = try std.Io.Dir.cwd().readFileAlloc(io, path, arena, .limited(MAX_FILE_SIZE));
    const changed = try shared_settings.withWindow(arena, original, plan, clock.unixSecondsNow()) orelse return false;
    if (!try hasAutomaticBackup(io, path)) _ = try dated_backup.make(arena, io, path, try .now(), .automatic);
    const is_locked = try read_only_file.isReadOnly(arena, io, path);
    if (is_locked) try read_only_file.setReadOnly(arena, io, path, false);
    defer if (is_locked) read_only_file.setReadOnly(arena, io, path, true) catch |err| {
        slog.err("Failed to lock '{s}' again: {}", .{ path, err });
    };
    try atomic_file.write(arena, io, path, changed);
    return true;
}

/// One is enough, as it holds what the user had before the app's first change.
fn hasAutomaticBackup(io: std.Io, path: []const u8) !bool {
    var dir = try std.Io.Dir.cwd().openDir(io, std.Io.Dir.path.dirname(path) orelse return error.InvalidPath, .{ .iterate = true });
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        const name = dated_backup.parseName(entry.name) orelse continue;
        if (name.kind == .automatic and std.mem.eql(u8, name.file_name, std.Io.Dir.path.basename(path))) return true;
    }
    return false;
}

const testing = std.testing;

const TEST_PLAN: Plan = .{ .adapter = 1, .width = 1920, .height = 1200, .ui_scale_percent = 90 };

test "files are checked at once for another plan, often after a client closed, and seldom otherwise" {
    var game_window: GameWindow = .init(testing.allocator, testing.io);
    var tick: Tick = .{ .global_settings = undefined, .start = .{ .ms = 1_000_000 }, .interval_ms = 1000, .is_full_scan = true, .has_closed_client = false };
    try testing.expect(game_window.isCheckDue(&tick, TEST_PLAN));

    game_window.checked_plan = TEST_PLAN;
    game_window.checked_at = .{ .ms = 1_000_000 - 10_000 };
    try testing.expect(!game_window.isCheckDue(&tick, TEST_PLAN));
    var other = TEST_PLAN;
    other.adapter = 2;
    try testing.expect(game_window.isCheckDue(&tick, other));

    game_window.closed_at = .{ .ms = 1_000_000 - 8_000 };
    try testing.expect(game_window.isCheckDue(&tick, TEST_PLAN));
    tick.start = .{ .ms = 1_000_000 + 60_000 };
    game_window.checked_at = .{ .ms = 1_000_000 + 40_000 };
    try testing.expect(!game_window.isCheckDue(&tick, TEST_PLAN));
}
