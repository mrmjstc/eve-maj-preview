//! The Linux build's entry point: loading and starting the App on the X server, and the event loop that drives it.
const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const connection_mod = @import("platform/x11/connection.zig");
const event_loop = @import("platform/event_loop.zig");
const mailbox = @import("platform/mailbox.zig");
const xlib = @import("platform/x11/xlib.zig");
const window_manager = @import("platform/x11/window_manager.zig");
const window_scan = @import("platform/x11/window_scan.zig");
const http_client = @import("platform/http_client.zig");
const panel_window = @import("platform/panel_window.zig");
const app_mod = @import("app.zig");
const config = @import("config.zig");
const character_ids_mod = @import("chatlog/character_ids.zig");
const focus = @import("control/focus.zig");
const thumbnail_input = @import("control/thumbnail_input.zig");
const grab_bindings = @import("hotkeys/grab_bindings.zig");
const sound = @import("notifications/sound.zig");
const tts = @import("notifications/tts.zig");
const hooks = @import("hotkeys/hooks.zig");
const events = @import("events.zig");
const log = @import("log.zig");

const App = app_mod.App;
const CharacterIds = character_ids_mod.CharacterIds;
const Connection = connection_mod.Connection;
const Delivery = mailbox.Delivery;
const EventLoop = event_loop.EventLoop;
const slog = log.Scoped("main");

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

/// Set by SIGINT or SIGTERM, which also interrupt the event loop's wait, so the app tears down rather than dying.
var g_has_exit_signal: std.atomic.Value(bool) = .init(false);

pub fn main(init: std.process.Init) void {
    log.setIo(init.io);
    defer log.deinitFile();

    mainImpl(init) catch |err| {
        slog.err("Failed to run EVE-Maj Preview: {}", .{err});
        log.flushConsole();
        std.process.exit(1);
    };
}

fn mainImpl(init: std.process.Init) !void {
    // Release builds swap the leak-checking default for one that reuses freed memory, so a long session doesn't creep up.
    const allocator = if (builtin.mode == .debug) init.gpa else std.heap.smp_allocator;
    sound.setup(init.io, allocator);
    tts.setup(init.io, allocator);
    config.setEnvironMap(init.environ_map);
    setCwdToExecutableDir(init.io);
    config.migrateLegacyLayout(init.io);
    slog.info("EVE-Maj Preview v{s} for Linux", .{build_options.version});

    http_client.startProcess();

    var connection: Connection = try .open();
    defer connection.close();
    connection_mod.setCurrent(&connection);
    defer connection_mod.setCurrent(null);

    var loop: EventLoop = try .init();
    defer loop.deinit();

    hooks.setAllocator(allocator);
    defer hooks.deinit();
    // Before App, whose panels start timers through it.
    panel_window.setMailbox(loop.mailbox());
    defer panel_window.setMailbox(null);

    // Before App, whose alerts they play.
    defer sound.shutdown();
    defer tts.shutdown();

    var app: App = .init(allocator, init.io, {}, try loadFromDisk(allocator, init.io));
    // Registered before app.deinit, so callbacks lose the app only once it's torn down.
    app_mod.g_app = &app;
    defer app_mod.g_app = null;
    defer app.deinit();

    try app.start(loop.mailbox(), null);
    listenForExitSignals();

    while (!app.has_exit_request and !g_has_exit_signal.load(.acquire)) {
        connection.flush();
        // Xlib may hold events it read along with a reply, so drain even when the socket was quiet.
        _ = try loop.wait(connection.fileDescriptor(), &app, deliver);
        connection.drainEvents(onXEvent);
        log.flushConsole();
    }
}

fn listenForExitSignals() void {
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = onExitSignal }, .mask = std.posix.sigemptyset(), .flags = 0 };
    std.posix.sigaction(.INT, &action, null);
    std.posix.sigaction(.TERM, &action, null);
}

fn onExitSignal(_: std.posix.SIG) callconv(.c) void {
    g_has_exit_signal.store(true, .release);
}

/// Without a --profile argument yet, the last used profile loads.
fn loadFromDisk(allocator: std.mem.Allocator, io: std.Io) !app_mod.Loaded {
    var global_settings: config.Global = try .load(allocator, io);
    errdefer global_settings.deinit();
    // First, so everything after it logs at the chosen level.
    app_mod.applyGlobalSettings(&global_settings);
    global_settings.finishLoading(io);
    global_settings.logSettings();
    var character_ids: CharacterIds = .load(allocator, io);
    errdefer character_ids.deinit();

    const last_used = global_settings.last_used_profile;
    const profile_name = if (last_used.len > 0) last_used else config.DEFAULT_PROFILE;
    const store: config.ProfileStore = try .init(try config.loadProfile(allocator, io, profile_name), io);
    return .{ .global_settings = global_settings, .character_ids = character_ids, .store = store };
}

/// The app keeps its settings beside the executable, wherever it was started from.
fn setCwdToExecutableDir(io: std.Io) void {
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = std.process.executableDirPath(io, &buffer) catch |err| {
        slog.warn("Failed to resolve the executable directory: {}", .{err});
        return;
    };
    var executable_dir = std.Io.Dir.cwd().openDir(io, buffer[0..length], .{}) catch |err| {
        slog.warn("Failed to open the executable directory '{s}': {}", .{ buffer[0..length], err });
        return;
    };
    defer executable_dir.close(io);
    std.process.setCurrentDir(io, executable_dir) catch |err| {
        slog.warn("Failed to set the working directory to '{s}': {}", .{ buffer[0..length], err });
    };
}

fn deliver(app: *App, delivery: Delivery) void {
    if (panel_window.handleTimer(delivery)) return;
    const event = events.AppEvent.fromDelivery(delivery) orelse return;
    switch (event) {
        .switch_profile => app.runPendingProfileSwitch(),
        .ore_prices_fetched => app.applyFetchedOrePrices(),
        .chatlog_findings => app.showChatlogFindings(),
        .timer => |timer| switch (timer) {
            .tick => app.tick(),
            .hide_debounce => focus.onHideTimer(app),
        },
        .hotkey => |press| if (app.rebuilt.hotkey_manager) |manager| app.runHotkeyOutcome(manager.handleHotkeyPress(press, &app.commands(), app.rebuilt.thumbnail_set)),
        .hotkeys_state_changed => if (app.rebuilt.hotkey_manager) |manager| app.notifier().notifyAll(.{
            .notification_type = .hotkey_suspend,
            .state = if (manager.areHotkeysSuspended()) .suspended else .resumed,
        }),
        // The configuration window and the key recorder don't run on Linux yet.
        .knots_command, .key_captured => {},
    }
}

fn onXEvent(event: *const xlib.XEvent) void {
    window_scan.handleEvent(event);
    window_manager.handleEvent(event);
    grab_bindings.handleEvent(event);
    const app = app_mod.g_app orelse return;
    if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.handleXEvent(event, thumbnail_input.handleEvent);
    panel_window.handleXEvent(event);
    if (app.tray_icon) |*icon| icon.handleXEvent(event, app);
    if (event.type == xlib.PropertyNotify) {
        const connection = connection_mod.current() orelse return;
        if (event.xproperty.window == connection.root and event.xproperty.atom == connection.atoms.net_active_window) focus.onForegroundChanged(app);
    }
}
