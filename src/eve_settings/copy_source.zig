//! The file a rule copies from: whether it changed since it was last read, and reading it only when its own client can't be writing it.
const std = @import("std");
const character_accounts = @import("character_accounts.zig");
const copy_memory = @import("copy_memory.zig");
const layout = @import("layout.zig");
const marshal = @import("marshal.zig");
const running_clients = @import("running_clients.zig");
const settings_file = @import("settings_file.zig");
const log = @import("../log.zig");

const AccountMap = character_accounts.AccountMap;
const FileStamp = copy_memory.FileStamp;
const Fingerprint = layout.Fingerprint;
const Memory = copy_memory.Memory;
const Owner = settings_file.Owner;
const slog = log.Scoped("layout_copy");

/// What finding a source needs besides the source itself.
pub const Finder = struct {
    /// Holds whatever is read.
    arena: std.mem.Allocator,
    io: std.Io,
    memory: *Memory,
    clients: *running_clients.Snapshot,
    accounts: *const AccountMap,

    /// `reads_while_in_use`: for a copy the user asked for, which takes what EVE last saved even while the source plays.
    pub fn find(self: *const Finder, part: layout.Part, owner: Owner, path: []const u8, reads_while_in_use: bool) !Found {
        const stamp = stampOf(self.io, path) catch |err| switch (err) {
            error.FileNotFound => return .missing,
            else => return err,
        };
        if (self.memory.sources.get(path)) |seen| {
            // Unchanged since it was read whole, so whether its client runs again doesn't matter.
            if (std.meta.eql(seen.stamp, stamp)) return .{ .known = .{ .part = part, .path = path, .stamp = stamp, .fingerprint = seen.fingerprint } };
        }
        if (!reads_while_in_use) {
            for (try self.clients.get()) |*client| {
                if (owner.mayBeWrittenBy(client, self.accounts)) return .in_use;
            }
        }
        const settings = try settings_file.read(self.arena, self.io, path);
        const fingerprint = try layout.fingerprint(self.arena, part, settings);
        if (!std.meta.eql(stamp, try stampOf(self.io, path))) return .in_use;
        try self.memory.setSource(path, .{ .stamp = stamp, .fingerprint = fingerprint });
        slog.debug("Read '{s}' to copy from it", .{path});
        return .{ .known = .{ .part = part, .path = path, .stamp = stamp, .fingerprint = fingerprint, .settings = settings } };
    }
};

pub const Found = union(enum) {
    known: Source,
    /// Its client may be about to save it, or is doing so.
    in_use,
    missing,
};

pub const Source = struct {
    part: layout.Part,
    /// Borrowed from find's caller.
    path: []const u8,
    stamp: FileStamp,
    fingerprint: Fingerprint,
    /// Null until read, which an unchanged source without a copy due never is.
    settings: ?marshal.Dict = null,

    /// Read into `arena` the first time; error.SourceChanged if it's no longer what was found.
    pub fn load(self: *Source, arena: std.mem.Allocator, io: std.Io) !marshal.Dict {
        if (self.settings) |settings| return settings;
        const settings = try settings_file.read(arena, io, self.path);
        const fingerprint = try layout.fingerprint(arena, self.part, settings);
        if (!std.meta.eql(self.stamp, try stampOf(io, self.path)) or !std.mem.eql(u8, &self.fingerprint, &fingerprint)) return error.SourceChanged;
        self.settings = settings;
        return settings;
    }
};

fn stampOf(io: std.Io, path: []const u8) !FileStamp {
    const stat = try std.Io.Dir.cwd().statFile(io, path, .{});
    return .{ .modified_at = std.math.lossyCast(i64, stat.mtime.nanoseconds), .size = stat.size };
}
