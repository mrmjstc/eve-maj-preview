//! Linux's side of registering the evemajpreview:// handler: a hidden desktop entry for the link type, made its default through xdg-mime.
const std = @import("std");
const desktop_entry = @import("desktop_entry.zig");
const child_process = @import("child_process.zig");
const desktop_files = @import("desktop_files.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("protocol_handler");

/// Longest mimeapps.list read; past this the handler is set again.
const MAX_MIMEAPPS_LENGTH = 256 * 1024;
/// How long xdg-mime and update-desktop-database may take before they're killed.
const CHILD_TIMEOUT_MS = 5000;

pub fn apply(allocator: std.mem.Allocator, io: std.Io, is_enabled: bool) void {
    var entry_path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const entry_path = desktop_files.path(&entry_path_buffer, .data, "applications/" ++ desktop_entry.URL_HANDLER_NAME) catch |err| {
        slog.warn("Failed to find the applications folder for the protocol handler: {}", .{err});
        return;
    } orelse {
        slog.warn("Failed to find the applications folder for the protocol handler: HOME isn't set", .{});
        return;
    };
    var program_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const program = desktop_files.programPath(io, &program_buffer) catch |err| {
        slog.warn("Failed to find the executable for the protocol handler: {}", .{err});
        return;
    };
    var entry_buffer: [desktop_files.MAX_ENTRY_LENGTH]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&entry_buffer);
    desktop_entry.writeUrlHandler(&writer, program) catch |err| {
        slog.warn("Failed to write the protocol handler for '{s}': {}", .{ program, err });
        return;
    };
    if (!is_enabled) return removeIfHolds(io, entry_path, writer.buffered());
    // Rewritten when the executable moved, so the handler follows it.
    const changed = desktop_files.saveIfChanged(allocator, io, entry_path, writer.buffered()) catch |err| {
        slog.warn("Failed to save the protocol handler '{s}': {}", .{ entry_path, err });
        return;
    };
    if (!changed and isDefault(allocator, io)) {
        slog.debug("Protocol handler already registered", .{});
        return;
    }

    slog.info("Protocol handler missing or registered to another path, registering", .{});
    // Some desktops find a scheme's handlers only through this cache.
    if (std.Io.Dir.path.dirname(entry_path)) |folder| runQuietly(io, &.{ "update-desktop-database", folder });
    const argv = [_][]const u8{ "xdg-mime", "default", desktop_entry.URL_HANDLER_NAME, desktop_entry.URL_SCHEME_TYPE };
    child_process.runWithin(io, &argv, .{ .timeout_ms = CHILD_TIMEOUT_MS }) catch |err| {
        slog.warn("Failed to make '{s}' the default for {s} links: {}", .{ entry_path, desktop_entry.URL_SCHEME_TYPE, err });
        return;
    };
    slog.info("Protocol handler registered: {s}", .{entry_path});
}

/// Only an entry pointing at this executable, so another copy's handler keeps working.
fn removeIfHolds(io: std.Io, entry_path: []const u8, entry: []const u8) void {
    if (!desktop_files.holds(io, entry_path, entry)) return;
    _ = desktop_files.remove(io, entry_path) catch |err| {
        slog.warn("Failed to remove the protocol handler '{s}': {}", .{ entry_path, err });
        return;
    };
    slog.info("Removed the protocol handler '{s}'", .{entry_path});
}

/// Read from mimeapps.list rather than asked of xdg-mime, which takes a moment on every launch.
fn isDefault(allocator: std.mem.Allocator, io: std.Io) bool {
    var path_buffer: [std.Io.Dir.max_path_bytes]u8 = undefined;
    const found_path = desktop_files.path(&path_buffer, .config, "mimeapps.list") catch |err| {
        slog.debug("Failed to find mimeapps.list, so the protocol handler is registered again: {}", .{err});
        return false;
    };
    const mimeapps_path = found_path orelse return false;
    const mimeapps = std.Io.Dir.cwd().readFileAlloc(io, mimeapps_path, allocator, .limited(MAX_MIMEAPPS_LENGTH)) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => {
            slog.debug("Failed to read '{s}', so the protocol handler is registered again: {}", .{ mimeapps_path, err });
            return false;
        },
    };
    defer allocator.free(mimeapps);
    const default = desktop_entry.defaultApplication(mimeapps, desktop_entry.URL_SCHEME_TYPE) orelse return false;
    return std.mem.eql(u8, default, desktop_entry.URL_HANDLER_NAME);
}

/// For a step that helps but isn't needed, so a missing or failing program is only noted.
fn runQuietly(io: std.Io, argv: []const []const u8) void {
    child_process.runWithin(io, argv, .{ .timeout_ms = CHILD_TIMEOUT_MS }) catch |err| slog.debug("Failed to run '{s}': {}", .{ argv[0], err });
}
