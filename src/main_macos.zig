//! The macOS build's entry point: loading and starting the App on AppKit, and the run loop that drives it.
const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const native = @import("platform/macos/native.zig");
const mailbox_macos = @import("platform/macos/mailbox.zig");
const window_input = @import("platform/macos/window_input.zig");
const panel_window = @import("platform/macos/panel_window.zig");
const speech = @import("platform/macos/speech.zig");
const dialog_window = @import("platform/macos/dialog_window.zig");
const mailbox_mod = @import("platform/mailbox.zig");
const window_event = @import("platform/window_event.zig");
const window_id = @import("platform/window_id.zig");
const http_client = @import("platform/http_client.zig");
const detached_start = @import("platform/detached_start.zig");
const app_mod = @import("app.zig");
const arguments = @import("arguments.zig");
const config = @import("config.zig");
const host = @import("dialog/knots/host.zig");
const permissions_macos = @import("permissions/macos.zig");
const run = @import("protocol/run.zig");
const url = @import("protocol/url.zig");
const sound = @import("notifications/sound.zig");
const tts = @import("notifications/tts.zig");
const hooks = @import("hotkeys/hooks.zig");
const events = @import("events.zig");
const lang = @import("lang/lang.zig");
const update = @import("update.zig");
const startup = @import("update/startup.zig");
const swap = @import("update/swap.zig");
const detached = @import("util/detached.zig");
const user_folders = @import("log/user_folders.zig");
const log = @import("log.zig");

const App = app_mod.App;
const Mailbox = mailbox_mod.Mailbox;
const slog = log.Scoped("main");

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

/// In the home folder.
const SETTINGS_FOLDER = "Library/Application Support/eve-maj-preview";
/// In the settings folder; whoever holds its lock is the running instance.
const LOCK_FILE_NAME = "instance.lock";
/// Far past how long the replaced version takes to exit.
const REPLACED_EXIT_WAIT_MS = 30_000;
const POLL_INTERVAL_MS = 15;
/// What the Dock's click on the running app and a plain second launch run.
const OPEN_CONFIG_URL: [:0]const u8 = blk: {
    const text = url.Window.config.openUrl();
    break :blk text[0..text.len] ++ "";
};
/// Longest command another launch or a link leaves while the app is still starting.
const MAX_COMMAND_LENGTH = 4096;

/// Main thread only, as is every global here.
var g_has_started: bool = false;
/// A link that started the app arrives before it's ready to run it.
var g_early_command: [MAX_COMMAND_LENGTH]u8 = undefined;
var g_early_command_length: usize = 0;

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
    user_folders.hide(allocator, init.environ_map);
    try useSettingsFolder(init.io);
    // Creates the data and logs folders.
    config.migrateLegacyLayout(init.io);
    // toSlice's result spans several allocations, so it takes an arena.
    var arguments_arena: std.heap.ArenaAllocator = .init(allocator);
    defer arguments_arena.deinit();
    const parsed = arguments.parse(try init.minimal.args.toSlice(arguments_arena.allocator()));

    if (!try claimSingleInstance(init.io, parsed.is_after_update)) return forwardToRunningInstance(arguments_arena.allocator(), parsed.forwardedUrl());
    swap.sweepLeftovers(init.io);
    config.sweepTempFiles(init.io);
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

    slog.info("EVE-Maj Preview v{s} for macOS", .{build_options.version});

    http_client.startProcess();

    native.maj_app_start(deliver);
    native.maj_app_commands(onCommand, OPEN_CONFIG_URL, onQuit);
    const mailbox: Mailbox = .{ .impl = .{} };

    hooks.setAllocator(allocator);
    defer hooks.deinit();
    // Before App, whose panels start timers through it.
    panel_window.setMailbox(mailbox);
    defer panel_window.setMailbox(null);

    // Before App, whose alerts they play.
    defer sound.shutdown();
    defer tts.shutdown();
    // First, as both wait for the alert they are on.
    defer speech.silence();

    var app: App = .init(allocator, init.io, {}, mailbox, try app_mod.loadFromDisk(allocator, init.io, parsed.profile));
    // Registered before app.deinit, so callbacks lose the app only once it's torn down.
    app_mod.g_app = &app;
    defer app_mod.g_app = null;
    defer app.deinit();
    app.dialog = host.init(app.dialogContext(), app_mod.DIALOG_HOST);
    defer host.deinit();
    lang.init(allocator, app.global_settings.language);
    defer lang.deinit();
    defer update.g_update_status.deinit(init.io);
    // Before anything starts a thread, so it runs before the deinits of the state they use, even on a failed startup.
    defer app.waitForBackgroundThreads();

    window_input.setListener(onWindowInput);
    defer window_input.setListener(null);

    if (startup.installBeforeStart(allocator, init.io, &app.persistent.update_install, &app.global_settings, parsed.is_after_update, waitUntil)) return;
    try app.start({});
    g_has_started = true;
    defer g_has_started = false;

    const is_first_run = app.global_settings.isFirstRun();
    if (is_first_run) slog.info("First run, opening the configuration window", .{});
    if (parsed.window) |window| run.open(&app, window);
    if (is_first_run and parsed.window != .config) host.open();
    if (!permissions_macos.areGranted()) permissions_macos.show(app_mod.requestExit);
    if (g_early_command_length > 0) runCommand(g_early_command[0..g_early_command_length]);

    while (!mailbox_macos.g_has_quit_request) {
        native.maj_loop_turn(-1);
        log.flushConsole();
    }
    if (permissions_macos.shouldRestart()) restart(allocator, init.io);
}

/// False while another instance runs.
/// `is_after_update`: the running instance is the one this copy replaced, so this waits for it to exit instead.
fn claimSingleInstance(io: std.Io, is_after_update: bool) !bool {
    if (native.maj_instance_claim(LOCK_FILE_NAME)) return true;
    if (!is_after_update) return false;
    slog.info("Waiting for the replaced version to exit", .{});
    var waited_ms: u32 = 0;
    while (!native.maj_instance_claim(LOCK_FILE_NAME)) : (waited_ms += POLL_INTERVAL_MS) {
        if (waited_ms >= REPLACED_EXIT_WAIT_MS) {
            slog.err("Failed to start after an update: the replaced version is still running", .{});
            return error.AlreadyRunning;
        }
        try std.Io.sleep(io, .fromMilliseconds(POLL_INTERVAL_MS), .awake);
    }
    return true;
}

fn forwardToRunningInstance(arena: std.mem.Allocator, text: []const u8) !void {
    native.maj_instance_send((try arena.dupeSentinel(u8, text, 0)).ptr);
    slog.info("Forwarded '{s}' to the running instance", .{text});
}

/// startup.WaitUntil, running the loop between checks, which draws the splash.
fn waitUntil(_: std.Io, condition: startup.Condition, timeout_ms: ?u64) startup.WaitEnd {
    var waited_ms: u64 = 0;
    while (!condition.isMet()) : (waited_ms +|= POLL_INTERVAL_MS) {
        if (mailbox_macos.g_has_quit_request) return .quit;
        if (timeout_ms) |limit| if (waited_ms >= limit) return .timed_out;
        native.maj_loop_turn(POLL_INTERVAL_MS);
    }
    return .met;
}

/// Screen Recording only reaches a copy started after it was granted; the new one waits for this one to exit.
fn restart(allocator: std.mem.Allocator, io: std.Io) void {
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const length = std.process.executablePath(io, &buffer) catch |err| {
        slog.err("Failed to restart: the app's own path can't be read: {}", .{err});
        return;
    };
    detached_start.start(allocator, buffer[0..length], &.{arguments.AFTER_UPDATE}) catch |err| slog.err("Failed to restart: {}", .{err});
}

fn useSettingsFolder(io: std.Io) !void {
    const home = config.environmentVariable("HOME") orelse return error.MissingHome;
    var home_dir = try std.Io.Dir.cwd().openDir(io, home, .{});
    defer home_dir.close(io);
    var settings_dir = try home_dir.createDirPathOpen(io, SETTINGS_FOLDER, .{});
    defer settings_dir.close(io);
    try std.process.setCurrentDir(io, settings_dir);
}

fn runCommand(text: []const u8) void {
    const app = app_mod.g_app orelse return;
    app.wake();
    run.handleText(app, text);
}

/// A link, or what another launch left for this instance.
fn onCommand(text: [*]const u8, length: usize) callconv(.c) void {
    const command = text[0..length];
    if (g_has_started) return runCommand(command);
    if (length > g_early_command.len) {
        slog.warn("Failed to keep a command until the app has started: it's {d} bytes long", .{length});
        return;
    }
    @memcpy(g_early_command[0..length], command);
    g_early_command_length = length;
}

fn onQuit(is_logout: bool) callconv(.c) void {
    if (!is_logout) return app_mod.requestExit();
    slog.info("Logging out, saving state", .{});
    if (app_mod.g_app) |app| app.saveBeforeAbruptExit();
}

fn deliver(is_timer: bool, kind: u32, payload: usize) callconv(.c) void {
    const app = app_mod.g_app orelse return;
    const delivery = mailbox_macos.deliveryOf(is_timer, kind, payload);
    if (delivery == .posted) app.wake();
    if (panel_window.handleTimer(delivery)) return;
    if (dialog_window.handleTimer(delivery)) return;
    if (events.AppEvent.fromDelivery(delivery)) |event| app.handleEvent(event);
}

/// Before the window's own handling, as input wakes the tick.
fn onWindowInput(window: window_id.OwnWindow, event: window_event.WindowEvent) void {
    const app = app_mod.g_app orelse return;
    switch (event) {
        .pointer_move, .pointer_leave => app.wakeForPointerMove(window),
        else => app.wake(),
    }
}
