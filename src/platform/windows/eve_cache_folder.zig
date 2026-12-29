//! EVE's resource folder, from the registry value its launcher sets.
const std = @import("std");
const win32 = @import("win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("eve_cache_folder");

const EVE_KEY = "Software\\CCP\\EVEONLINE";
const FOLDER_VALUE = "CACHEFOLDER";
/// Past any path Windows' own programs can open.
const MAX_FOLDER_LENGTH = 1024;

pub fn find(arena: std.mem.Allocator) ![]const []const u8 {
    var folder_buffer: [MAX_FOLDER_LENGTH]u16 = undefined;
    var size: win32.DWORD = @sizeOf(@TypeOf(folder_buffer));
    const result = win32.RegGetValueW(
        win32.HKEY_CURRENT_USER,
        std.unicode.utf8ToUtf16LeStringLiteral(EVE_KEY),
        std.unicode.utf8ToUtf16LeStringLiteral(FOLDER_VALUE),
        win32.RRF_RT_REG_SZ,
        null,
        &folder_buffer,
        &size,
    );
    if (result != win32.ERROR_SUCCESS) {
        if (result != win32.ERROR_FILE_NOT_FOUND) slog.warn("Failed to read EVE's folder from 'HKCU\\{s}': error {d}", .{ EVE_KEY, result });
        return &.{};
    }
    // `size` is in bytes and counts the terminator.
    const folder = std.mem.sliceTo(folder_buffer[0 .. size / @sizeOf(u16)], 0);
    return arena.dupe([]const u8, &.{try std.unicode.utf16LeToUtf8Alloc(arena, folder)});
}
