//! Entry point of the client simulator, which stands in for EVE clients so the app can be tested without the game.
const std = @import("std");
const win32 = @import("platform/windows/win32.zig");
const fleet_mod = @import("sim/fleet.zig");
const client_window = @import("sim/client_window.zig");
const window = @import("sim/window.zig");
const log = @import("log.zig");

const Fleet = fleet_mod.Fleet;
const slog = log.Scoped("sim");

/// Under %TEMP%: the client copies, saved systems and this tool's log.
const WORK_DIR_NAME = "EveMajSimulator";
const CLIENT_FLAG = "--client";
/// Milliseconds each client message waits, to reproduce focus races under load; clients inherit it from the simulator.
const CLIENT_LAG_ENV = "EVE_MAJ_SIM_CLIENT_LAG_MS";

/// Every level is compiled in, so log.setLevel decides what's written.
pub const std_options: std.Options = .{ .log_level = .debug, .logFn = log.stdLogFn };

pub fn main(init: std.process.Init) void {
    // Before any window, or Windows bitmap-stretches them on scaled monitors.
    _ = win32.SetProcessDpiAwarenessContext(win32.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    log.setIo(init.io);
    log.setLevel(.info);
    defer log.deinitFile();
    mainImpl(init) catch |err| {
        slog.err("Failed to run the client simulator: {}", .{err});
        _ = win32.MessageBoxA(null, "The client simulator stopped with an error. Its log, under %TEMP%\\" ++ WORK_DIR_NAME ++ "\\logs, has the details.", "EVE-Maj Client Simulator", win32.MB_OK | win32.MB_ICONERROR);
        std.process.exit(1);
    };
}

fn mainImpl(init: std.process.Init) !void {
    const allocator = init.gpa;
    var arguments_arena: std.heap.ArenaAllocator = .init(allocator);
    defer arguments_arena.deinit();
    const arguments = try init.minimal.args.toSlice(arguments_arena.allocator());

    const temp_dir = init.environ_map.get("TEMP") orelse return error.MissingTempDir;
    const work_dir = try std.Io.Dir.path.join(allocator, &.{ temp_dir, WORK_DIR_NAME });
    defer allocator.free(work_dir);
    // First, so even a client's log lands in the work folder rather than beside the exe.
    try useWorkDir(init.io, work_dir);

    if (arguments.len >= 3 and std.mem.eql(u8, arguments[1], CLIENT_FLAG)) return client_window.run(arguments[2], clientLagMs(init.environ_map.get(CLIENT_LAG_ENV)));

    const documents_dir = win32.knownFolderPath(allocator, win32.FOLDERID_Documents) catch |err| blk: {
        slog.warn("Failed to resolve the Documents folder, using USERPROFILE\\Documents: {}", .{err});
        const user_profile = init.environ_map.get("USERPROFILE") orelse return error.MissingUserProfile;
        break :blk try std.Io.Dir.path.join(allocator, &.{ user_profile, "Documents" });
    };
    defer allocator.free(documents_dir);

    var fleet: Fleet = try .init(allocator, init.io, work_dir, documents_dir);
    defer fleet.deinit();
    try window.run(allocator, init.io, &fleet);
}

/// 0, no lag, when unset or unreadable.
fn clientLagMs(value: ?[]const u8) u32 {
    const text = value orelse return 0;
    return std.fmt.parseInt(u32, text, 10) catch |err| blk: {
        slog.warn("Failed to read {s} '{s}', running without lag: {}", .{ CLIENT_LAG_ENV, text, err });
        break :blk 0;
    };
}

fn useWorkDir(io: std.Io, work_dir: []const u8) !void {
    try std.Io.Dir.cwd().createDirPath(io, work_dir);
    var terminated_buffer: [std.Io.Dir.max_path_bytes + 1]u8 = undefined;
    const terminated = try std.mem.printSentinel(&terminated_buffer, "{s}", .{work_dir}, 0);
    if (!win32.toBool(win32.SetCurrentDirectoryA(terminated))) {
        slog.err("Failed to work in '{s}': error {d}", .{ work_dir, win32.GetLastError() });
        return error.SetCurrentDirectoryFailed;
    }
}
