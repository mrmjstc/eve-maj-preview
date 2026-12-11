//! Linux's matching files: every name in the folder, matched against the pattern as Windows would, ignoring case.
const std = @import("std");
const glob = @import("../../util/glob.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("matching_files");

/// The longest file name Linux allows.
pub const MAX_NAME_LENGTH = 255;

pub const MatchingFiles = struct {
    io: std.Io,
    dir: std.Io.Dir,
    iterator: std.Io.Dir.Iterator,
    /// Borrowed; the caller keeps it alive while listing.
    pattern: []const u8,

    pub fn open(allocator: std.mem.Allocator, io: std.Io, dir_path: []const u8, pattern: []const u8) ?MatchingFiles {
        _ = allocator;
        const dir = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch |err| {
            if (err != error.FileNotFound) slog.warn("Failed to list '{s}': {}", .{ dir_path, err });
            return null;
        };
        return .{ .io = io, .dir = dir, .iterator = dir.iterateAssumeFirstIteration(), .pattern = pattern };
    }

    pub fn close(self: *MatchingFiles) void {
        self.dir.close(self.io);
    }

    pub fn next(self: *MatchingFiles) ?[]const u8 {
        while (true) {
            const entry = self.iterator.next(self.io) catch |err| {
                slog.warn("Failed to list a folder's files: {}", .{err});
                return null;
            } orelse return null;
            if (entry.kind == .directory) continue;
            if (glob.matches(self.pattern, entry.name)) return entry.name;
        }
    }
};
