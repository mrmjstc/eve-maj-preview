//! Sets each EVE client's CPU priority and efficiency mode as the CPU Priority settings ask, and puts them back on exit.
const std = @import("std");
const process_priority = @import("../platform/process_priority.zig");
const clock = @import("../platform/clock.zig");
const window_id = @import("../platform/window_id.zig");
const config = @import("../config.zig");
const scout = @import("../clients/scout.zig");
const plan = @import("plan.zig");
const log = @import("../log.zig");

const OsProcess = process_priority.Process;
const Speed = plan.Speed;
const slog = log.Scoped("cpu_priority");

/// Processes let go of in one tick; any more wait for the next.
const MAX_FORGOTTEN_PER_TICK = 64;

/// App owns it, so it outlives a Save or profile switch; main thread only.
pub const CpuPriority = struct {
    allocator: std.mem.Allocator,
    /// Each client process opened, by ID; its handle stays open while it's a client, so the ID can't be reused meanwhile.
    processes: std.AutoHashMapUnmanaged(u32, Process) = .empty,
    /// Processes Windows wouldn't let us change, so each is logged once and not tried again.
    refused: std.AutoHashMapUnmanaged(u32, void) = .empty,
    /// Kept while focus is outside EVE, so the client you'll likely return to stays at full speed.
    focused_process_id: ?u32 = null,
    /// When focus last moved to another client; background clients are slowed only SETTLE_MS after it.
    focused_at: clock.Ticks = .{},

    const Process = struct {
        os_process: OsProcess,
        /// Null until first set.
        applied: ?Speed = null,
    };

    pub fn init(allocator: std.mem.Allocator) CpuPriority {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *CpuPriority) void {
        self.restoreAll();
        var processes = self.processes.valueIterator();
        while (processes.next()) |process| process.os_process.close();
        self.processes.deinit(self.allocator);
        self.refused.deinit(self.allocator);
    }

    /// Every client changed back to the OS's default; also for an exit that skips deinit.
    pub fn restoreAll(self: *CpuPriority) void {
        var processes = self.processes.valueIterator();
        while (processes.next()) |process| {
            const applied = process.applied orelse continue;
            if (std.meta.eql(applied, Speed{})) continue;
            // Teardown: a client that won't change back keeps its speed until it closes.
            apply(&process.os_process, .{}) catch continue;
            process.applied = .{};
        }
    }

    /// Before `focused` comes forward and when it takes focus, so a slowed client draws its first frame at full speed.
    pub fn focusClient(self: *CpuPriority, settings: *const config.CpuPriority, windows: []const scout.EveWindow, focused: window_id.WindowId, now: clock.Ticks) void {
        if (!process_priority.IS_SUPPORTED) return;
        const window = for (windows) |candidate| {
            if (candidate.window == focused) break candidate;
        } else return;
        if (!window.is_eve_client) return;
        if (self.focused_process_id == window.process_id) return;
        self.focused_process_id = window.process_id;
        self.focused_at = now;
        const options = optionsOf(settings);
        self.setSpeed(options, window.process_id, plan.wantedSpeed(options, .focused), false);
    }

    /// Focus moved lately enough that the background clients are still to be slowed.
    pub fn isSettling(self: *const CpuPriority, now: clock.Ticks) bool {
        return now.elapsedSince(self.focused_at) < plan.SETTLE_MS;
    }

    /// Each tick, after the scan: every client to the speed its role wants, and processes no longer clients put back and let go.
    pub fn update(self: *CpuPriority, settings: *const config.CpuPriority, profile: *const config.Config, windows: []const scout.EveWindow, now: clock.Ticks) void {
        if (!process_priority.IS_SUPPORTED) return;
        const options = optionsOf(settings);
        if (!options.isAnyOn() and self.processes.count() == 0 and self.refused.count() == 0) return;
        self.forgetGone(windows);
        const is_settling = self.isSettling(now);
        for (windows) |window| {
            if (!window.is_eve_client) continue;
            const role: plan.Role = if (self.focused_process_id == window.process_id)
                .focused
            else if (profile.isExcludedFromCpuPriority(window.character_name))
                .excluded
            else
                .background;
            self.setSpeed(options, window.process_id, plan.wantedSpeed(options, role), is_settling);
        }
        if (options.isAnyOn()) self.reassertFocused();
    }

    /// Windows can put a slowed client back to Normal priority as it takes focus, undoing the raise.
    fn reassertFocused(self: *CpuPriority) void {
        const process_id = self.focused_process_id orelse return;
        const process = self.processes.getPtr(process_id) orelse return;
        const applied = process.applied orelse return;
        if (process.os_process.hasPriority(applied.priority)) return;
        apply(&process.os_process, applied) catch |err| {
            self.refuse(process_id, err);
            return;
        };
        slog.debug("Client pid {d}'s priority was changed outside the app, so it's set to {s} again", .{ process_id, @tagName(applied.priority) });
    }

    fn setSpeed(self: *CpuPriority, options: plan.Options, process_id: u32, wanted: Speed, is_settling: bool) void {
        if (self.refused.contains(process_id)) return;
        const existing = self.processes.getPtr(process_id);
        const applied = if (existing) |process| process.applied else null;
        const next = plan.nextSpeed(options, applied, wanted, is_settling) orelse return;
        const process = existing orelse self.open(process_id) orelse return;
        apply(&process.os_process, next) catch |err| {
            self.refuse(process_id, err);
            return;
        };
        process.applied = next;
        slog.debug("Client pid {d} now at {s} priority, {s} throttling", .{ process_id, @tagName(next.priority), @tagName(next.throttle) });
    }

    fn open(self: *CpuPriority, process_id: u32) ?*Process {
        const os_process = OsProcess.open(process_id) catch |err| {
            self.refuse(process_id, err);
            return null;
        };
        const entry = self.processes.getOrPut(self.allocator, process_id) catch |err| {
            os_process.close();
            slog.warn("Failed to track client pid {d} for CPU Priority, leaving it as it is: {}", .{ process_id, err });
            return null;
        };
        entry.value_ptr.* = .{ .os_process = os_process };
        return entry.value_ptr;
    }

    /// Logs why and lets go of the process, which is left as it is and not tried again.
    fn refuse(self: *CpuPriority, process_id: u32, err: anyerror) void {
        const last_error = process_priority.lastErrorCode();
        slog.warn("Failed to change the speed of client pid {d} (OS error {d}), leaving it as it is; if EVE runs as administrator, this app must too: {}", .{ process_id, last_error, err });
        if (self.processes.fetchRemove(process_id)) |removed| removed.value.os_process.close();
        self.refused.put(self.allocator, process_id, {}) catch |put_err| {
            slog.warn("Failed to remember that client pid {d} can't be changed, so it's tried again: {}", .{ process_id, put_err });
        };
    }

    /// Puts back a process that's still running but no longer a client, e.g. once a window filter stops matching it.
    fn forgetGone(self: *CpuPriority, windows: []const scout.EveWindow) void {
        var gone: [MAX_FORGOTTEN_PER_TICK]u32 = undefined;
        var gone_count: usize = 0;
        var processes = self.processes.iterator();
        while (processes.next()) |entry| {
            if (gone_count == gone.len) break;
            if (isClientProcess(windows, entry.key_ptr.*)) continue;
            gone[gone_count] = entry.key_ptr.*;
            gone_count += 1;
        }
        for (gone[0..gone_count]) |process_id| {
            const removed = self.processes.fetchRemove(process_id) orelse continue;
            defer removed.value.os_process.close();
            const applied = removed.value.applied orelse continue;
            if (std.meta.eql(applied, Speed{})) continue;
            apply(&removed.value.os_process, .{}) catch |err| {
                slog.debug("Left pid {d} as it was, as it has likely closed: {}", .{ process_id, err });
            };
        }

        gone_count = 0;
        var refused = self.refused.keyIterator();
        while (refused.next()) |process_id| {
            if (gone_count == gone.len) break;
            if (isClientProcess(windows, process_id.*)) continue;
            gone[gone_count] = process_id.*;
            gone_count += 1;
        }
        for (gone[0..gone_count]) |process_id| _ = self.refused.remove(process_id);
    }
};

fn optionsOf(settings: *const config.CpuPriority) plan.Options {
    return .{
        .raises_focused = settings.raise_focused_client,
        .lowers_background = settings.lower_background_clients,
        .throttles_background = settings.background_efficiency_mode,
    };
}

fn isClientProcess(windows: []const scout.EveWindow, process_id: u32) bool {
    for (windows) |window| {
        if (window.is_eve_client and window.process_id == process_id) return true;
    }
    return false;
}

fn apply(os_process: *const OsProcess, speed: Speed) !void {
    try os_process.apply(speed.priority, speed.throttle);
}
