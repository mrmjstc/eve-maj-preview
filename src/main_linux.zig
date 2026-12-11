//! The Linux build's entry point, which so far shows the EVE clients on the X server as a row of named live thumbnails, logs their changes and what their logs say, and cycles through them on Numpad 4 and 6.
const std = @import("std");
const builtin = @import("builtin");
const connection_mod = @import("platform/x11/connection.zig");
const event_loop = @import("platform/event_loop.zig");
const mailbox_mod = @import("platform/mailbox.zig");
const monitor_id = @import("platform/monitor_id.zig");
const win32 = @import("platform/win32.zig");
const vk = @import("platform/virtual_keys.zig");
const window_id = @import("platform/window_id.zig");
const xlib = @import("platform/x11/xlib.zig");
const window_manager = @import("platform/x11/window_manager.zig");
const window_scan = @import("platform/x11/window_scan.zig");
const chatlog = @import("chatlog.zig");
const config_mod = @import("config.zig");
const wire = @import("config/wire.zig");
const events = @import("events.zig");
const grab_bindings = @import("hotkeys/grab_bindings.zig");
const monitors = @import("layout/monitors.zig");
const scout_mod = @import("clients/scout.zig");
const thumbnail_row = @import("linux/thumbnail_row.zig");
const log = @import("log.zig");

const AppEvent = events.AppEvent;
const Connection = connection_mod.Connection;
const Delivery = mailbox_mod.Delivery;
const EventLoop = event_loop.EventLoop;
const Scout = scout_mod.Scout;
const ThumbnailRow = thumbnail_row.ThumbnailRow;
const WindowFilter = config_mod.WindowFilter;
const WindowId = window_id.WindowId;
const slog = log.Scoped("main");

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

const SCAN_INTERVAL_MS = 1000;

const Cycle = enum(c_int) {
    forward = 1,
    backward = 2,
};

const Runner = struct {
    allocator: std.mem.Allocator,
    connection: *const Connection,
    scout: *Scout,
    filters: []const WindowFilter,
    thumbnails: *ThumbnailRow,
    monitor: *chatlog.Monitor,
    known_count: usize = 0,
    active: ?WindowId = null,
    /// Set by X events while they're drained, and acted on once they all are.
    should_update: bool = false,
    has_focus_changed: bool = false,

    fn deliver(self: *Runner, delivery: Delivery) void {
        const event = AppEvent.fromDelivery(delivery) orelse return;
        switch (event) {
            .timer => |timer| if (timer == .tick) self.update(true),
            .hotkey => |press| if (!press.is_repeat) self.cycle(std.enums.fromInt(Cycle, press.id) orelse return),
            .chatlog_findings => self.reportFindings(),
            else => {},
        }
        log.flushConsole();
        log.flush();
    }

    /// After the X events waiting have been handled.
    fn afterEvents(self: *Runner) void {
        if (self.should_update) self.update(false);
        if (self.has_focus_changed) self.noteActive();
        self.should_update = false;
        self.has_focus_changed = false;
        log.flushConsole();
    }

    fn update(self: *Runner, should_scan: bool) void {
        var result = self.scout.update(should_scan, self.filters);
        defer result.deinit(self.allocator);
        self.monitor.update(&result) catch |err| slog.err("Failed to pass the clients to the log monitor: {}", .{err});
        for (result.closed_windows.items) |closed| slog.info("Client closed: '{s}'", .{closed.character_name});
        for (result.name_changes.items) |change| slog.info("Client renamed: '{s}' -> '{s}'", .{ change.old_name, change.new_name });
        if (result.windows.len == self.known_count and result.closed_windows.items.len == 0 and result.name_changes.items.len == 0) return;
        self.known_count = result.windows.len;
        self.thumbnails.show(result.windows, self.active);
        slog.info("{d} client(s):", .{result.windows.len});
        for (result.windows) |window| {
            const monitor_index = monitorIndex(monitor_id.MonitorId.forWindow(window.window));
            slog.info("  '{s}' window {x} pid {d} on monitor {?d}{s}", .{ window.character_name, window.window.toInt(), window.process_id, monitor_index, if (window.window.isMinimized()) " (minimized)" else "" });
        }
    }

    fn reportFindings(self: *Runner) void {
        var findings = self.monitor.drain();
        defer findings.deinit(self.allocator);
        for (findings.system_updates.items) |system_update| slog.info("'{s}' is in {s}{s}", .{ system_update.character_name, system_update.system_name, if (system_update.is_jump) " (jumped)" else "" });
        for (findings.session_starts.items) |start| slog.info("'{s}' logged in at {d}", .{ start.character_name, start.started_at });
        for (findings.notifications.items) |event| slog.info("'{s}': {s}", .{ event.character_name, @tagName(event.notification.notification_type) });
    }

    fn noteActive(self: *Runner) void {
        const active = WindowId.foreground();
        if (active == self.active) return;
        self.active = active;
        self.thumbnails.drawOverlays(active);
        for (self.scout.getWindows()) |window| {
            if (window.window == active) return slog.info("Active client: '{s}'", .{window.character_name});
        }
        slog.info("Active window isn't a client", .{});
    }

    fn cycle(self: *Runner, direction: Cycle) void {
        const windows = self.scout.getWindows();
        if (windows.len == 0) return slog.info("No client to cycle to", .{});
        const foreground = WindowId.foreground();
        var current_index: ?usize = null;
        for (windows, 0..) |window, index| {
            if (window.window == foreground) current_index = index;
        }
        const next_index = switch (direction) {
            .forward => if (current_index) |index| (index + 1) % windows.len else 0,
            .backward => if (current_index) |index| (index + windows.len - 1) % windows.len else windows.len - 1,
        };
        const next = windows[next_index];
        slog.info("Cycling {s} to '{s}'", .{ @tagName(direction), next.character_name });
        window_manager.activate(self.connection, next.window.toInt()) catch |err| slog.err("Failed to activate '{s}': {}", .{ next.character_name, err });
    }
};

var g_runner: ?*Runner = null;

pub fn main(init: std.process.Init) void {
    log.setIo(init.io);
    defer log.deinitFile();
    log.setLevel(.debug);
    log.openDebugConsole();

    mainImpl(init) catch |err| {
        slog.err("Failed to run EVE-Maj Preview: {}", .{err});
        log.flushConsole();
        std.process.exit(1);
    };
}

fn mainImpl(init: std.process.Init) !void {
    const allocator = if (builtin.mode == .debug) init.gpa else std.heap.smp_allocator;

    var connection: Connection = try .open();
    defer connection.close();
    connection_mod.setCurrent(&connection);
    defer connection_mod.setCurrent(null);

    config_mod.setEnvironMap(init.environ_map);
    var chatlog_settings: config_mod.Chatlog = try .fromWire(.{ .enabled = true }, allocator);
    defer wire.deinit(config_mod.Chatlog, &chatlog_settings, allocator);
    slog.info("Reading chatlogs from '{s}' and gamelogs from '{s}'", .{ chatlog_settings.chatlog_dir, chatlog_settings.gamelog_dir });

    logMonitors();

    var loop: EventLoop = try .init();
    defer loop.deinit();
    const mailbox = loop.mailbox();

    var executable_names: std.ArrayList([]const u8) = .empty;
    defer executable_names.deinit(allocator);
    try executable_names.append(allocator, "exefile.exe");
    const filters = [_]WindowFilter{.{ .name = "EVE Online", .executable_names = executable_names }};

    var scout: Scout = .init(allocator);
    defer scout.deinit();
    scout.listenForEvents(onScoutEvent);

    var thumbnails: ThumbnailRow = try .init(allocator, &connection);
    defer thumbnails.deinit();

    const monitor: *chatlog.Monitor = try .create(allocator, init.io, &chatlog_settings, null, null, mailbox);
    defer monitor.destroy();
    try monitor.startWorkerThread();

    var runner: Runner = .{ .allocator = allocator, .connection = &connection, .scout = &scout, .filters = &filters, .thumbnails = &thumbnails, .monitor = monitor };
    g_runner = &runner;
    defer g_runner = null;

    grab_bindings.setAllocator(allocator);
    defer grab_bindings.deinit();
    try grab_bindings.register(mailbox, vk.combineKey(vk.VK_NUMPAD0 + 6, 0), @backingInt(Cycle.forward));
    try grab_bindings.register(mailbox, vk.combineKey(vk.VK_NUMPAD0 + 4, 0), @backingInt(Cycle.backward));

    runner.update(true);
    try events.Timer.tick.start(mailbox, SCAN_INTERVAL_MS);

    slog.info("Watching for EVE clients; Numpad 6 and 4 cycle through them", .{});
    while (true) {
        connection.flush();
        // Xlib may hold events it read along with a reply, so drain even when the socket was quiet.
        _ = try loop.wait(connection.fileDescriptor(), &runner, Runner.deliver);
        connection.drainEvents(onXEvent);
        runner.afterEvents();
    }
}

fn logMonitors() void {
    var rects: [8]win32.RECT = undefined;
    for (monitors.monitorRects(&rects), 0..) |rect, index| slog.info("Monitor {d}: {d},{d} {d}x{d}", .{ index, rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top });
    slog.info("DPI {d}", .{monitors.dpiForMonitor(null)});
}

/// Its place in monitorRects' order, which starts with the primary.
fn monitorIndex(monitor: ?monitor_id.MonitorId) ?usize {
    const rect = (monitor orelse return null).rect() orelse return null;
    var rects: [8]win32.RECT = undefined;
    for (monitors.monitorRects(&rects), 0..) |candidate, index| {
        if (std.meta.eql(candidate, rect)) return index;
    }
    return null;
}

fn onXEvent(event: *const xlib.XEvent) void {
    window_scan.handleEvent(event);
    window_manager.handleEvent(event);
    grab_bindings.handleEvent(event);
    const runner = g_runner orelse return;
    runner.thumbnails.handleEvent(event);
    if (event.type != xlib.PropertyNotify) return;
    if (event.xproperty.window != runner.connection.root or event.xproperty.atom != runner.connection.atoms.net_active_window) return;
    runner.has_focus_changed = true;
}

/// From the scout's window reports, which run while X events are drained.
fn onScoutEvent() void {
    const runner = g_runner orelse return;
    runner.should_update = true;
}
