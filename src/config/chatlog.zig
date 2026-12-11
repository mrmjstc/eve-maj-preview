//! Chat and game log monitoring settings.
const std = @import("std");
const builtin = @import("builtin");
const win32 = @import("../platform/win32.zig");
const wine_documents = @import("../platform/linux/wine_documents.zig");
const wire = @import("wire.zig");
const ranges_mod = @import("ranges.zig");
const files = @import("files.zig");
const log = @import("../log.zig");

const slog = log.Scoped("config");

pub const Chatlog = struct {
    enabled: bool = false,
    chatlog_dir: []const u8 = "",
    gamelog_dir: []const u8 = "",
    poll_interval_ms: u32 = 250,
    idle_poll_threshold: u32 = 600,
    max_poll_multiplier: u8 = 1,

    pub const ranges = .{
        .poll_interval_ms = .{ 100, 5000 },
        .idle_poll_threshold = .{ 1, 1000 },
        .max_poll_multiplier = .{ 1, 8 },
    };

    pub fn validate(self: *Chatlog) void {
        ranges_mod.clamp(Chatlog, self);
    }

    /// From Global.finishLoading.
    pub fn warnUnreachableDirs(self: *const Chatlog, io: std.Io) void {
        if (!self.enabled) return;
        if (self.chatlog_dir.len == 0) {
            slog.warn("Chatlog monitoring enabled but chatlogDir is empty", .{});
        } else {
            std.Io.Dir.cwd().access(io, self.chatlog_dir, .{}) catch |err| {
                slog.warn("Failed to access chatlog directory '{s}': {}", .{ self.chatlog_dir, err });
            };
        }

        if (self.gamelog_dir.len == 0) {
            slog.warn("Chatlog monitoring enabled but gamelogDir is empty", .{});
        } else {
            std.Io.Dir.cwd().access(io, self.gamelog_dir, .{}) catch |err| {
                slog.warn("Failed to access gamelog directory '{s}': {}", .{ self.gamelog_dir, err });
            };
        }
    }

    pub const Wire = wire.Wire(Chatlog);

    /// Expands %VAR% in the log directories, and fills an empty one with EVE's default; on Windows, also gives them backslashes.
    pub fn fromWire(saved: Wire, allocator: std.mem.Allocator) !Chatlog {
        var config = try wire.fromWire(Chatlog, saved, allocator);
        errdefer wire.deinit(Chatlog, &config, allocator);
        replaceDir(allocator, &config.chatlog_dir, try expandDir(allocator, config.chatlog_dir));
        replaceDir(allocator, &config.gamelog_dir, try expandDir(allocator, config.gamelog_dir));

        if (config.chatlog_dir.len == 0 or config.gamelog_dir.len == 0) {
            const documents_dir = try eveDocumentsDir(allocator) orelse return config;
            defer allocator.free(documents_dir);
            if (config.chatlog_dir.len == 0) replaceDir(allocator, &config.chatlog_dir, try std.Io.Dir.path.join(allocator, &.{ documents_dir, "EVE", "logs", "Chatlogs" }));
            if (config.gamelog_dir.len == 0) replaceDir(allocator, &config.gamelog_dir, try std.Io.Dir.path.join(allocator, &.{ documents_dir, "EVE", "logs", "Gamelogs" }));
        }
        return config;
    }

    fn replaceDir(allocator: std.mem.Allocator, dir: *[]const u8, new_dir: []const u8) void {
        allocator.free(dir.*);
        dir.* = new_dir;
    }
};

/// The Documents folder EVE logs into: Windows' own, or a Wine or Proton prefix's on Linux; null if HOME isn't set there.
fn eveDocumentsDir(allocator: std.mem.Allocator) !?[]u8 {
    if (builtin.os.tag == .windows) return try documentsDir(allocator);
    const home = files.environmentVariable("HOME") orelse {
        slog.warn("Failed to find EVE's log folders: HOME isn't set", .{});
        return null;
    };
    return try wine_documents.find(allocator, .{ .home = home, .wine_prefix = files.environmentVariable("WINEPREFIX"), .user = files.environmentVariable("USER") });
}

/// Asks the shell, since OneDrive can redirect Documents; EVE logs wherever this resolves.
fn documentsDir(allocator: std.mem.Allocator) ![]u8 {
    return win32.getKnownFolderPath(allocator, win32.FOLDERID_Documents) catch |err| {
        slog.warn("Failed to resolve the Documents folder, falling back to USERPROFILE\\Documents: {}", .{err});
        const user_profile = files.environmentVariable("USERPROFILE") orelse {
            slog.warn("Failed to read USERPROFILE", .{});
            return error.MissingEnvironmentVariable;
        };
        return allocator.print("{s}\\Documents", .{user_profile});
    };
}

/// On Windows, forward slashes, which older profiles saved, become backslashes; caller owns the result.
fn expandDir(allocator: std.mem.Allocator, dir: []const u8) ![]u8 {
    const expanded = try files.expandEnvironmentVariables(allocator, dir);
    if (builtin.os.tag == .windows) std.mem.replaceScalar(u8, expanded, '/', '\\');
    return expanded;
}
