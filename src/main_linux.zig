//! The Linux build's entry point: loading and starting the App on the X server, and the event loop that drives it.
const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const connection_mod = @import("platform/x11/connection.zig");
const event_loop = @import("platform/linux/event_loop.zig");
const mailbox = @import("platform/mailbox.zig");
const xlib = @import("platform/x11/xlib.zig");
const window_manager = @import("platform/x11/window_manager.zig");
const displays = @import("platform/x11/displays.zig");
const window_scan = @import("platform/x11/window_scan.zig");
const ceiling = @import("platform/x11/ceiling.zig");
const clipboard = @import("platform/x11/clipboard.zig");
const single_instance = @import("platform/x11/single_instance.zig");
const settings_folder = @import("platform/linux/settings_folder.zig");
const session_bus = @import("platform/linux/session_bus.zig");
const http_client = @import("platform/http_client.zig");
const splash = @import("platform/splash.zig");
const panel_window = @import("platform/x11/panel_window.zig");
const region_window = @import("platform/x11/region_window.zig");
const dialog_window = @import("platform/x11/dialog_window.zig");
const foreground_watch = @import("platform/x11/foreground_watch.zig");
const waking_events = @import("control/x11/waking_events.zig");
const app_mod = @import("app.zig");
const arguments = @import("arguments.zig");
const config = @import("config.zig");
const knots_host = @import("dialog/knots/host.zig");
const protocol_run = @import("protocol/run.zig");
const url = @import("protocol/url.zig");
const hotkeys_x11 = @import("hotkeys/x11.zig");
const sound = @import("notifications/sound.zig");
const tts = @import("notifications/tts.zig");
const hooks = @import("hotkeys/hooks.zig");
const events = @import("events.zig");
const lang = @import("lang/lang.zig");
const update = @import("update.zig");
const install = @import("update/install.zig");
const swap = @import("update/swap.zig");
const detached = @import("util/detached.zig");
const log = @import("log.zig");

const App = app_mod.App;
const Bus = session_bus.Bus;
const Connection = connection_mod.Connection;
const Delivery = mailbox.Delivery;
const EventLoop = event_loop.EventLoop;
const slog = log.Scoped("main");

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

/// The configuration window's fds: its own X connection and knots' wake pipe.
const MAX_DIALOG_FDS = 2;
/// The X connection's and the session bus's.
const MAX_OWN_FDS = 2;
/// Far past how long the replaced version takes to exit.
const REPLACED_EXIT_WAIT_MS = 30_000;
const UPDATE_CHECK_WAIT_MS = 3000;
const POLL_INTERVAL_MS = 15;

/// What one turn of the main loop works on; main thread only.
const MainLoop = struct {
    app: *App,
    loop: *EventLoop,
    connection: *Connection,
    /// Null when the session bus couldn't be reached.
    bus: ?*const Bus,

    /// Until a post, a timer, an X event, `timeout_ms` (-1 for none) or one of `extra` is ready, whose `revents` it fills in; then handles what came.
    fn turn(self: *const MainLoop, extra: []std.posix.pollfd, timeout_ms: c_int) !void {
        ceiling.settle(self.connection);
        self.connection.flush();
        var watched: [MAX_OWN_FDS + MAX_DIALOG_FDS]std.posix.pollfd = undefined;
        if (extra.len > MAX_DIALOG_FDS) return error.TooManyWatched;
        watched[0] = .{ .fd = self.connection.fileDescriptor(), .events = std.posix.POLL.IN, .revents = 0 };
        var own_count: usize = 1;
        if (self.bus) |bus| {
            bus.dispatch();
            watched[own_count] = .{ .fd = bus.fd, .events = std.posix.POLL.IN, .revents = 0 };
            own_count += 1;
        }
        @memcpy(watched[own_count..][0..extra.len], extra);
        try self.loop.wait(watched[0 .. own_count + extra.len], timeout_ms, self.app, deliver);
        @memcpy(extra, watched[own_count..][0..extra.len]);
        // Xlib may hold events it read along with a reply, so drain even when the socket was quiet.
        self.connection.drainEvents(onXEvent);
        if (self.bus) |bus| bus.dispatch();
        log.flushConsole();
    }
};

/// Set by SIGINT or SIGTERM, which also interrupt the event loop's wait, so the app tears down rather than dying.
var g_has_exit_signal: std.atomic.Value(bool) = .init(false);

pub fn main(init: std.process.Init) void {
    // First, so it runs after every other defer.
    defer detached.exitIfAnyRunning();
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
    useAppFolder(init.io);
    config.migrateLegacyLayout(init.io);
    // toSlice's result spans several allocations, so it takes an arena.
    var arguments_arena: std.heap.ArenaAllocator = .init(allocator);
    defer arguments_arena.deinit();
    const parsed = arguments.parse(try init.minimal.args.toSlice(arguments_arena.allocator()));

    var connection: Connection = try .open();
    defer connection.close();
    switch (try claimSingleInstance(init.io, &connection, parsed.is_after_update)) {
        .claimed => {},
        .running => |window| return forwardToRunningInstance(&connection, window, parsed.protocol_url),
    }
    defer single_instance.release(&connection);
    swap.sweepLeftovers(init.io);
    if (parsed.protocol_url) |protocol_url| {
        slog.err("Failed to forward '{s}': no running instance", .{protocol_url});
        return error.MissingInstance;
    }
    if (parsed.invalid) |invalid| {
        switch (invalid) {
            .missing_profile_name => slog.err("Failed to parse arguments: --profile needs a profile name", .{}),
            .unknown => |argument| slog.err("Failed to parse arguments: unknown argument '{s}'", .{argument}),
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

    // Before App, whose tray icon serves its menu on it; open logs its own failure.
    var bus: ?Bus = Bus.open() catch null;
    defer if (bus) |*open_bus| open_bus.close();
    session_bus.setCurrent(if (bus) |*open_bus| open_bus else null);
    defer session_bus.setCurrent(null);

    hooks.setAllocator(allocator);
    defer hooks.deinit();
    // Before App, whose panels start timers through it.
    panel_window.setMailbox(loop.mailbox());
    defer panel_window.setMailbox(null);

    // Before App, whose alerts they play.
    defer sound.shutdown();
    defer tts.shutdown();

    var app: App = .init(allocator, init.io, {}, loop.mailbox(), try app_mod.loadFromDisk(allocator, init.io, parsed.profile));
    // Registered before app.deinit, so callbacks lose the app only once it's torn down.
    app_mod.g_app = &app;
    defer app_mod.g_app = null;
    defer app.deinit();
    app.dialog = knots_host.init(app.dialogContext(), app_mod.DIALOG_HOST);
    defer knots_host.deinit();
    lang.init(allocator, app.global_settings.language);
    defer lang.deinit();
    defer update.g_update_status.deinit(init.io);
    // Before anything starts a thread, so it runs before the deinits of the state they use, even on a failed startup.
    defer app.waitForBackgroundThreads();

    var main_loop: MainLoop = .{ .app = &app, .loop = &loop, .connection = &connection, .bus = if (bus) |*open_bus| open_bus else null };
    // The configuration window's own wait runs the loop, so the app keeps going while it's open.
    dialog_window.setLoopWait(.{ .context = &main_loop, .wait = waitForDialog });
    defer dialog_window.setLoopWait(null);

    if (updateBeforeStart(allocator, init.io, loop.mailbox(), &app.global_settings, parsed.is_after_update)) return;
    try app.start({});
    listenForExitSignals();

    const is_first_run = app.global_settings.isFirstRun();
    if (is_first_run) slog.info("First run, opening the configuration window", .{});
    if (parsed.should_open_config or is_first_run) knots_host.open();

    while (!loop.has_quit_request and !g_has_exit_signal.load(.acquire)) try main_loop.turn(&.{}, -1);
}

/// `is_after_update`: the running instance is the one this copy replaced, so this waits for it to exit instead.
fn claimSingleInstance(io: std.Io, connection: *const Connection, is_after_update: bool) !single_instance.Claim {
    var claim = try single_instance.claim(connection);
    if (claim == .claimed or !is_after_update) return claim;
    slog.info("Waiting for the replaced version to exit", .{});
    var waited_ms: u32 = 0;
    while (claim == .running) : (waited_ms += POLL_INTERVAL_MS) {
        if (waited_ms >= REPLACED_EXIT_WAIT_MS) {
            slog.err("Failed to start after an update: the replaced version is still running", .{});
            return error.AlreadyRunning;
        }
        try std.Io.sleep(io, .fromMilliseconds(POLL_INTERVAL_MS), .awake);
        claim = try single_instance.claim(connection);
    }
    return claim;
}

/// Before the App starts: true once a newer release has taken over, so this copy exits.
fn updateBeforeStart(allocator: std.mem.Allocator, io: std.Io, app_mailbox: mailbox.Mailbox, settings: *config.Global, is_after_update: bool) bool {
    if (settings.disable_update_checks) {
        slog.info("Update checks are disabled", .{});
        return false;
    }
    detached.spawn(update.checkForUpdatesBackground, .{ allocator, io, settings.update_channel == .dev }) catch |err| {
        slog.warn("Failed to start update check thread: {}", .{err});
        return false;
    };
    // A release that still reads as newer once installed would otherwise restart the app over and over.
    if (is_after_update or !settings.auto_update) return false;
    return installFoundUpdate(allocator, io, app_mailbox, settings);
}

/// True once a found release has taken over.
fn installFoundUpdate(allocator: std.mem.Allocator, io: std.Io, app_mailbox: mailbox.Mailbox, settings: *config.Global) bool {
    if (!waitUntil(io, isUpdateCheckFinished, UPDATE_CHECK_WAIT_MS)) {
        slog.info("Starting before the update check finished; Update Now offers what it finds", .{});
        return false;
    }
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const found = update.g_update_status.cloneFound(io, arena.allocator()) orelse return false;
    // Still offered after restarting into it, so installing again would repeat at every start.
    if (std.mem.eql(u8, found.version, settings.last_auto_update_version)) {
        slog.warn("Failed to update to '{s}' at startup: v{s} is still running after it was installed, so only Update Now offers it", .{ found.version, build_options.version });
        return false;
    }
    slog.info("Installing {s} before starting", .{found.version});
    // Left up as this copy exits, since the new one shows none.
    splash.show();
    // HTTP timeouts bound the download, so the wait needs no limit of its own; its progress posts wait in the mailbox.
    if (knots_host.installAtStartup(app_mailbox, found, install.detectKind())) _ = waitUntil(io, showInstallProgress, null);
    if (!knots_host.hasHandedOver()) {
        splash.close();
        return false;
    }
    // Saved before this copy lets go of the instance selection, which the new copy waits on before reading settings.
    settings.saveLastAutoUpdateVersion(io, found.version) catch |err| {
        slog.warn("Failed to record '{s}' as installed, so if it didn't take it installs again next start: {}", .{ found.version, err });
    };
    return true;
}

/// False if `timeout_ms` passed first.
fn waitUntil(io: std.Io, is_done: *const fn () bool, timeout_ms: ?u32) bool {
    var waited_ms: u32 = 0;
    while (!is_done()) : (waited_ms +|= POLL_INTERVAL_MS) {
        if (timeout_ms) |limit| if (waited_ms >= limit) return false;
        std.Io.sleep(io, .fromMilliseconds(POLL_INTERVAL_MS), .awake) catch |err| {
            slog.warn("Failed to wait for the update: {}", .{err});
            return false;
        };
    }
    return true;
}

fn isUpdateCheckFinished() bool {
    return update.g_update_status.checks_finished.load(.acquire) > 0;
}

/// Colours the splash in as the install gets further; true once the install stops or hands over.
fn showInstallProgress() bool {
    splash.showProgress(knots_host.installDoneFraction());
    return knots_host.hasHandedOver() or !knots_host.isInstalling();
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
    app.wake();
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

/// Makes the settings folder the working directory, moving in what earlier builds kept beside the executable; beside it is the fallback.
fn useAppFolder(io: std.Io) void {
    var executable_dir = openExecutableDir(io);
    defer if (executable_dir) |*dir| dir.close(io);
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    // Each failure is logged after the working directory changes, so the log opens in the folder used.
    const found_path = settings_folder.folderPath(&path_buffer, config.environmentVariable("XDG_CONFIG_HOME"), config.environmentVariable("HOME")) catch |err| {
        useDir(io, executable_dir);
        slog.err("Failed to build the settings folder's path, so settings stay beside the app: {}", .{err});
        return;
    };
    const app_path = found_path orelse {
        useDir(io, executable_dir);
        slog.err("Failed to find the settings folder: neither XDG_CONFIG_HOME nor HOME is an absolute path, so settings stay beside the app", .{});
        return;
    };
    var app_dir = std.Io.Dir.cwd().createDirPathOpen(io, app_path, .{}) catch |err| {
        useDir(io, executable_dir);
        slog.err("Failed to create the settings folder '{s}', so settings stay beside the app: {}", .{ app_path, err });
        return;
    };
    defer app_dir.close(io);

    const folder_move: config.FolderMove = if (executable_dir) |old_dir| config.moveAppFolders(io, old_dir, app_dir) else .none;
    useDir(io, if (folder_move == .failed) executable_dir else app_dir);
    switch (folder_move) {
        .none => {},
        .moved => slog.info("Moved the settings from beside the app into '{s}'", .{app_path}),
        .failed => |err| slog.err("Failed to move the settings into '{s}', so they stay beside the app: {}", .{ app_path, err }),
        .partly_moved => |partly| slog.err("Failed to move '{s}' into '{s}' with the settings, so it stays beside the app: {}", .{ partly.folder, app_path, partly.err }),
    }
}

/// Null, having logged why, if it can't be found.
fn openExecutableDir(io: std.Io) ?std.Io.Dir {
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = std.process.executableDirPath(io, &buffer) catch |err| {
        slog.warn("Failed to resolve the executable directory: {}", .{err});
        return null;
    };
    return std.Io.Dir.cwd().openDir(io, buffer[0..length], .{}) catch |err| {
        slog.warn("Failed to open the executable directory '{s}': {}", .{ buffer[0..length], err });
        return null;
    };
}

fn useDir(io: std.Io, dir: ?std.Io.Dir) void {
    const target = dir orelse return;
    std.process.setCurrentDir(io, target) catch |err| {
        slog.err("Failed to change the working directory, so settings load from where the app was started: {}", .{err});
    };
}

fn deliver(app: *App, delivery: Delivery) void {
    if (delivery == .posted) app.wake();
    if (panel_window.handleTimer(delivery)) return;
    if (dialog_window.handleTimer(delivery)) return;
    if (events.AppEvent.fromDelivery(delivery)) |event| app.handleEvent(event);
}

fn onXEvent(event: *const xlib.XEvent) void {
    if (ceiling.handleEvent(event)) return;
    if (clipboard.handleEvent(event)) return;
    if (single_instance.handleEvent(event, runForwardedCommand)) return;
    window_scan.handleEvent(event);
    window_manager.handleEvent(event);
    displays.handleEvent(event);
    hotkeys_x11.handleEvent(event);
    const app = app_mod.g_app orelse return;
    if (waking_events.isPointerMove(event.type)) {
        app.wakeForPointerMove(.fromInt(event.xany.window));
    } else if (waking_events.isWaking(event.type)) {
        app.wake();
    }
    if (app.rebuilt.thumbnail_set) |thumbnail_set| thumbnail_set.handleNativeEvent(event);
    panel_window.handleXEvent(event);
    region_window.handleXEvent(event);
    if (app.tray_icon) |*icon| icon.impl.handleXEvent(event, app);
    foreground_watch.handleXEvent(event);
}
