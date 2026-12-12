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

    /// Whether either log folder is unset or doesn't exist.
    pub fn hasMissingDir(self: *const Chatlog, io: std.Io) bool {
        return !isDirPresent(io, self.chatlog_dir) or !isDirPresent(io, self.gamelog_dir);
    }

    /// Points each missing log folder at the Wine prefix process `process_id` logs into, once EVE has logged there; true if one changed.
    pub fn followClient(self: *Chatlog, allocator: std.mem.Allocator, io: std.Io, process_id: u32) !bool {
        if (builtin.os.tag == .windows) return false;
        const home = files.environmentVariable("HOME") orelse {
            slog.warn("Failed to follow a client's log folders: HOME isn't set", .{});
            return false;
        };
        const documents_dir = try wine_documents.findForProcess(allocator, process_id, home) orelse return false;
        defer allocator.free(documents_dir);
        const chatlog_changed = try followDir(allocator, io, &self.chatlog_dir, documents_dir, "Chatlogs");
        const gamelog_changed = try followDir(allocator, io, &self.gamelog_dir, documents_dir, "Gamelogs");
        return chatlog_changed or gamelog_changed;
    }

    fn followDir(allocator: std.mem.Allocator, io: std.Io, dir: *[]const u8, documents_dir: []const u8, name: []const u8) !bool {
        if (isDirPresent(io, dir.*)) return false;
        const client_dir = try std.Io.Dir.path.join(allocator, &.{ documents_dir, "EVE", "logs", name });
        if (std.mem.eql(u8, client_dir, dir.*)) {
            allocator.free(client_dir);
            return false;
        }
        replaceDir(allocator, dir, client_dir);
        return true;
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

fn isDirPresent(io: std.Io, path: []const u8) bool {
    if (path.len == 0) return false;
    std.Io.Dir.cwd().access(io, path, .{}) catch |err| {
        if (err != error.FileNotFound) slog.warn("Failed to check the log folder '{s}': {}", .{ path, err });
        return false;
    };
    return true;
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
