//! Windows' side of registering the evemajpreview:// handler: the current user's URL class in the registry.
const std = @import("std");
const win32 = @import("win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("protocol_handler");

/// HKCU rather than HKEY_CLASSES_ROOT: the latter falls back to HKLM for new keys, which requires admin rights.
const CLASS_KEY = "Software\\Classes\\evemajpreview";
const COMMAND_KEY = CLASS_KEY ++ "\\shell\\open\\command";
/// The executable's path plus the quoted arguments around it.
const COMMAND_SIZE = std.Io.Dir.max_path_bytes + 32;

pub fn apply(_: std.mem.Allocator, _: std.Io, is_enabled: bool) void {
    var command_buffer: [COMMAND_SIZE]u8 = undefined;
    const command = openCommand(&command_buffer) catch |err| {
        slog.warn("Failed to build the protocol handler command: {}", .{err});
        return;
    };
    if (!is_enabled) return removeIfRegisteredAs(command);
    if (isRegisteredAs(command)) {
        slog.debug("Protocol handler already registered", .{});
        return;
    }

    slog.info("Protocol handler missing or registered to another path, registering", .{});
    register(command);
}

/// `"<this exe>" --protocol "%1"`, borrowed from `buffer`.
fn openCommand(buffer: *[COMMAND_SIZE]u8) ![:0]const u8 {
    var executable_path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const executable_path = try win32.selfExecutablePath(&executable_path_buffer);
    return std.mem.printSentinel(buffer, "\"{s}\" --protocol \"%1\"", .{executable_path}, 0);
}

fn isRegisteredAs(command: []const u8) bool {
    var registered_buffer: [COMMAND_SIZE]u8 = undefined;
    var size: win32.DWORD = registered_buffer.len;
    const result = win32.RegGetValueA(win32.HKEY_CURRENT_USER, COMMAND_KEY, null, win32.RRF_RT_REG_SZ, null, &registered_buffer, &size);
    if (result != win32.ERROR_SUCCESS) {
        if (result != win32.ERROR_FILE_NOT_FOUND) slog.warn("Failed to read the protocol handler 'HKCU\\{s}': error {d}", .{ COMMAND_KEY, result });
        return false;
    }
    // `size` counts the terminator.
    return std.mem.eql(u8, registered_buffer[0..size -| 1], command);
}

/// Another copy's handler stays, so its links keep working.
fn removeIfRegisteredAs(command: []const u8) void {
    if (!isRegisteredAs(command)) return;
    const result = win32.RegDeleteTreeA(win32.HKEY_CURRENT_USER, CLASS_KEY);
    if (result != win32.ERROR_SUCCESS) {
        slog.warn("Failed to remove the protocol handler 'HKCU\\{s}': error {d}", .{ CLASS_KEY, result });
        return;
    }
    slog.info("Removed the protocol handler", .{});
}

/// Stops at the first value that can't be written, which setValue logs.
fn register(command: [:0]const u8) void {
    if (!setValue(CLASS_KEY, null, "URL:EVE-Maj Preview Protocol")) return;
    if (!setValue(CLASS_KEY, "URL Protocol", "")) return;
    if (!setValue(COMMAND_KEY, null, command)) return;
    slog.info("Protocol handler registered: {s}", .{command});
}

/// Creates `key_path` under HKCU if needed; false, logged, if it can't be written.
fn setValue(comptime key_path: [:0]const u8, value_name: ?win32.LPCSTR, value: [:0]const u8) bool {
    var key: win32.HKEY = undefined;
    var result = win32.RegCreateKeyExA(win32.HKEY_CURRENT_USER, key_path, 0, null, win32.REG_OPTION_NON_VOLATILE, win32.KEY_WRITE, null, &key, null);
    if (result != win32.ERROR_SUCCESS) {
        slog.err("Failed to create registry key 'HKCU\\{s}': error {d}", .{ key_path, result });
        return false;
    }
    defer _ = win32.RegCloseKey(key);

    // REG_SZ data includes its terminator.
    result = win32.RegSetValueExA(key, value_name, 0, win32.REG_SZ, value.ptr, @intCast(value.len + 1));
    if (result != win32.ERROR_SUCCESS) {
        slog.err("Failed to set a value under 'HKCU\\{s}': error {d}", .{ key_path, result });
        return false;
    }
    return true;
}
