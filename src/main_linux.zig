//! The Linux build's entry point, which so far shows the EVE clients on the X server as a row of live thumbnails, logs their changes, and cycles through them on Numpad 4 and 6.
const std = @import("std");
const builtin = @import("builtin");
const connection_mod = @import("platform/x11/connection.zig");
const event_loop = @import("platform/event_loop.zig");
const live_preview = @import("platform/live_preview.zig");
const mailbox_mod = @import("platform/mailbox.zig");
const vk = @import("platform/virtual_keys.zig");
const window_id = @import("platform/window_id.zig");
const xlib = @import("platform/x11/xlib.zig");
const popup_window = @import("platform/x11/popup_window.zig");
const window_manager = @import("platform/x11/window_manager.zig");
const window_scan = @import("platform/x11/window_scan.zig");
const config_mod = @import("config.zig");
const events = @import("events.zig");
const grab_bindings = @import("hotkeys/grab_bindings.zig");
const scout_mod = @import("clients/scout.zig");
const log = @import("log.zig");

const AppEvent = events.AppEvent;
const Connection = connection_mod.Connection;
const Delivery = mailbox_mod.Delivery;
const EventLoop = event_loop.EventLoop;
const LivePreview = live_preview.LivePreview;
const Scout = scout_mod.Scout;
const WindowFilter = config_mod.WindowFilter;
const WindowId = window_id.WindowId;
const slog = log.Scoped("main");

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

const SCAN_INTERVAL_MS = 1000;
const THUMBNAIL_SIZE: live_preview.Size = .{ .width = 384, .height = 216 };
/// Between thumbnails, and between the first and the screen's corner.
const THUMBNAIL_GAP = 8;

const Cycle = enum(c_int) {
    forward = 1,
    backward = 2,
};

const Thumbnail = struct {
    source: WindowId,
    window: xlib.Window,
    /// Null when the client couldn't be shown, leaving the window black.
    preview: ?LivePreview,
};

const Runner = struct {
    allocator: std.mem.Allocator,
    connection: *const Connection,
    scout: *Scout,
    filters: []const WindowFilter,
    known_count: usize = 0,
    active: ?WindowId = null,
    thumbnails: std.ArrayList(Thumbnail) = .empty,
    /// Set by X events while they're drained, and acted on once they all are.
    should_update: bool = false,
    has_focus_changed: bool = false,

    fn deliver(self: *Runner, delivery: Delivery) void {
        const event = AppEvent.fromDelivery(delivery) orelse return;
        switch (event) {
            .timer => |timer| if (timer == .tick) self.update(true),
            .hotkey => |press| if (!press.is_repeat) self.cycle(std.enums.fromInt(Cycle, press.id) orelse return),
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

    fn deinit(self: *Runner) void {
        self.clearThumbnails();
        self.thumbnails.deinit(self.allocator);
    }

    fn update(self: *Runner, should_scan: bool) void {
        var result = self.scout.update(should_scan, self.filters);
        defer result.deinit(self.allocator);
        for (result.closed_windows.items) |closed| slog.info("Client closed: '{s}'", .{closed.character_name});
        for (result.name_changes.items) |change| slog.info("Client renamed: '{s}' -> '{s}'", .{ change.old_name, change.new_name });
        if (result.windows.len == self.known_count and result.closed_windows.items.len == 0) return;
        self.known_count = result.windows.len;
        self.showThumbnails(result.windows);
        slog.info("{d} client(s):", .{result.windows.len});
        for (result.windows) |window| slog.info("  '{s}' window {x} pid {d}{s}", .{ window.character_name, window.window.toInt(), window.process_id, if (window.window.isMinimized()) " (minimized)" else "" });
    }

    /// Rebuilt whole, which is fine while clients come and go a few times a session.
    fn showThumbnails(self: *Runner, windows: []const scout_mod.EveWindow) void {
        self.clearThumbnails();
        for (windows, 0..) |client, index| {
            const left: i32 = @intCast(THUMBNAIL_GAP + index * (THUMBNAIL_SIZE.width + THUMBNAIL_GAP));
            const window = popup_window.create(self.connection, .{ .x = left, .y = THUMBNAIL_GAP }, THUMBNAIL_SIZE, "EVE-Maj Preview thumbnail") catch |err| {
                slog.err("Failed to create the thumbnail for '{s}': {}", .{ client.character_name, err });
                continue;
            };
            const preview = LivePreview.start(window, client.window, THUMBNAIL_SIZE) catch |err| blk: {
                slog.warn("Failed to show '{s}' in its thumbnail: {}", .{ client.character_name, err });
                break :blk null;
            };
            self.thumbnails.append(self.allocator, .{ .source = client.window, .window = window, .preview = preview }) catch |err| {
                slog.err("Failed to keep the thumbnail for '{s}': {}", .{ client.character_name, err });
                if (preview) |shown| shown.stop();
                popup_window.destroy(self.connection, window);
            };
        }
    }

    fn clearThumbnails(self: *Runner) void {
        for (self.thumbnails.items) |thumbnail| {
            if (thumbnail.preview) |preview| preview.stop();
            popup_window.destroy(self.connection, thumbnail.window);
        }
        self.thumbnails.clearRetainingCapacity();
    }

    fn handleThumbnailEvent(self: *const Runner, event: *const xlib.XEvent) void {
        for (self.thumbnails.items) |*thumbnail| {
            if (thumbnail.preview) |*preview| preview.handleEvent(event);
            if (event.xany.window != thumbnail.window) continue;
            switch (event.type) {
                xlib.Expose => if (thumbnail.preview) |*preview| preview.draw(self.connection),
                xlib.ButtonPress => window_manager.activate(self.connection, thumbnail.source.toInt()) catch |err| slog.err("Failed to activate the client of window {x}: {}", .{ thumbnail.source.toInt(), err }),
                else => {},
            }
        }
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

    var runner: Runner = .{ .allocator = allocator, .connection = &connection, .scout = &scout, .filters = &filters };
    defer runner.deinit();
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

fn onXEvent(event: *const xlib.XEvent) void {
    window_scan.handleEvent(event);
    window_manager.handleEvent(event);
    grab_bindings.handleEvent(event);
    const runner = g_runner orelse return;
    runner.handleThumbnailEvent(event);
    if (event.type != xlib.PropertyNotify) return;
    if (event.xproperty.window != runner.connection.root or event.xproperty.atom != runner.connection.atoms.net_active_window) return;
    runner.has_focus_changed = true;
}

/// From the scout's window reports, which run while X events are drained.
fn onScoutEvent() void {
    const runner = g_runner orelse return;
    runner.should_update = true;
}
