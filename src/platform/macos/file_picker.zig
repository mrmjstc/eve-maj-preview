//! Folder and file pickers: macOS's open panel, shown by the main thread while the asking thread waits.
const std = @import("std");
const file_picker = @import("../file_picker.zig");

const Request = file_picker.Request;

/// Far past any filter the app asks for.
const MAX_EXTENSIONS_LENGTH = 256;

/// `extensions`: ';' separated, empty to pick a folder. `path` is freed with free.
extern fn services_pick_path(title: [*]const u8, title_length: usize, extensions: [*]const u8, extensions_length: usize, start_folder: [*]const u8, start_folder_length: usize, owner_window_number: usize, path: *[*]u8, path_length: *usize) c_int;

pub fn isAvailable() bool {
    return true;
}

pub fn show(allocator: std.mem.Allocator, _: std.Io, request: Request) !?[]const u8 {
    var extensions_buffer: [MAX_EXTENSIONS_LENGTH]u8 = undefined;
    const extensions = if (request.filter) |filter| try writeExtensions(&extensions_buffer, filter.spec) else "";
    const start_folder = request.start_folder orelse "";
    const owner = if (request.owner) |window| window.toInt() else 0;
    var path: [*]u8 = undefined;
    var length: usize = 0;
    return switch (services_pick_path(request.title.ptr, request.title.len, extensions.ptr, extensions.len, start_folder.ptr, start_folder.len, owner, &path, &length)) {
        0 => null,
        1 => picked: {
            defer std.c.free(path);
            break :picked try allocator.dupe(u8, path[0..length]);
        },
        else => error.PickerFailed,
    };
}

/// "*.wav;*.mp3" as "wav;mp3", the panel taking bare extensions; a pattern of any other shape is refused.
fn writeExtensions(buffer: []u8, spec: []const u8) ![]const u8 {
    var writer: std.Io.Writer = .fixed(buffer);
    var patterns = std.mem.tokenizeScalar(u8, spec, ';');
    while (patterns.next()) |pattern| {
        const extension = std.mem.cutPrefix(u8, pattern, "*.") orelse return error.InvalidFilter;
        if (extension.len == 0 or std.mem.findScalar(u8, extension, '*') != null) return error.InvalidFilter;
        if (writer.end > 0) try writer.writeByte(';');
        try writer.writeAll(extension);
    }
    if (writer.end == 0) return error.InvalidFilter;
    return writer.buffered();
}

const testing = std.testing;

test "writeExtensions strips the wildcard from each pattern" {
    var buffer: [32]u8 = undefined;
    try testing.expectEqualStrings("wav;mp3", try writeExtensions(&buffer, "*.wav;*.mp3"));
    try testing.expectEqualStrings("json", try writeExtensions(&buffer, "*.json"));
}

test "writeExtensions refuses patterns the panel can't filter by" {
    var buffer: [32]u8 = undefined;
    try testing.expectError(error.InvalidFilter, writeExtensions(&buffer, "*.*"));
    try testing.expectError(error.InvalidFilter, writeExtensions(&buffer, "log_*"));
    try testing.expectError(error.InvalidFilter, writeExtensions(&buffer, ""));
}
