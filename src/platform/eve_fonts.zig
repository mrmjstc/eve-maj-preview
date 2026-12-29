//! EVE Sans Neue, the font EVE draws its windows in, read from the player's own install as it can't be bundled.
const std = @import("std");
const eve_cache_folder = @import("eve_cache_folder.zig");
const fonts = @import("fonts.zig");
const system_fonts = @import("system_fonts.zig");
const log = @import("../log.zig");

const Dir = std.Io.Dir;
const FontFile = system_fonts.FontFile;
const slog = log.Scoped("eve_fonts");

pub const FACE = "EVE Sans Neue";
/// The narrower face, which EVE's headings use.
pub const CONDENSED_FACE = "EVE Sans Neue Condensed";
/// Tranquility's client, in the cache folder; it lists every resource the client reads.
const RESOURCE_INDEX_PATH = "tq/resfileindex.txt";
/// Holds every client's resources, in the cache folder.
const RESOURCE_FOLDER = "ResFiles";
/// Far past the index's longest line.
const INDEX_BUFFER_SIZE = 64 * 1024;
/// Far past any of EVE's Latin faces, which run to about 45 KB.
const MAX_FONT_SIZE = 4 * 1024 * 1024;

pub fn isFace(name: []const u8) bool {
    return std.mem.eql(u8, name, FACE) or std.mem.eql(u8, name, CONDENSED_FACE);
}

/// `name` is one of this module's faces; null, logged, where no install has it.
pub fn find(allocator: std.mem.Allocator, name: []const u8, weight: fonts.Weight) !?FontFile {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();
    // Fonts are made while drawing, which has no Io of its own to lend.
    var threaded: std.Io.Threaded = .init_single_threaded;
    const io = threaded.io();

    const resource = resourceName(std.mem.eql(u8, name, CONDENSED_FACE), weight);
    const folders = try eve_cache_folder.find(arena);
    if (folders.len == 0) slog.warn("Failed to find EVE's folder, so '{s}' can't be read from it", .{name});
    for (folders) |folder| {
        const data = readResource(allocator, arena, io, folder, resource) catch |err| {
            slog.warn("Failed to read '{s}' from EVE's folder '{s}': {}", .{ resource, folder, err });
            continue;
        };
        return .{ .data = data, .face_index = 0 };
    }
    return null;
}

/// Caller owns it, in `allocator`; the paths go in `arena`.
fn readResource(allocator: std.mem.Allocator, arena: std.mem.Allocator, io: std.Io, folder: []const u8, resource: []const u8) ![]u8 {
    const index_file = try Dir.cwd().openFile(io, try Dir.path.join(arena, &.{ folder, RESOURCE_INDEX_PATH }), .{});
    defer index_file.close(io);
    var reader = index_file.reader(io, try arena.alloc(u8, INDEX_BUFFER_SIZE));
    while (try reader.interface.takeDelimiter('\n')) |line| {
        const path = indexedPath(line, resource) orelse continue;
        return Dir.cwd().readFileAlloc(io, try Dir.path.join(arena, &.{ folder, RESOURCE_FOLDER, path }), allocator, .limited(MAX_FONT_SIZE));
    }
    return error.MissingResource;
}

/// Where in RESOURCE_FOLDER an index line puts `resource`; null for another resource's line.
fn indexedPath(line: []const u8, resource: []const u8) ?[]const u8 {
    const rest = std.mem.cutPrefix(u8, line, resource) orelse return null;
    const fields = std.mem.cutPrefix(u8, rest, ",") orelse return null;
    return fields[0 .. std.mem.findScalar(u8, fields, ',') orelse return null];
}

fn resourceName(is_condensed: bool, weight: fonts.Weight) []const u8 {
    if (is_condensed) return switch (weight) {
        .regular => "res:/ui/fonts/evesansneue-condensed.otf",
        .bold => "res:/ui/fonts/evesansneue-condensedbold.otf",
        .italic => "res:/ui/fonts/evesansneue-condenseditalic.otf",
        .bold_italic => "res:/ui/fonts/evesansneue-condensedbolditalic.otf",
    };
    return switch (weight) {
        .regular => "res:/ui/fonts/evesansneue-regular.otf",
        .bold => "res:/ui/fonts/evesansneue-bold.otf",
        .italic => "res:/ui/fonts/evesansneue-italic.otf",
        .bold_italic => "res:/ui/fonts/evesansneue-bolditalic.otf",
    };
}

const testing = std.testing;

test "indexedPath reads a resource's own line and no other" {
    const line = "res:/ui/fonts/evesansneue-bold.otf,bc/bcf18b74b8808cb1_4bff95b9,4bff95b9,40884,27502";
    try testing.expectEqualStrings("bc/bcf18b74b8808cb1_4bff95b9", indexedPath(line, resourceName(false, .bold)).?);
    try testing.expectEqual(null, indexedPath(line, resourceName(false, .bold_italic)));
    try testing.expectEqual(null, indexedPath(line, resourceName(true, .regular)));
}

test "only EVE's own faces are read from its install" {
    try testing.expect(isFace(FACE));
    try testing.expect(isFace(CONDENSED_FACE));
    try testing.expect(!isFace(fonts.UI_FACE));
}
