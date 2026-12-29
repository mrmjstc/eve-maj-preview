//! Windows' clipboard, holding text as UTF-16.
const std = @import("std");
const win32 = @import("win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("clipboard");

pub fn readText(allocator: std.mem.Allocator) ?[]u8 {
    if (!win32.toBool(win32.OpenClipboard(null))) {
        slog.warn("Failed to open the clipboard: error {d}", .{win32.GetLastError()});
        return null;
    }
    defer _ = win32.CloseClipboard();

    const handle = win32.GetClipboardData(win32.CF_UNICODETEXT) orelse return null;
    const locked = win32.GlobalLock(handle) orelse {
        slog.warn("Failed to lock the clipboard's text: error {d}", .{win32.GetLastError()});
        return null;
    };
    defer _ = win32.GlobalUnlock(handle);

    const text: [*:0]const u16 = @ptrCast(@alignCast(locked));
    return std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.span(text)) catch |err| {
        slog.err("Failed to copy the clipboard's text: {}", .{err});
        return null;
    };
}

pub fn setText(text: []const u8) bool {
    const unit_count = std.unicode.calcUtf16LeLen(text) catch return false;
    if (!win32.toBool(win32.OpenClipboard(null))) return false;
    defer _ = win32.CloseClipboard();

    const handle = win32.GlobalAlloc(win32.GMEM_MOVEABLE, (unit_count + 1) * @sizeOf(u16)) orelse return false;
    const locked = win32.GlobalLock(handle) orelse {
        _ = win32.GlobalFree(handle);
        return false;
    };
    const units: [*]u16 = @ptrCast(@alignCast(locked));
    _ = std.unicode.utf8ToUtf16Le(units[0..unit_count], text) catch {
        _ = win32.GlobalUnlock(handle);
        _ = win32.GlobalFree(handle);
        return false;
    };
    units[unit_count] = 0;
    _ = win32.GlobalUnlock(handle);

    _ = win32.EmptyClipboard();
    // The clipboard owns the memory once this succeeds, so it's freed only on failure.
    if (win32.SetClipboardData(win32.CF_UNICODETEXT, handle) == null) {
        _ = win32.GlobalFree(handle);
        return false;
    }
    return true;
}
