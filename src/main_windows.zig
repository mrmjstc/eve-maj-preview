//! Entry point: process setup, the single-instance check, loading and starting the App, and the hidden timer window whose messages drive it.
const std = @import("std");
const builtin = @import("builtin");
const build_options = @import("build_options");
const win32 = @import("platform/windows/win32.zig");
const handles = @import("platform/windows/handles.zig");
const clock = @import("platform/clock.zig");
const mailbox = @import("platform/windows/mailbox.zig");
const gdi_overlay = @import("platform/windows/gdi_overlay.zig");
const focus_grant = @import("platform/windows/focus_grant.zig");
const crash = @import("platform/windows/crash.zig");
const single_instance = @import("platform/windows/single_instance.zig");
const messages = @import("platform/windows/messages.zig");
const os_error = @import("platform/windows/os_error.zig");
const waking_messages = @import("platform/windows/waking_messages.zig");
const arguments = @import("arguments.zig");
const app_mod = @import("app.zig");
const config = @import("config.zig");
const hooks = @import("hotkeys/hooks.zig");
const hook_thread = @import("hotkeys/windows/hook_thread.zig");
const tts = @import("notifications/tts.zig");
const sound = @import("notifications/sound.zig");
const run = @import("protocol/run.zig");
const swap = @import("update/swap.zig");
const startup = @import("update/startup.zig");
const host = @import("dialog/knots/host.zig");
const lang = @import("lang/lang.zig");
const detached = @import("util/detached.zig");
const threads = @import("util/threads.zig");
const events = @import("events.zig");
const user_folders = @import("log/user_folders.zig");
const log = @import("log.zig");

const App = app_mod.App;
const slog = log.Scoped("main");

const INSTANCE_WAIT_ATTEMPT_COUNT = 100;
const INSTANCE_WAIT_INTERVAL_MS = 100;
/// Far past the replaced version's exit, which waits at most App's DETACHED_EXIT_WAIT_MS for its threads.
const REPLACED_EXIT_WAIT_MS = 30_000;
const PUMP_INTERVAL_MS = 15;
/// Windows commits this much of each stack up front, and grows it as it's used; the least std.Thread takes.
const THREAD_STACK_SIZE = 64 * 1024;

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

/// Routes panics into eve-maj.log; Zig only looks for `panic` in the root source file.
pub const panic = std.debug.FullPanic(crash.handlePanic);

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
    threads.setStackSize(THREAD_STACK_SIZE);
    // Release builds swap the leak-checking default for malloc, as smp_allocator commits memory for each CPU thread it moves through.
    const allocator = if (builtin.mode == .debug) init.gpa else std.heap.c_allocator;
    tts.setup(init.io, allocator);
    sound.setup(init.io, allocator);
    config.setEnvironMap(init.environ_map);
    user_folders.hide(allocator, init.environ_map);

    const is_in_executable_dir = setCwdToExecutableDir();
    config.migrateLegacyLayout(init.io);

    // toSlice's result spans several allocations, so it takes an arena.
    var arguments_arena: std.heap.ArenaAllocator = .init(allocator);
    defer arguments_arena.deinit();
    const parsed = arguments.parse(try init.minimal.args.toSlice(arguments_arena.allocator()));

    // Before the mutex check, so commands work even when another instance is already running.
    if (parsed.protocol_url) |protocol_url| {
        slog.info("Protocol handler invoked: {s}", .{protocol_url});
        return single_instance.forwardToRunningInstance(protocol_url);
    }

    const instance_mutex = try claimSingleInstance(init.io, &parsed) orelse return;
    defer _ = win32.CloseHandle(instance_mutex);
    swap.sweepLeftovers(init.io, parsed.is_after_update);

    if (parsed.invalid) |invalid| {
        switch (invalid) {
            .missing_profile_name => slog.err("Failed to parse arguments: --profile needs a profile name", .{}),
            .unknown => |argument| slog.err("Failed to parse arguments: unknown argument '{s}'", .{argument}),
        }
        return error.InvalidArguments;
    }

    slog.info("EVE-Maj Preview v{s}", .{build_options.version});
    // Elsewhere, the folders it would sweep might not be the app's.
    if (is_in_executable_dir) config.sweepTempFiles(init.io);

    const instance = win32.GetModuleHandleA(null) orelse return os_error.last(.err, error.GetModuleHandleFailed);

    // Started before the App, whose deinit unregisters the hotkey hooks through the hook thread.
    hooks.setAllocator(allocator);
    hook_thread.start();
    defer {
        hooks.deinit();
        hook_thread.stop();
    }

    // Before the App, which posts to it and whose deinit still needs it.
    const timer_hwnd = try createTimerWindow();
    defer _ = win32.DestroyWindow(timer_hwnd);

    var app: App = .init(allocator, init.io, instance, .{ .impl = .{ .target = timer_hwnd } }, try app_mod.loadFromDisk(allocator, init.io, parsed.profile));
    // Registered before app.deinit, so callbacks lose the app only once it's torn down.
    app_mod.g_app = &app;
    defer app_mod.g_app = null;
    defer app.deinit();
    app.dialog = host.init(app.dialogContext(), app_mod.DIALOG_HOST);
    defer host.deinit();
    lang.init(allocator, app.global_settings.language);
    defer lang.deinit();
    // Before anything starts a thread, so it runs before the deinits of the state they use, even on a failed startup.
    defer app.waitForBackgroundThreads();

    defer tts.shutdown();
    defer sound.shutdown();

    if (startup.installBeforeStart(app.startupContext(), parsed.is_after_update, pumpMessagesUntil)) return;
    try app.start(timer_hwnd);
    focus_grant.install(timer_hwnd);
    defer focus_grant.uninstall();

    const is_first_run = app.global_settings.isFirstRun();
    if (is_first_run) slog.info("First run, opening the configuration window", .{});
    if (parsed.window) |window| run.open(&app, window);
    if (is_first_run and parsed.window != .config) host.open();

    var msg: win32.MSG = undefined;
    while (win32.GetMessageA(&msg, null, 0, 0) != 0) {
        if (waking_messages.isPointerMove(msg.message)) {
            app.wakeForPointerMove(if (msg.hwnd) |hwnd| handles.ownWindowOf(hwnd) else null);
        } else if (waking_messages.isWaking(msg.message)) {
            app.wake();
        }
        _ = win32.TranslateMessage(&msg);
        _ = win32.DispatchMessageA(&msg);
    }
}

/// The instance mutex, which the caller closes at exit; null once another running instance has been asked to open the window `parsed` names.
/// `parsed`: after an update, the other instance is the one this copy replaced, so this waits for it to exit instead.
fn claimSingleInstance(io: std.Io, parsed: *const arguments.Arguments) !?win32.HANDLE {
    const mutex_name = std.unicode.utf8ToUtf16LeStringLiteral("Global\\EVE-Maj-Preview-SingleInstance");
    const instance_mutex = win32.CreateMutexW(null, win32.TRUE, mutex_name) orelse {
        slog.err("Failed to create the instance mutex: error {d}", .{win32.GetLastError()});
        return error.CreateMutexFailed;
    };
    // Read straight after CreateMutexW, which sets it.
    if (win32.GetLastError() != win32.ERROR_ALREADY_EXISTS) return instance_mutex;
    if (parsed.is_after_update) return waitForReplacedInstance(instance_mutex);
    _ = win32.CloseHandle(instance_mutex);

    const hwnd = waitForInstanceWindow(io) orelse {
        slog.info("Another instance of EVE-Maj Preview is already running", .{});
        return error.AlreadyRunning;
    };
    try single_instance.send(hwnd, parsed.forwardedUrl());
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
    for (0..INSTANCE_WAIT_ATTEMPT_COUNT) |_| {
        if (single_instance.findExistingInstance()) |hwnd| return hwnd;
        std.Io.sleep(io, .fromMilliseconds(INSTANCE_WAIT_INTERVAL_MS), .awake) catch |err| {
            slog.warn("Failed to wait for the running instance's window: {}", .{err});
            return null;
        };
    }
    return single_instance.findExistingInstance();
}

/// The hidden window whose WM_TIMER drives the app; never shown, so its class's cursor never shows either.
fn createTimerWindow() !win32.HWND {
    const instance = win32.GetModuleHandleA(null) orelse return os_error.last(.err, error.GetModuleHandleFailed);
    try gdi_overlay.registerWindowClass(instance, timerWindowProc, single_instance.MAIN_WINDOW_CLASS, null);
    const hwnd = win32.CreateWindowExA(0, single_instance.MAIN_WINDOW_CLASS, "EVE Timer Window", 0, 0, 0, 0, 0, null, null, instance, null) orelse return os_error.last(.err, error.CreateWindowFailed);
    // An elevated instance otherwise never receives commands from an unelevated second launch or browser link.
    if (!win32.toBool(win32.ChangeWindowMessageFilterEx(hwnd, win32.WM_COPYDATA, win32.MSGFLT_ALLOW, null))) {
        slog.warn("Failed to let commands through to an elevated instance, so protocol links and second launches may not reach it: error {d}", .{win32.GetLastError()});
    }
    return hwnd;
}

/// startup.WaitUntil: keeps the splash and the timer window answering while main waits on another thread; a WM_QUIT ends it, taken from the queue.
fn pumpMessagesUntil(io: std.Io, condition: startup.Condition, timeout_ms: ?u64) startup.WaitEnd {
    const started: clock.Ticks = .now();
    var msg: win32.MSG = undefined;
    while (true) {
        while (win32.toBool(win32.PeekMessageA(&msg, null, 0, 0, win32.PM_REMOVE))) {
            if (msg.message == win32.WM_QUIT) return .quit;
            _ = win32.TranslateMessage(&msg);
            _ = win32.DispatchMessageA(&msg);
        }
        if (condition.isMet()) return .met;
        if (timeout_ms) |limit| {
            if (clock.Ticks.now().elapsedSince(started) >= limit) return .timed_out;
        }
        std.Io.sleep(io, .fromMilliseconds(PUMP_INTERVAL_MS), .awake) catch |err| {
            slog.warn("Failed to wait for the update: {}", .{err});
            return .timed_out;
        };
    }
}

/// Run-key startup entries launch with an arbitrary working directory, not the exe's folder; false if it couldn't be changed.
fn setCwdToExecutableDir() bool {
    var executable_dir_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const executable_dir = win32.selfExecutableDirPath(&executable_dir_buffer) catch |err| {
        slog.warn("Failed to resolve the executable directory: {}", .{err});
        return false;
    };

    var terminated_dir_buffer: [std.Io.Dir.max_path_bytes + 1]u8 = undefined;
    const terminated_dir = std.mem.printSentinel(&terminated_dir_buffer, "{s}", .{executable_dir}, 0) catch |err| {
        slog.warn("Failed to null-terminate the executable directory path: {}", .{err});
        return false;
    };

    if (!win32.toBool(win32.SetCurrentDirectoryA(terminated_dir))) {
        slog.warn("Failed to set the working directory to '{s}': error {d}", .{ executable_dir, win32.GetLastError() });
        return false;
    }
    return true;
}

fn timerWindowProc(hwnd: win32.HWND, msg: win32.UINT, wParam: win32.WPARAM, lParam: win32.LPARAM) callconv(.c) win32.LRESULT {
    const app = app_mod.g_app orelse return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
    if (mailbox.deliveryOf(msg, wParam, lParam)) |delivery| {
        if (events.AppEvent.fromDelivery(delivery)) |event| app.handleEvent(event);
        return 0;
    }
    switch (msg) {
        messages.WM_TRAYICON => {
            if (app.tray_icon) |*icon| icon.impl.handleTrayMessage(lParam, app);
            return 0;
        },
        win32.WM_COMMAND => {
            if (app.tray_icon) |*icon| icon.impl.handleMenuCommand(@truncate(wParam), app);
            return 0;
        },
        win32.WM_HOTKEY => {
            // Any process can post here, so an id out of range is none of ours.
            const id = std.math.cast(c_int, wParam) orelse return 0;
            // Only focus_grant's conduit registers one; the hooks post presses as hotkey events.
            _ = focus_grant.handleWmHotkey(id);
            return 0;
        },
        win32.WM_COPYDATA => {
            // Sent, so the message loop never sees it.
            app.wake();
            const copy_data = win32.lparamToPointer(win32.COPYDATASTRUCT, lParam);
            const text = single_instance.receivedUrl(copy_data) orelse {
                slog.warn("Failed to read a forwarded command: unknown message kind {}", .{copy_data.dwData});
                return 0;
            };
            run.handleText(app, text);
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
                if (icon.impl.handleTaskbarCreated(msg)) {
                    app.taskbar_marks.forget();
                    return 0;
                }
            }
            return win32.DefWindowProcA(hwnd, msg, wParam, lParam);
        },
    }
}
