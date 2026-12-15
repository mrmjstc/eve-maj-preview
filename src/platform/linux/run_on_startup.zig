//! Linux's side of starting the app at login: an XDG autostart entry, which desktops run as the session starts.
const std = @import("std");
const desktop_entry = @import("desktop_entry.zig");
const desktop_files = @import("desktop_files.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("run_on_startup");

pub const STARTS_WITH_WINDOWS = false;

pub fn apply(allocator: std.mem.Allocator, io: std.Io, is_enabled: bool) void {
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const entry_path = desktop_files.path(&path_buffer, .config, "autostart/" ++ desktop_entry.AUTOSTART_NAME) catch |err| {
        slog.err("Failed to find the autostart folder: {}", .{err});
        return;
    } orelse {
        slog.err("Failed to find the autostart folder: HOME isn't set", .{});
        return;
    };
    if (!is_enabled) {
        const removed = desktop_files.remove(io, entry_path) catch |err| {
            slog.err("Failed to remove the autostart entry '{s}': {}", .{ entry_path, err });
            return;
        };
        if (removed) slog.info("Removed the autostart entry '{s}'", .{entry_path});
        return;
    }

    var program_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const program = desktop_files.programPath(io, &program_buffer) catch |err| {
        slog.err("Failed to find the executable for the autostart entry: {}", .{err});
        return;
    };
    var entry_buffer: [desktop_files.MAX_ENTRY_LENGTH]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&entry_buffer);
    desktop_entry.writeAutostart(&writer, program) catch |err| {
        slog.err("Failed to write the autostart entry for '{s}': {}", .{ program, err });
        return;
    };
    // Every launch too, so an entry left pointing at a moved executable follows it.
    const changed = desktop_files.saveIfChanged(allocator, io, entry_path, writer.buffered()) catch |err| {
        slog.err("Failed to save the autostart entry '{s}': {}", .{ entry_path, err });
        return;
    };
    if (changed) slog.info("Saved the autostart entry '{s}'", .{entry_path});
}
