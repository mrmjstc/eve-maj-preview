//! Folder and file pickers on Linux: the desktop's own, kdialog on KDE and zenity elsewhere, each a program that prints the path picked.
const std = @import("std");

/// Far past any path a picker prints.
const MAX_OUTPUT_BYTES = 64 * 1024;
/// Both pickers exit with this when the user cancels.
const CANCELLED_EXIT_CODE = 1;

const Program = enum { kdialog, zenity };

pub const Request = struct {
    title: []const u8,
    /// Null picks a folder.
    filter: ?Filter = null,
    /// Where the picker opens; null for the home folder.
    start_folder: ?[]const u8 = null,
    /// The X11 window the picker stays above, as kdialog's --attach.
    owner: ?c_ulong = null,
};

pub const Filter = struct {
    name: []const u8,
    /// e.g. "*.wav;*.mp3", as on Windows.
    spec: []const u8,
};

/// Whether kdialog or zenity is on PATH.
pub fn isAvailable() bool {
    return isOnPath("kdialog") or isOnPath("zenity");
}

/// Caller frees the result, null if cancelled; blocks until the picker closes and doesn't log.
pub fn show(allocator: std.mem.Allocator, io: std.Io, request: Request) !?[]const u8 {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    for (programOrder()) |program| {
        const argv = try arguments(arena, program, request);
        const result = std.process.run(arena, io, .{
            .argv = argv,
            .stdout_limit = .limited(MAX_OUTPUT_BYTES),
            .stderr_limit = .limited(MAX_OUTPUT_BYTES),
        }) catch |err| switch (err) {
            error.FileNotFound => continue,
            else => return err,
        };
        const code = switch (result.term) {
            .exited => |exit_code| exit_code,
            else => return error.PickerFailed,
        };
        if (code == CANCELLED_EXIT_CODE) return null;
        if (code != 0) return error.PickerFailed;
        const path = std.mem.trimEnd(u8, result.stdout, "\r\n");
        if (path.len == 0) return null;
        return try allocator.dupe(u8, path);
    }
    return error.MissingPicker;
}

/// KDE's own picker first on KDE, GTK's first elsewhere.
fn programOrder() [2]Program {
    const desktop = std.mem.span(std.c.getenv("XDG_CURRENT_DESKTOP") orelse "");
    return if (std.mem.find(u8, desktop, "KDE") != null) .{ .kdialog, .zenity } else .{ .zenity, .kdialog };
}

fn arguments(arena: std.mem.Allocator, program: Program, request: Request) ![]const []const u8 {
    var argv: std.ArrayList([]const u8) = .empty;
    const start_folder = request.start_folder orelse std.mem.span(std.c.getenv("HOME") orelse "/");
    switch (program) {
        .kdialog => {
            try argv.appendSlice(arena, &.{ "kdialog", "--title", request.title });
            if (request.owner) |owner| try argv.appendSlice(arena, &.{ "--attach", try arena.print("{d}", .{owner}) });
            if (request.filter) |filter| {
                // kdialog's filter is "patterns|name", its patterns split by spaces.
                const patterns = try std.mem.replaceOwned(u8, arena, filter.spec, ";", " ");
                try argv.appendSlice(arena, &.{ "--getopenfilename", start_folder, try arena.print("{s}|{s}", .{ patterns, filter.name }) });
            } else {
                try argv.appendSlice(arena, &.{ "--getexistingdirectory", start_folder });
            }
        },
        .zenity => {
            try argv.appendSlice(arena, &.{ "zenity", "--file-selection", try arena.print("--title={s}", .{request.title}) });
            // A trailing slash opens the folder itself rather than selecting it in its parent.
            try argv.append(arena, try arena.print("--filename={s}/", .{start_folder}));
            if (request.filter) |filter| {
                const patterns = try std.mem.replaceOwned(u8, arena, filter.spec, ";", " ");
                try argv.append(arena, try arena.print("--file-filter={s} | {s}", .{ filter.name, patterns }));
            } else {
                try argv.append(arena, "--directory");
            }
        },
    }
    return argv.items;
}

fn isOnPath(name: []const u8) bool {
    const search_path = std.mem.span(std.c.getenv("PATH") orelse return false);
    var buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    var folders = std.mem.splitScalar(u8, search_path, ':');
    while (folders.next()) |folder| {
        if (folder.len == 0) continue;
        const candidate = std.mem.printSentinel(&buffer, "{s}/{s}", .{ folder, name }, 0) catch continue;
        if (std.c.access(candidate.ptr, std.c.X_OK) == 0) return true;
    }
    return false;
}
