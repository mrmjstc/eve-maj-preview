//! The general pasteboard's plain text.
const std = @import("std");
const log = @import("../../log.zig");

const slog = log.Scoped("clipboard");

extern fn services_clipboard_set(text: [*]const u8, text_length: usize) bool;
/// `text` is freed with free.
extern fn services_clipboard_copy(text: *[*]u8, text_length: *usize) bool;

pub fn setText(content: []const u8) bool {
    return services_clipboard_set(content.ptr, content.len);
}

pub fn readText(allocator: std.mem.Allocator) ?[]u8 {
    var text: [*]u8 = undefined;
    var length: usize = 0;
    if (!services_clipboard_copy(&text, &length)) return null;
    defer std.c.free(text);
    return allocator.dupe(u8, text[0..length]) catch |err| {
        slog.err("Failed to copy the pasted text: {}", .{err});
        return null;
    };
}
