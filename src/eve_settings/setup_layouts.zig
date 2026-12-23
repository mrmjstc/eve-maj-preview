//! The window layout a copy rule's source has on each monitor setup: which one a changed layout belongs to, when to put another back, and the files that keep them.
const std = @import("std");
const atomic_file = @import("../platform/atomic_file.zig");
const files = @import("../config/files.zig");
const monitor_setups = @import("../config/monitor_setups.zig");
const copy_memory = @import("copy_memory.zig");
const layout = @import("layout.zig");
const marshal = @import("marshal.zig");
const running_clients = @import("running_clients.zig");
const settings_file = @import("settings_file.zig");
const log = @import("../log.zig");

const CharacterId = running_clients.CharacterId;
const Fingerprint = layout.Fingerprint;
const HeldLayout = copy_memory.HeldLayout;
const SetupId = monitor_setups.SetupId;
const slog = log.Scoped("layout_copy");

const EXTENSION = ".dat";
/// Added to a file that can't be read, so nothing saves over it.
const DAMAGED_EXTENSION = ".bak";
/// A dash, a setup's 16 hex digits, and EXTENSION.
const SUFFIX_LENGTH = 1 + 16 + EXTENSION.len;

/// The monitors a pass works for.
pub const Current = union(enum) {
    /// Places aren't kept per monitor setup, so neither are layouts.
    off,
    /// Not recognized yet, so nothing is kept or put back.
    unknown,
    known: SetupId,
};

/// What to do about a source's layout, in this order.
pub const Step = struct {
    /// The setup to keep the layout for; null if it hasn't changed.
    keep_for: ?SetupId,
    next: Next,
};

pub const Next = enum {
    /// It's the current setup's already.
    done,
    /// Put the current setup's kept layout back, once no client may write the file.
    restore,
    /// Count it as the current setup's, once no client may write the file: one still running may yet be back on the old monitors.
    adopt,
};

/// `held`: null if the source's layout was never looked at.
/// `has_kept`: whether a layout is kept for `current`.
pub fn decide(held: ?HeldLayout, fingerprint: Fingerprint, current: SetupId, has_kept: bool) Step {
    const previous = held orelse return .{ .keep_for = current, .next = .done };
    const has_changed = !std.mem.eql(u8, &previous.fingerprint, &fingerprint);
    // A client that ran on the old monitors may close on the new ones; with nothing kept for those, what it saved is their first layout.
    const owner = if (has_changed and !has_kept) current else previous.setup;
    return .{
        .keep_for = if (has_changed) owner else null,
        .next = if (owner.eql(current)) .done else if (has_kept) .restore else .adopt,
    };
}

/// The same in each of the server's EVE settings profiles, as the source may play with any; in `arena`.
pub fn sourceKey(arena: std.mem.Allocator, server: []const u8, source: CharacterId) ![]const u8 {
    return arena.print("{s}-{d}", .{ server, @backingInt(source) });
}

pub fn isKept(arena: std.mem.Allocator, io: std.Io, source_key: []const u8, setup: SetupId) !bool {
    std.Io.Dir.cwd().access(io, try pathOf(arena, source_key, setup), .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

/// Keeps the window layout of `settings`, replacing the setup's last one; `arena` is for scratch.
pub fn keep(arena: std.mem.Allocator, io: std.Io, source_key: []const u8, setup: SetupId, settings: marshal.Dict) !void {
    const content = try marshal.encode(arena, .{ .dict = try layout.extract(arena, .windows, settings) });
    try files.createDirIfMissing(io, files.SETUP_LAYOUTS_DIR);
    try atomic_file.write(arena, io, try pathOf(arena, source_key, setup), content);
}

/// In `arena`; null if there's none, or it's damaged, which is logged and set aside.
pub fn read(arena: std.mem.Allocator, io: std.Io, source_key: []const u8, setup: SetupId) !?marshal.Dict {
    const cwd = std.Io.Dir.cwd();
    const path = try pathOf(arena, source_key, setup);
    const content = cwd.readFileAlloc(io, path, arena, .limited(settings_file.MAX_SIZE)) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    return settings_file.parse(arena, content) catch |err| {
        if (err == error.OutOfMemory) return err;
        const damaged_path = try arena.print("{s}" ++ DAMAGED_EXTENSION, .{path});
        slog.err("Failed to read the window layout kept in '{s}', so it's set aside as '{s}': {}", .{ path, damaged_path, err });
        try cwd.rename(path, cwd, damaged_path, io);
        return null;
    };
}

/// Deletes every source's layout for `setup`; logs its own failures.
pub fn forgetSetup(io: std.Io, setup: SetupId) void {
    var dir = std.Io.Dir.cwd().openDir(io, files.SETUP_LAYOUTS_DIR, .{ .iterate = true }) catch |err| {
        if (err != error.FileNotFound) slog.err("Failed to open '{s}' to drop a monitor setup's window layouts: {}", .{ files.SETUP_LAYOUTS_DIR, err });
        return;
    };
    defer dir.close(io);
    var it = dir.iterate();
    while (true) {
        const entry = it.next(io) catch |err| {
            slog.err("Failed to list '{s}' to drop a monitor setup's window layouts: {}", .{ files.SETUP_LAYOUTS_DIR, err });
            return;
        } orelse return;
        if (entry.kind != .file or !isFor(entry.name, setup)) continue;
        dir.deleteFile(io, entry.name) catch |err| slog.err("Failed to delete the window layout '{s}': {}", .{ entry.name, err });
    }
}

/// In `arena`.
fn pathOf(arena: std.mem.Allocator, source_key: []const u8, setup: SetupId) ![]const u8 {
    var buffer: [SUFFIX_LENGTH]u8 = undefined;
    return arena.print("{s}/{s}{s}", .{ files.SETUP_LAYOUTS_DIR, source_key, suffixOf(&buffer, setup) });
}

fn isFor(file_name: []const u8, setup: SetupId) bool {
    var buffer: [SUFFIX_LENGTH]u8 = undefined;
    return std.mem.endsWith(u8, file_name, suffixOf(&buffer, setup));
}

/// What a setup's file names end in.
fn suffixOf(buffer: *[SUFFIX_LENGTH]u8, setup: SetupId) []const u8 {
    return std.mem.print(buffer, "-{x:0>16}" ++ EXTENSION, .{setup.value}) catch unreachable;
}

const testing = std.testing;

const DESK: SetupId = .{ .value = 1 };
const LAPTOP: SetupId = .{ .value = 2 };

fn testHeld(setup: SetupId, layout_number: u8) HeldLayout {
    return .{ .setup = setup, .fingerprint = @splat(layout_number) };
}

fn expectStep(keep_for: ?SetupId, next: Next, step: Step) !void {
    try testing.expectEqualDeep(Step{ .keep_for = keep_for, .next = next }, step);
}

test "a layout looked at for the first time is the current setup's" {
    try expectStep(DESK, .done, decide(null, @splat(1), DESK, false));
    try expectStep(DESK, .done, decide(null, @splat(1), DESK, true));
}

test "a layout changed on the same monitors replaces the one kept for them" {
    try expectStep(null, .done, decide(testHeld(DESK, 1), @splat(1), DESK, true));
    try expectStep(DESK, .done, decide(testHeld(DESK, 1), @splat(2), DESK, true));
}

test "other monitors get their kept layout back, and the old ones what a client saved since" {
    try expectStep(null, .restore, decide(testHeld(DESK, 1), @splat(1), LAPTOP, true));
    try expectStep(DESK, .restore, decide(testHeld(DESK, 1), @splat(2), LAPTOP, true));
}

test "monitors with no layout yet start from the last one, and keep the first change to it" {
    try expectStep(null, .adopt, decide(testHeld(DESK, 1), @splat(1), LAPTOP, false));
    try expectStep(LAPTOP, .done, decide(testHeld(DESK, 1), @splat(2), LAPTOP, false));
}

test "a kept layout's file is named for its source and setup, and only its setup's are dropped" {
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    const key = try sourceKey(arena.allocator(), "tranquility", @fromBackingInt(90000001));
    const path = try pathOf(arena.allocator(), key, .{ .value = 0xAB });
    try testing.expectEqualStrings(files.SETUP_LAYOUTS_DIR ++ "/tranquility-90000001-00000000000000ab.dat", path);
    try testing.expect(isFor(path, .{ .value = 0xAB }));
    try testing.expect(!isFor(path, .{ .value = 0xB }));
    try testing.expect(!isFor("tranquility-90000001-00000000000000ab.dat.bak", .{ .value = 0xAB }));
}
