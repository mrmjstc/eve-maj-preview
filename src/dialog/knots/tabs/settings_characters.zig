//! The characters and EVE settings profiles found on disk, as the EVE Settings tab names and lists them; main thread only, bar the scan thread.
const std = @import("std");
const clock = @import("../../../platform/clock.zig");
const mailbox_mod = @import("../../../platform/mailbox.zig");
const config = @import("../../../config.zig");
const copy_pass = @import("../../../eve_settings/copy_pass.zig");
const copy_plan = @import("../../../eve_settings/copy_plan.zig");
const running_clients = @import("../../../eve_settings/running_clients.zig");
const settings_file = @import("../../../eve_settings/settings_file.zig");
const background = @import("../../../util/background.zig");
const events = @import("../../../events.zig");
const host = @import("../host.zig");
const window_mod = @import("../window.zig");
const log = @import("../../../log.zig");

const CharacterId = running_clients.CharacterId;
const Folder = copy_plan.Folder;
const Owner = settings_file.Owner;
const Window = window_mod.Window;
const slog = log.Scoped("dialog_knots");

const ScanQueue = background.Queue(Scan, destroyScan);

/// Waits in a Scans until the main thread takes it.
pub const Scan = struct {
    allocator: std.mem.Allocator,
    /// Holds the rest.
    arena: std.heap.ArenaAllocator,
    folders: []const Folder = &.{},
    /// Everyone with settings in any of `folders`, sorted by name once taken.
    characters: []CharacterId = &.{},
    /// Logged.
    has_failed: bool = false,
    /// The next result, linked by the scans' queue.
    next: ?*Scan = null,

    pub fn destroy(self: *Scan) void {
        const allocator = self.allocator;
        self.arena.deinit();
        allocator.destroy(self);
    }

    /// Those whose name isn't known, in `arena`.
    pub fn unnamed(self: *const Scan, window: *Window, arena: std.mem.Allocator) ![]const CharacterId {
        var characters: std.ArrayList(CharacterId) = .empty;
        for (self.characters) |character| {
            if (try nameOf(window, arena, character) == null) try characters.append(arena, character);
        }
        return characters.items;
    }
};

/// Scans on a background thread, as reading EVE's folders can take long enough to freeze the window.
pub const Scans = struct {
    queue: ScanQueue = .{},
    /// From start until take has its result.
    is_scanning: bool = false,

    /// A scan still going frees what it finds.
    pub fn deinit(self: *Scans) void {
        self.queue.deinit();
    }

    /// While not scanning; the window draws a frame once it's done.
    pub fn start(self: *Scans, window: *Window) !void {
        const environ_map = config.environMap() orelse return error.EnvironmentNotLoaded;
        const mailbox = window.session.mailbox() orelse return error.MissingMailbox;
        const allocator = window.allocator;
        const scan = try allocator.create(Scan);
        errdefer allocator.destroy(scan);
        scan.* = .{ .allocator = allocator, .arena = .init(allocator) };
        try self.queue.start(allocator, scanThread, .{ window.session.appContext().io, environ_map, mailbox, scan });
        self.is_scanning = true;
    }

    /// The finished scan, which the caller destroys; null while there's none.
    pub fn take(self: *Scans, window: *Window) ?*Scan {
        const scan = self.queue.takeAll() orelse return null;
        self.is_scanning = false;
        sortByName(window, scan.characters) catch |err| slog.warn("Failed to sort the characters with EVE settings by name: {}", .{err});
        return scan;
    }
};

/// Its name, or its ID until that's known, in `arena`.
pub fn labelOf(window: *Window, arena: std.mem.Allocator, character: CharacterId) ![]const u8 {
    return try nameOf(window, arena, character) orelse try arena.print("{d}", .{@backingInt(character)});
}

/// "Pilot One, Pilot Two", in `arena`.
pub fn labelsOf(window: *Window, arena: std.mem.Allocator, characters: []const CharacterId) ![]const u8 {
    const labels = try arena.alloc([]const u8, characters.len);
    for (characters, labels) |character, *label| label.* = try labelOf(window, arena, character);
    return std.mem.join(arena, ", ", labels);
}

/// Whom the files in `owners` belong to, in `arena`: every character known to be on an account.
pub fn ownerLabels(window: *Window, arena: std.mem.Allocator, owners: []const Owner) ![]const u8 {
    var labels: std.array_hash_map.String(void) = .empty;
    for (owners) |owner| {
        switch (owner) {
            .character => |character| try labels.put(arena, try labelOf(window, arena, character), {}),
            .account => |account| {
                const accounts = &window.session.appContext().character_accounts.accounts;
                var is_known = false;
                for (accounts.keys(), accounts.values()) |character, character_account| {
                    if (character_account != account) continue;
                    is_known = true;
                    try labels.put(arena, try labelOf(window, arena, character), {});
                }
                if (!is_known) try labels.put(arena, try arena.print("{d}", .{@backingInt(account)}), {});
            },
        }
    }
    return std.mem.join(arena, ", ", labels.keys());
}

/// The characters logged in on `process_ids`, or EVE for a client at the login screen or still closing; in `arena`.
pub fn clientLabels(window: *Window, arena: std.mem.Allocator, process_ids: []const u32) ![]const u8 {
    var labels: std.array_hash_map.String(void) = .empty;
    for (process_ids) |process_id| {
        const label = for (window.session.appContext().scout.eveWindows()) |client| {
            if (client.process_id == process_id) break client.character_name;
        } else "EVE";
        try labels.put(arena, label, {});
    }
    return std.mem.join(arena, ", ", labels.keys());
}

fn nameOf(window: *Window, arena: std.mem.Allocator, character: CharacterId) !?[]const u8 {
    return window.session.appContext().character_ids.nameOf(arena, try arena.print("{d}", .{@backingInt(character)}));
}

/// Those known only by ID first, as digits sort before letters.
fn sortByName(window: *Window, characters: []CharacterId) !void {
    var arena_state: std.heap.ArenaAllocator = .init(window.allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    const Named = struct {
        character: CharacterId,
        label: []const u8,

        fn isBefore(_: void, first: @This(), second: @This()) bool {
            return std.ascii.lessThanIgnoreCase(first.label, second.label);
        }
    };
    const named = try arena.alloc(Named, characters.len);
    for (characters, named) |character, *entry| entry.* = .{ .character = character, .label = try labelOf(window, arena, character) };
    std.mem.sort(Named, named, {}, Named.isBefore);
    for (named, characters) |entry, *character| character.* = entry.character;
}

fn destroyScan(_: std.mem.Allocator, scan: *Scan) void {
    scan.destroy();
}

fn scanThread(run: ScanQueue.Run, io: std.Io, environ_map: *const std.process.Environ.Map, mailbox: mailbox_mod.Mailbox, scan: *Scan) void {
    const started_at: clock.Ticks = .now();
    if (readInto(scan, io, environ_map)) |_| {
        slog.debug("Found {d} character(s) in {d} EVE settings profile(s) in {d} ms", .{ scan.characters.len, scan.folders.len, clock.Ticks.now().elapsedSince(started_at) });
    } else |err| {
        slog.err("Failed to scan EVE settings profiles: {}", .{err});
        scan.has_failed = true;
    }
    run.push(scan);
    // `scan` belongs to the queue now, and the main thread may already have freed it.
    events.AppEvent.post(.{ .knots_command = @backingInt(host.Command.settings_scanned) }, mailbox) catch |err| {
        slog.warn("Failed to pass on the EVE settings profiles found, they wait for the window's next frame: {}", .{err});
    };
}

fn readInto(scan: *Scan, io: std.Io, environ_map: *const std.process.Environ.Map) !void {
    const arena = scan.arena.allocator();
    const folders = try copy_pass.findFolders(arena, io, environ_map);
    var characters: std.array_hash_map.Auto(CharacterId, void) = .empty;
    for (folders) |folder| {
        for (folder.characters) |file| try characters.put(arena, file.character, {});
    }
    scan.folders = folders;
    scan.characters = characters.keys();
}
