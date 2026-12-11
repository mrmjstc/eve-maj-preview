//! Entry point: process setup, the single-instance check, loading and starting the App, and the hidden timer window whose messages drive it.
const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const win32 = @import("platform/win32.zig");
const clock = @import("platform/clock.zig");
const mailbox = @import("platform/mailbox.zig");
const gdi_overlay = @import("platform/gdi_overlay.zig");
const fonts = @import("platform/fonts.zig");
const focus_grant = @import("platform/focus_grant.zig");
const crash = @import("crash.zig");
const arguments = @import("arguments.zig");
const app_mod = @import("app.zig");
const config = @import("config.zig");
const focus = @import("control/focus.zig");
const character_ids_mod = @import("chatlog/character_ids.zig");
const keyboard_hook = @import("hotkeys/keyboard_hook.zig");
const hooks = @import("hotkeys/hooks.zig");
const hook_thread = @import("hotkeys/hook_thread.zig");
const tts = @import("notifications/tts.zig");
const sound = @import("notifications/sound.zig");
const ipc = @import("protocol/ipc.zig");
const run = @import("protocol/run.zig");
const url = @import("protocol/url.zig");
const update = @import("update.zig");
const swap = @import("update/swap.zig");
const install = @import("update/install.zig");
const splash = @import("splash.zig");
const knots_host = @import("dialog/knots/host.zig");
const lang = @import("lang/lang.zig");
const detached = @import("util/detached.zig");
const messages = @import("messages.zig");
const events = @import("events.zig");
const log = @import("log.zig");

const App = app_mod.App;
const CharacterIds = character_ids_mod.CharacterIds;
const slog = log.Scoped("main");

const INSTANCE_WAIT_ATTEMPTS = 100;
const INSTANCE_WAIT_INTERVAL_MS = 100;
/// Enough for a request finishing as the app exits, without holding exit up; past it, main ends the process rather than returning.
const DETACHED_EXIT_WAIT_MS = 2000;
/// Far past the replaced version's exit, which waits at most DETACHED_EXIT_WAIT_MS for its threads.
const REPLACED_EXIT_WAIT_MS = 30_000;
/// Nothing shows while it waits, so a slow network barely holds up startup; Update Now offers what a late check finds.
const UPDATE_CHECK_WAIT_MS = 3000;
const PUMP_INTERVAL_MS = 15;

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

/// Routes panics into eve-maj.log; Zig only looks for `panic` in the root source file.
pub const panic = std.debug.FullPanic(crash.handlePanic);

const PumpEnd = enum { met, timed_out, quit };

pub fn main(init: std.process.Init) void {
    // First, so it runs after every other defer.
    defer detached.exitIfAnyRunning();
    // Must precede any window/monitor API call, or Windows bitmap-stretches our windows on scaled monitors.
    _ = win32.SetProcessDpiAwarenessContext(win32.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    // Before the crash handlers, which log.
    log.setIo(init.io);
    crash.install();
    defer log.deinitFile();

    mainImpl(init) catch |err| {
        slog.err("Failed to run EVE-Maj Preview: {}", .{err});
        if (@errorReturnTrace()) |trace| {
            std.debug.dumpErrorReturnTrace(trace);
        }
        std.process.exit(1);
    };
}

fn mainImpl(init: std.process.Init) !void {
    // Release builds swap the leak-checking default for one that reuses freed memory, so a long session doesn't creep up.
    const allocator = if (builtin.mode == .debug) init.gpa else std.heap.smp_allocator;
    tts.setup(init.io, allocator);
    sound.setup(init.io, allocator);
    config.setEnvironMap(init.environ_map);

    const is_in_executable_dir = setCwdToExecutableDir();
    config.migrateLegacyLayout(init.io);

    // toSlice's result spans several allocations, so it takes an arena.
    var args_arena: std.heap.ArenaAllocator = .init(allocator);
    defer args_arena.deinit();
    const parsed = arguments.parse(try init.minimal.args.toSlice(args_arena.allocator()));

    // Before the mutex check, so commands work even when another instance is already running.
    if (parsed.protocol_url) |protocol_url| {
        slog.info("Protocol handler invoked: {s}", .{protocol_url});
        return ipc.forwardToRunningInstance(protocol_url);
    }

    const instance_mutex = try claimSingleInstance(init.io, parsed.is_after_update) orelse return;
    defer _ = win32.CloseHandle(instance_mutex);
    swap.sweepLeftovers(init.io);

    if (parsed.invalid) |invalid| {
        switch (invalid) {
            .missing_profile_name => slog.err("Failed to parse arguments: --profile needs a profile name", .{}),
            .unknown => |arg| slog.err("Failed to parse arguments: unknown argument '{s}'", .{arg}),
        }
        return error.InvalidArguments;
    }

    slog.info("EVE-Maj Preview v{s}", .{build_options.version});
    // Elsewhere, the folders it would sweep might not be the app's.
    if (is_in_executable_dir) config.sweepTempFiles(init.io);

    fonts.loadBundled();

    const instance = win32.GetModuleHandleA(null) orelse return error.GetModuleHandleFailed;

    // Before the App, whose deinit unregisters the hotkey manager's hooks through this thread.
    hooks.setAllocator(allocator);
    hook_thread.start();
    defer {
        hooks.deinit();
        hook_thread.stop();
    }

    var app: App = .init(allocator, init.io, instance, try loadFromDisk(allocator, init.io, parsed.profile));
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
    defer waitForBackgroundThreads(&app, init.io);

    defer tts.shutdown();
    defer sound.shutdown();

    const timer_hwnd = try createTimerWindow();
    if (updateBeforeStart(allocator, init.io, instance, timer_hwnd, &app.global_settings, parsed.is_after_update)) return;
    try app.start(timer_hwnd);
    focus_grant.install(timer_hwnd);
    defer focus_grant.uninstall();

    const is_first_run = app.global_settings.isFirstRun();
    if (is_first_run) slog.info("First run, opening the configuration window", .{});
    if (parsed.should_open_config or is_first_run) knots_host.open();

    var msg: win32.MSG = undefined;
    while (win32.GetMessageA(&msg, null, 0, 0) != 0) {
        app.wakeForMessage(&msg);
        _ = win32.TranslateMessage(&msg);
        _ = win32.DispatchMessageA(&msg);
    }
}

/// `profile_arg`: the --profile argument; without one, the last used profile loads.
fn loadFromDisk(allocator: std.mem.Allocator, io: std.Io, profile_arg: ?[]const u8) !app_mod.Loaded {
    var global_settings: config.Global = try .load(allocator, io);
    errdefer global_settings.deinit();
    // First, so everything after it logs at the chosen level.
    app_mod.applyGlobalSettings(&global_settings);
    // Before the dump, so it shows any Log Monitoring a profile brings along.
    global_settings.finishLoading(io);
    global_settings.logSettings();
    var character_ids: CharacterIds = .load(allocator, io);
    errdefer character_ids.deinit();

    const last_used = global_settings.last_used_profile;
    const profile_name = profile_arg orelse if (last_used.len > 0) last_used else config.DEFAULT_PROFILE;
    const store: config.ProfileStore = try .init(try config.loadProfile(allocator, io, profile_name), io);
    return .{ .global_settings = global_settings, .character_ids = character_ids, .store = store };
}

/// The instance mutex, which the caller closes at exit; null when another instance runs, now asked to open its configuration window.
/// `is_after_update`: the other instance is the one this copy replaced, so this waits for it to exit instead.
fn claimSingleInstance(io: std.Io, is_after_update: bool) !?win32.HANDLE {
    const mutex_name = std.unicode.utf8ToUtf16LeStringLiteral("Global\\EVE-Maj-Preview-SingleInstance");
    const instance_mutex = win32.CreateMutexW(null, win32.TRUE, mutex_name) orelse {
        slog.err("Failed to create instance mutex", .{});
        return error.CreateMutexFailed;
    };
    // Read straight after CreateMutexW, which sets it.
    if (win32.GetLastError() != win32.ERROR_ALREADY_EXISTS) return instance_mutex;
    if (is_after_update) return waitForReplacedInstance(instance_mutex);
    _ = win32.CloseHandle(instance_mutex);

    const hwnd = waitForInstanceWindow(io) orelse {
        slog.info("Another instance of EVE-Maj Preview is already running", .{});
        return error.AlreadyRunning;
    };
    try ipc.send(hwnd, url.OPEN_CONFIG_URL);
    return null;
}

/// `instance_mutex` once the copy an update replaced has exited; it's abandoned if that copy never released it.
fn waitForReplacedInstance(instance_mutex: win32.HANDLE) !win32.HANDLE {
    slog.info("Waiting for the replaced version to exit", .{});
    switch (win32.WaitForSingleObject(instance_mutex, REPLACED_EXIT_WAIT_MS)) {
        win32.WAIT_OBJECT_0, win32.WAIT_ABANDONED => return instance_mutex,
        else => |result| {
            _ = win32.CloseHandle(instance_mutex);
            slog.err("Failed to start after an update: the replaced version is still running (wait result {d})", .{result});
            return error.AlreadyRunning;
        },
    }
}

/// Polls because the other instance may hold the mutex but still be starting up, e.g. when the installer launches both at once.
fn waitForInstanceWindow(io: std.Io) ?win32.HWND {
    for (0..INSTANCE_WAIT_ATTEMPTS) |_| {
        if (ipc.findExistingInstance()) |hwnd| return hwnd;
        std.Io.sleep(io, .fromMilliseconds(INSTANCE_WAIT_INTERVAL_MS), .awake) catch |err| {
            slog.warn("Failed to wait for the running instance's window: {}", .{err});
            return null;
        };
    }
    return ipc.findExistingInstance();
}

/// The hidden window whose WM_TIMER drives the app; never shown, so its class's cursor never shows either.
fn createTimerWindow() !win32.HWND {
    const instance = win32.GetModuleHandleA(null) orelse return error.GetModuleHandleFailed;
    try gdi_overlay.registerWindowClass(instance, timerWindowProc, ipc.MAIN_WINDOW_CLASS, null);
    const hwnd = win32.CreateWindowExA(0, ipc.MAIN_WINDOW_CLASS, "EVE Timer Window", 0, 0, 0, 0, 0, null, null, instance, null) orelse return error.CreateWindowFailed;
    // An elevated instance otherwise never receives commands from an unelevated second launch or browser link.
    if (!win32.toBool(win32.ChangeWindowMessageFilterEx(hwnd, win32.WM_COPYDATA, win32.MSGFLT_ALLOW, null))) {
        slog.warn("Failed to let commands through to an elevated instance, so protocol links and second launches may not reach it: error {d}", .{win32.GetLastError()});
    }
    return hwnd;
}

/// Past the wait, ending the process is safer than tearing down what a thread still uses.
fn waitForBackgroundThreads(app: *App, io: std.Io) void {
    if (detached.waitForAll(io, DETACHED_EXIT_WAIT_MS)) return;
    app.saveBeforeAbruptExit();
    std.process.exit(0);
}

/// Before the App shows anything: true once a newer release has taken over, so this copy exits.
fn updateBeforeStart(allocator: std.mem.Allocator, io: std.Io, instance: win32.HINSTANCE, timer_hwnd: win32.HWND, settings: *config.Global, is_after_update: bool) bool {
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
    return installFoundUpdate(allocator, io, instance, timer_hwnd, settings);
}

/// True once a found release has taken over.
fn installFoundUpdate(allocator: std.mem.Allocator, io: std.Io, instance: win32.HINSTANCE, timer_hwnd: win32.HWND, settings: *config.Global) bool {
    switch (pumpMessagesUntil(io, isUpdateCheckFinished, UPDATE_CHECK_WAIT_MS)) {
        .met => {},
        .timed_out => {
            slog.info("Starting before the update check finished; Update Now offers what it finds", .{});
            return false;
        },
        .quit => return true,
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
    splash.show(instance);
    // HTTP timeouts bound the download, so the wait needs no limit of its own.
    // A hand-over posts WM_QUIT before the install stops, so ending without one means it failed.
    const is_handed_over = knots_host.installAtStartup(.{ .target = timer_hwnd }, found, install.detectKind()) and
        pumpMessagesUntil(io, showInstallProgress, null) == .quit;
    if (!is_handed_over) {
        splash.close();
        return false;
    }
    // Saved before this copy lets go of the instance mutex, which the new copy waits on before reading settings.
    settings.saveLastAutoUpdateVersion(io, found.version) catch |err| {
        slog.warn("Failed to record '{s}' as installed, so if it didn't take it installs again next start: {}", .{ found.version, err });
    };
    return true;
}

/// Keeps the splash and the timer window answering while main waits on another thread; a WM_QUIT ends it, taken from the queue.
fn pumpMessagesUntil(io: std.Io, is_done: *const fn () bool, timeout_ms: ?u64) PumpEnd {
    const started = clock.Ticks.now();
    var msg: win32.MSG = undefined;
    while (true) {
        while (win32.toBool(win32.PeekMessageA(&msg, null, 0, 0, win32.PM_REMOVE))) {
            if (msg.message == win32.WM_QUIT) return .quit;
            _ = win32.TranslateMessage(&msg);
            _ = win32.DispatchMessageA(&msg);
        }
        if (is_done()) return .met;
        if (timeout_ms) |limit| {
            if (clock.Ticks.now().elapsedSince(started) >= limit) return .timed_out;
        }
        std.Io.sleep(io, .fromMilliseconds(PUMP_INTERVAL_MS), .awake) catch |err| {
            slog.warn("Failed to wait for the update: {}", .{err});
            return .timed_out;
        };
    }
}

fn isUpdateCheckFinished() bool {
    return update.g_update_status.checks_finished.load(.acquire) > 0;
}

/// Colours the splash in as the install gets further; true once the install stops.
fn showInstallProgress() bool {
    splash.showProgress(knots_host.installDoneFraction());
    return !knots_host.isInstalling();
}

/// Run-key startup entries launch with an arbitrary working directory, not the exe's folder; false if it couldn't be changed.
fn setCwdToExecutableDir() bool {
    var executable_dir_buf: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const executable_dir = win32.selfExecutableDirPath(&executable_dir_buf) catch |err| {
        slog.warn("Failed to resolve the executable directory: {}", .{err});
        return false;
    };

    var terminated_dir_buf: [std.Io.Dir.max_path_bytes + 1]u8 = undefined;
    const terminated_dir = std.mem.printSentinel(&terminated_dir_buf, "{s}", .{executable_dir}, 0) catch |err| {
        slog.warn("Failed to null-terminate the executable directory path: {}", .{err});
        return false;
    };

    if (!win32.toBool(win32.SetCurrentDirectoryA(terminated_dir))) {
        slog.warn("Failed to set the working directory to '{s}': error {d}", .{ executable_dir, win32.GetLastError() });
        return false;
    }
    return true;
}

fn handleEvent(app: *App, event: events.AppEvent) void {
    switch (event) {
        .switch_profile => app.runPendingProfileSwitch(),
        .ore_prices_fetched => app.applyFetchedOrePrices(),
        .chatlog_findings => app.showChatlogFindings(),
        .knots_command => |command| knots_host.onCommand(command),
        .timer => |timer| switch (timer) {
            .tick => app.tick(),
            .hide_debounce => focus.onHideTimer(app),
        },
    }
}

fn timerWindowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    const app = app_mod.g_app orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    switch (msg) {
        messages.WM_TRAYICON => {
            if (app.tray_icon) |*icon| icon.handleTrayMessage(lParam, app);
            return 0;
        },
        win32.WM_COMMAND => {
            if (app.tray_icon) |*icon| icon.handleMenuCommand(@truncate(wParam), app);
            return 0;
        },
        win32.WM_TIMER => {
            if (events.Timer.fromId(wParam)) |timer| handleEvent(app, .{ .timer = timer });
            return 0;
        },
        win32.WM_HOTKEY => {
            // Any process can post here; an id out of range is none of ours.
            const id = std.math.cast(c_int, wParam) orelse return 0;
            if (!focus_grant.handleWmHotkey(id)) {
                if (app.rebuilt.hotkey_manager) |manager| app.runHotkeyOutcome(manager.handleHotkeyPress(id, lParam, &app.commands(), app.rebuilt.thumbnail_set));
            }
            return 0;
        },
        messages.WM_HOTKEYS_STATE_CHANGED => {
            if (app.rebuilt.hotkey_manager) |manager| {
                app.notifier().notifyAll(.{
                    .notification_type = .hotkey_suspend,
                    .state = if (manager.areHotkeysSuspended()) .suspended else .resumed,
                });
            }
            return 0;
        },
        win32.WM_COPYDATA => {
            // Sent, so the message loop never sees it.
            app.wake();
            run.handleCopyData(app, win32.lparamToPtr(win32.COPYDATASTRUCT, lParam));
            return 0;
        },
        messages.WM_KEY_CAPTURED => {
            keyboard_hook.onKeyCaptured(wParam);
            return 0;
        },
        mailbox.WM_MAILBOX => {
            // Any process can post here; a kind out of range is none of ours.
            const kind = std.math.cast(u32, wParam) orelse return 0;
            if (events.AppEvent.decode(kind, @bitCast(lParam))) |event| handleEvent(app, event);
            return 0;
        },
        win32.WM_ENDSESSION => {
            // Windows may end the process as soon as this returns, skipping teardown.
            if (wParam != win32.FALSE) {
                slog.info("Windows session ending, saving state", .{});
                app.saveBeforeAbruptExit();
            }
            return 0;
        },
        else => {
            if (app.tray_icon) |*icon| {
                if (icon.handleTaskbarCreated(msg)) {
                    app.taskbar_marks = null;
                    return 0;
                }
            }
            return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
        },
    }
}
