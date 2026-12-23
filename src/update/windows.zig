//! Windows' release: the installer, found through Inno Setup's record, or the portable zip.
const std = @import("std");
const win32 = @import("../platform/windows/win32.zig");
const release = @import("release.zig");
const log = @import("../log.zig");

const Dir = std.Io.Dir;
const slog = log.Scoped("update");

/// Inno Setup's record of where the installer put the app, named for installer/eve-maj-preview.iss's app ID.
const UNINSTALL_KEY = "Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\{250B696E-4677-48C1-B75B-F8B810155B6D}_is1";
const INSTALL_PATH_VALUE = "Inno Setup: App Path";

pub const LEAVES_OUT_NEW_ENTRIES = false;
pub const IS_BUNDLE = false;
pub const IS_ZANREAL_RELEASE = false;
pub const STAGING_DIR = "update";

pub fn stagingParent(executable_path: []const u8) ?[]const u8 {
    return Dir.path.dirname(executable_path);
}

pub fn detectKind() release.Kind {
    var executable_dir_buffer: [Dir.max_path_bytes]u8 = undefined;
    const executable_dir = win32.selfExecutableDirPath(&executable_dir_buffer) catch |err| {
        slog.warn("Failed to find the exe's folder, so updating it as a portable copy: {}", .{err});
        return .portable;
    };
    var install_path_buffer: [Dir.max_path_bytes]u8 = undefined;
    var size: win32.DWORD = install_path_buffer.len;
    const result = win32.RegGetValueA(win32.HKEY_CURRENT_USER, UNINSTALL_KEY, INSTALL_PATH_VALUE, win32.RRF_RT_REG_SZ, null, &install_path_buffer, &size);
    if (result != win32.ERROR_SUCCESS) {
        if (result != win32.ERROR_FILE_NOT_FOUND) slog.warn("Failed to read where the installer put the app, so updating as a portable copy: error {d}", .{result});
        return .portable;
    }
    const install_path = std.mem.sliceTo(&install_path_buffer, 0);
    return if (release.isSameFolder(install_path, executable_dir)) .installed else .portable;
}

pub fn extract(_: std.Io, unpacked: Dir, reader: *std.Io.File.Reader) !void {
    try std.zip.extract(unpacked, reader, .{ .allow_backslashes = true });
}

pub fn moveFile(_: std.Io, from: [:0]const u8, to: [:0]const u8) !void {
    if (!win32.toBool(win32.MoveFileExA(from, to, 0))) return error.MoveFileFailed;
}
