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
const ceiling = @import("platform/x11/ceiling.zig");
const clipboard = @import("platform/x11/clipboard.zig");
const single_instance = @import("platform/x11/single_instance.zig");
const http_client = @import("platform/http_client.zig");
const panel_window = @import("platform/panel_window.zig");
const region_window = @import("platform/region_window.zig");
const dialog_window = @import("platform/dialog_window.zig");
const app_mod = @import("app.zig");
const arguments = @import("arguments.zig");
const config = @import("config.zig");
const character_ids_mod = @import("chatlog/character_ids.zig");
const focus = @import("control/focus.zig");
const knots_host = @import("dialog/knots/host.zig");
const protocol_run = @import("protocol/run.zig");
const url = @import("protocol/url.zig");
const thumbnail_input = @import("control/thumbnail_input.zig");
const grab_bindings = @import("hotkeys/grab_bindings.zig");
const sound = @import("notifications/sound.zig");
const tts = @import("notifications/tts.zig");
const hooks = @import("hotkeys/hooks.zig");
const events = @import("events.zig");
const lang = @import("lang/lang.zig");
const update = @import("update.zig");
const log = @import("log.zig");

const App = app_mod.App;
const CharacterIds = character_ids_mod.CharacterIds;
const Connection = connection_mod.Connection;
const Delivery = mailbox.Delivery;
const EventLoop = event_loop.EventLoop;
const slog = log.Scoped("main");

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

/// The configuration window's fds: its own X connection and knots' wake pipe.
const MAX_DIALOG_FDS = 2;

/// What one turn of the main loop works on; main thread only.
const MainLoop = struct {
    app: *App,
    loop: *EventLoop,
    connection: *Connection,

    /// Until a post, a timer, an X event, `timeout_ms` (-1 for none) or one of `extra` is ready, whose `revents` it fills in; then handles what came.
    fn turn(self: *const MainLoop, extra: []std.posix.pollfd, timeout_ms: c_int) !void {
        ceiling.settle(self.connection);
        self.connection.flush();
        var watched: [1 + MAX_DIALOG_FDS]std.posix.pollfd = undefined;
        if (extra.len > MAX_DIALOG_FDS) return error.TooManyWatched;
        watched[0] = .{ .fd = self.connection.fileDescriptor(), .events = std.posix.POLL.IN, .revents = 0 };
        @memcpy(watched[1..][0..extra.len], extra);
        try self.loop.wait(watched[0 .. 1 + extra.len], timeout_ms, self.app, deliver);
        @memcpy(extra, watched[1..][0..extra.len]);
        // Xlib may hold events it read along with a reply, so drain even when the socket was quiet.
        self.connection.drainEvents(onXEvent);
        log.flushConsole();
    }
};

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
    // toSlice's result spans several allocations, so it takes an arena.
    var args_arena: std.heap.ArenaAllocator = .init(allocator);
    defer args_arena.deinit();
    const parsed = arguments.parse(try init.minimal.args.toSlice(args_arena.allocator()));

    var connection: Connection = try .open();
    defer connection.close();
    switch (try single_instance.claim(&connection)) {
        .claimed => {},
        .running => |window| return forwardToRunningInstance(&connection, window, parsed.protocol_url),
    }
    defer single_instance.release(&connection);
    if (parsed.protocol_url) |protocol_url| {
        slog.err("Failed to forward '{s}': no running instance", .{protocol_url});
        return error.MissingInstance;
    }
    if (parsed.invalid) |invalid| {
        switch (invalid) {
            .missing_profile_name => slog.err("Failed to parse arguments: --profile needs a profile name", .{}),
            .unknown => |arg| slog.err("Failed to parse arguments: unknown argument '{s}'", .{arg}),
        }
        return error.InvalidArguments;
    }

    slog.info("EVE-Maj Preview v{s} for Linux", .{build_options.version});

    http_client.startProcess();

    connection_mod.setCurrent(&connection);
    defer connection_mod.setCurrent(null);
    clipboard.start(&connection, allocator);
    defer clipboard.stop(&connection);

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

    var app: App = .init(allocator, init.io, {}, try loadFromDisk(allocator, init.io, parsed.profile));
    // Registered before app.deinit, so callbacks lose the app only once it's torn down.
    app_mod.g_app = &app;
    defer app_mod.g_app = null;
    defer app.deinit();
    app.dialog = knots_host.init(app.dialogContext(), app_mod.DIALOG_HOST);
    defer knots_host.deinit();
    lang.init(allocator, app.global_settings.language);
    defer lang.deinit();
    defer update.g_update_status.deinit(init.io);

    var main_loop: MainLoop = .{ .app = &app, .loop = &loop, .connection = &connection };
    // The configuration window's own wait runs the loop, so the app keeps going while it's open.
    dialog_window.setLoopWait(.{ .context = &main_loop, .wait = waitForDialog });
    defer dialog_window.setLoopWait(null);

    try app.start(loop.mailbox(), null);
    listenForExitSignals();

    const is_first_run = app.global_settings.isFirstRun();
    if (is_first_run) slog.info("First run, opening the configuration window", .{});
    if (parsed.should_open_config or is_first_run) knots_host.open();

    while (!app.has_exit_request and !g_has_exit_signal.load(.acquire)) try main_loop.turn(&.{}, -1);
}

/// knots' wait while the configuration window is open; an exit signal closes the window, so the app can end.
fn waitForDialog(context: *anyopaque, fds: []std.posix.pollfd, timeout_ms: i32) void {
    const main_loop: *const MainLoop = @ptrCast(@alignCast(context));
    if (g_has_exit_signal.load(.acquire)) app_mod.requestExit();
    main_loop.turn(fds, timeout_ms) catch |err| slog.warn("Failed to run the main loop under the configuration window: {}", .{err});
}

/// A protocol URL runs in the instance; a plain launch opens its configuration window, as on Windows.
fn forwardToRunningInstance(connection: *const Connection, window: xlib.Window, protocol_url: ?[]const u8) !void {
    const text = protocol_url orelse url.OPEN_CONFIG_URL;
    single_instance.send(connection, window, text) catch |err| {
        slog.err("Failed to forward '{s}' to the running instance: {}", .{ text, err });
        return err;
    };
    slog.info("Forwarded '{s}' to the running instance", .{text});
}

/// Commands later launches left for this instance.
fn runForwardedCommand(text: []const u8) void {
    const app = app_mod.g_app orelse return;
    protocol_run.handleText(app, text);
}

fn listenForExitSignals() void {
    const action: std.posix.Sigaction = .{ .handler = .{ .handler = onExitSignal }, .mask = std.posix.sigemptyset(), .flags = 0 };
    std.posix.sigaction(.INT, &action, null);
    std.posix.sigaction(.TERM, &action, null);
}

fn onExitSignal(_: std.posix.SIG) callconv(.c) void {
    g_has_exit_signal.store(true, .release);
}

/// `profile_arg`: the --profile argument; without one, the last used profile loads.
fn loadFromDisk(allocator: std.mem.Allocator, io: std.Io, profile_arg: ?[]const u8) !app_mod.Loaded {
    var global_settings: config.Global = try .load(allocator, io);
    errdefer global_settings.deinit();
    // First, so everything after it logs at the chosen level.
    app_mod.applyGlobalSettings(&global_settings);
    global_settings.finishLoading(io);
    global_settings.logSettings();
    var character_ids: CharacterIds = .load(allocator, io);
    errdefer character_ids.deinit();

    const last_used = global_settings.last_used_profile;
    const profile_name = profile_arg orelse if (last_used.len > 0) last_used else config.DEFAULT_PROFILE;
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
    if (dialog_window.handleTimer(delivery)) return;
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
        .knots_command => |command| knots_host.onCommand(command),
        // The key recorder's hook is Windows' alone.
        .key_captured => {},
    }
}

fn onXEvent(event: *const xlib.XEvent) void {
    if (ceiling.handleEvent(event)) return;
    if (clipboard.handleEvent(event)) return;
    if (single_instance.handleEvent(event, runForwardedCommand)) return;
    window_scan.handleEvent(event);
    window_manager.handleEvent(event);
    grab_bindings.handleEvent(event);
    const app = app_mod.g_app orelse return;
    if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.handleXEvent(event, thumbnail_input.handleEvent);
    panel_window.handleXEvent(event);
    region_window.handleXEvent(event);
    if (app.tray_icon) |*icon| icon.handleXEvent(event, app);
    if (event.type == xlib.PropertyNotify) {
        const connection = connection_mod.current() orelse return;
        if (event.xproperty.window == connection.root and event.xproperty.atom == connection.atoms.net_active_window) focus.onForegroundChanged(app);
    }
}
