//! macOS's release: the gzipped tar holding the app bundle, which an update exchanges whole.
const std = @import("std");
const builtin = @import("builtin");
const app_bundle = @import("../platform/macos/app_bundle.zig");
const linux = @import("linux.zig");
const release = @import("release.zig");
const log = @import("../log.zig");

const Dir = std.Io.Dir;
const slog = log.Scoped("update");

pub const moveFile = linux.moveFile;

/// What the release calls the bundle; the running one may have been renamed.
const RELEASE_BUNDLE_NAME = "EVE-Maj Preview.app";
const RELEASE_EXECUTABLE_PATH = RELEASE_BUNDLE_NAME ++ "/Contents/MacOS/eve-maj-preview";

pub const LEAVES_OUT_NEW_ENTRIES = false;
pub const IS_BUNDLE = true;
pub const IS_ZANREAL_RELEASE = true;
/// Hidden and named for the app, as it sits beside other apps.
pub const STAGING_DIR = ".eve-maj-preview-update";

/// Null for a copy run outside a bundle, such as a development build.
pub fn stagingParent(executable_path: []const u8) ?[]const u8 {
    return Dir.path.dirname(app_bundle.holding(executable_path) orelse return null);
}

pub fn detectKind() release.Kind {
    return if (builtin.target.cpu.arch == .x86_64) .macos_x86_64_archive else .macos_arm64_archive;
}

/// The bundle's folder is kept, unlike other systems' top folder.
pub fn extract(io: std.Io, unpacked: Dir, reader: *std.Io.File.Reader) !void {
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var decompress: std.compress.flate.Decompress = .init(&reader.interface, .gzip, &window);
    try std.tar.extract(io, unpacked, &decompress.reader, .{});
}

/// In one step, so the app is never missing or half replaced; the running copy goes on from where it's moved to.
pub fn exchangeBundle(io: std.Io, arena: std.mem.Allocator, unpacked: Dir, executable_path: []const u8) !void {
    const bundle_path = app_bundle.holding(executable_path) orelse return error.MissingBundle;
    unpacked.access(io, RELEASE_EXECUTABLE_PATH, .{ .execute = true }) catch |err| {
        slog.err("Failed to find '{s}' in the update: {}", .{ RELEASE_EXECUTABLE_PATH, err });
        return err;
    };
    const terminated_path = try arena.dupeSentinel(u8, bundle_path, 0);
    const result = std.c.renameatx_np(unpacked.handle, RELEASE_BUNDLE_NAME, std.c.AT.FDCWD, terminated_path.ptr, .{ .SWAP = true });
    switch (std.c.errno(result)) {
        .SUCCESS => {},
        else => |code| {
            slog.err("Failed to put the new '{s}' in place: {t}", .{ bundle_path, code });
            return error.ExchangeFailed;
        },
    }
}

const testing = std.testing;

fn writeExecutable(io: std.Io, folder: Dir, bundle: []const u8, content: []const u8) !void {
    var path_buffer: [128]u8 = undefined;
    const path = try std.mem.print(&path_buffer, "{s}/Contents/MacOS", .{bundle});
    var executables = try folder.createDirPathOpen(io, path, .{});
    defer executables.close(io);
    try executables.writeFile(io, .{ .sub_path = "eve-maj-preview", .data = content, .flags = .{ .permissions = .executable_file } });
}

test "exchangeBundle puts the new bundle in place and keeps the old one aside" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    // Renamed by the user, which an update keeps.
    try writeExecutable(io, folder.dir, "Previews.app", "old");
    try writeExecutable(io, folder.dir, STAGING_DIR ++ "/" ++ RELEASE_BUNDLE_NAME, "new");
    var unpacked = try folder.dir.openDir(io, STAGING_DIR, .{});
    defer unpacked.close(io);
    const executable_path = try folder.dir.realPathFileAlloc(io, "Previews.app/Contents/MacOS/eve-maj-preview", arena);

    try exchangeBundle(io, arena, unpacked, executable_path);

    try testing.expectEqualStrings("new", try folder.dir.readFileAlloc(io, "Previews.app/Contents/MacOS/eve-maj-preview", arena, .limited(16)));
    try testing.expectEqualStrings("old", try unpacked.readFileAlloc(io, RELEASE_EXECUTABLE_PATH, arena, .limited(16)));
}

test "exchangeBundle leaves the running bundle alone when the update holds none" {
    const io = testing.io;
    var arena_state: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    var folder = testing.tmpDir(.{});
    defer folder.cleanup();
    try writeExecutable(io, folder.dir, RELEASE_BUNDLE_NAME, "old");
    var unpacked = try folder.dir.createDirPathOpen(io, STAGING_DIR, .{});
    defer unpacked.close(io);
    const executable_path = try folder.dir.realPathFileAlloc(io, RELEASE_EXECUTABLE_PATH, arena);

    try testing.expectError(error.FileNotFound, exchangeBundle(io, arena, unpacked, executable_path));

    try testing.expectEqualStrings("old", try folder.dir.readFileAlloc(io, RELEASE_EXECUTABLE_PATH, arena, .limited(16)));
}

test "stagingParent is the folder the bundle sits in" {
    try testing.expectEqualStrings("/Applications", stagingParent("/Applications/EVE-Maj Preview.app/Contents/MacOS/eve-maj-preview").?);
    try testing.expectEqual(null, stagingParent("/code/zig-out/bin/eve-maj-preview"));
}
