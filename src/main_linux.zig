//! The Linux build's entry point, which so far finds the EVE clients on the X server and logs them as they come, go, change character and take focus.
const std = @import("std");
const builtin = @import("builtin");
const connection_mod = @import("platform/x11/connection.zig");
const event_loop = @import("platform/event_loop.zig");
const mailbox = @import("platform/mailbox.zig");
const window_id = @import("platform/window_id.zig");
const xlib = @import("platform/x11/xlib.zig");
const window_manager = @import("platform/x11/window_manager.zig");
const window_scan = @import("platform/x11/window_scan.zig");
const config_mod = @import("config.zig");
const scout_mod = @import("clients/scout.zig");
const log = @import("log.zig");

const Connection = connection_mod.Connection;
const Delivery = mailbox.Delivery;
const EventLoop = event_loop.EventLoop;
const Scout = scout_mod.Scout;
const WindowFilter = config_mod.WindowFilter;
const WindowId = window_id.WindowId;
const slog = log.Scoped("main");

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

const SCAN_TIMER_ID = 1;
const SCAN_INTERVAL_MS = 1000;
/// Posted by the scout when a window event needs the next update to run now rather than at the scan.
const SCOUT_EVENT_KIND = 1;
/// Posted when the window manager's active window changes.
const FOCUS_EVENT_KIND = 2;

const Runner = struct {
    allocator: std.mem.Allocator,
    scout: *Scout,
    filters: []const WindowFilter,
    known_count: usize = 0,
    active: ?WindowId = null,

    fn deliver(self: *Runner, delivery: Delivery) void {
        switch (delivery) {
            .timer => |id| if (id == SCAN_TIMER_ID) self.update(true),
            .posted => |posted| switch (posted.kind) {
                SCOUT_EVENT_KIND => self.update(false),
                FOCUS_EVENT_KIND => self.noteActive(),
                else => {},
            },
        }
        log.flushConsole();
        log.flush();
    }

    fn update(self: *Runner, should_scan: bool) void {
        var result = self.scout.update(should_scan, self.filters);
        defer result.deinit(self.allocator);
        for (result.closed_windows.items) |closed| slog.info("Client closed: '{s}'", .{closed.character_name});
        for (result.name_changes.items) |change| slog.info("Client renamed: '{s}' -> '{s}'", .{ change.old_name, change.new_name });
        if (result.windows.len == self.known_count) return;
        self.known_count = result.windows.len;
        slog.info("{d} client(s):", .{result.windows.len});
        for (result.windows) |window| slog.info("  '{s}' window {x} pid {d}{s}", .{ window.character_name, window.window.toInt(), window.process_id, if (window.window.isMinimized()) " (minimized)" else "" });
    }

    fn noteActive(self: *Runner) void {
        const active = WindowId.foreground();
        if (active == self.active) return;
        self.active = active;
        for (self.scout.getWindows()) |window| {
            if (window.window == active) return slog.info("Active client: '{s}'", .{window.character_name});
        }
        slog.info("Active window isn't a client", .{});
    }
};

var g_mailbox: ?event_loop.Mailbox = null;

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

    var loop: EventLoop = try .init();
    defer loop.deinit();
    g_mailbox = loop.mailbox();
    defer g_mailbox = null;

    var executable_names: std.ArrayList([]const u8) = .empty;
    defer executable_names.deinit(allocator);
    try executable_names.append(allocator, "exefile.exe");
    const filters = [_]WindowFilter{.{ .name = "EVE Online", .executable_names = executable_names }};

    var scout: Scout = .init(allocator);
    defer scout.deinit();
    scout.listenForEvents(onScoutEvent);

    var runner: Runner = .{ .allocator = allocator, .scout = &scout, .filters = &filters };
    runner.update(true);
    try loop.mailbox().startTimer(SCAN_TIMER_ID, SCAN_INTERVAL_MS);

    slog.info("Watching for EVE clients", .{});
    while (true) {
        connection.flush();
        // Xlib may hold events it read along with a reply, so drain even when the socket was quiet.
        _ = try loop.wait(connection.fileDescriptor(), &runner, Runner.deliver);
        connection.drainEvents(onXEvent);
    }
}

fn onXEvent(event: *const xlib.XEvent) void {
    window_scan.handleEvent(event);
    window_manager.handleEvent(event);
    if (event.type != xlib.PropertyNotify) return;
    const connection = connection_mod.current() orelse return;
    if (event.xproperty.window != connection.root or event.xproperty.atom != connection.atoms.net_active_window) return;
    const current_mailbox = g_mailbox orelse return;
    current_mailbox.post(FOCUS_EVENT_KIND, 0) catch |err| slog.warn("Failed to wake the main loop for a focus change: {}", .{err});
}

fn onScoutEvent() void {
    const current_mailbox = g_mailbox orelse return;
    current_mailbox.post(SCOUT_EVENT_KIND, 0) catch |err| slog.warn("Failed to wake the main loop for a window event, so it's seen at the next scan: {}", .{err});
}
