//! Windows' Documents folder, as the shell resolves it.
const std = @import("std");
const win32 = @import("../win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("documents_folder");

pub const FINDS_CLIENT_FOLDERS = false;

pub fn find(allocator: std.mem.Allocator, environ_map: *const std.process.Environ.Map) !?[]u8 {
    // The shell's answer, since OneDrive can redirect Documents and EVE logs wherever it resolves.
    return win32.knownFolderPath(allocator, win32.FOLDERID_Documents) catch |err| {
        slog.warn("Failed to resolve the Documents folder, falling back to USERPROFILE\\Documents: {}", .{err});
        const user_profile = environ_map.get("USERPROFILE") orelse {
            slog.warn("Failed to read USERPROFILE", .{});
            return error.MissingEnvironmentVariable;
        };
        return try std.Io.Dir.path.join(allocator, &.{ user_profile, "Documents" });
    };
}

pub fn findForProcess(_: std.mem.Allocator, _: *const std.process.Environ.Map, _: u32) !?[]u8 {
    return null;
}
