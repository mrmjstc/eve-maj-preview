//! macOS's installed fonts: CoreText finds the face a font setting names, whose file is read whole.
const std = @import("std");
const fonts = @import("../fonts.zig");
const system_fonts = @import("../system_fonts.zig");
const log = @import("../../log.zig");

const FontFile = system_fonts.FontFile;
const slog = log.Scoped("system_fonts");

/// A collection header's tag, version and face count, before its faces' offsets.
const COLLECTION_HEADER_LENGTH = 12;
/// An sfnt's offset table, before its table records.
const OFFSET_TABLE_LENGTH = 12;
const TABLE_RECORD_LENGTH = 16;
/// The versions an sfnt FreeType reads starts with: TrueType's two and CFF's.
const SFNT_TAGS = [_]*const [4]u8{ "\x00\x01\x00\x00", "true", "OTTO" };

/// Laid out as native/services.h does, its buffers freed with free.
const Match = extern struct {
    data: [*]u8,
    data_length: usize,
    name_table: [*]u8,
    name_table_length: usize,
};

extern fn services_find_font(name: [*]const u8, name_length: usize, is_bold: bool, is_italic: bool, font: *Match) c_int;

pub fn find(allocator: std.mem.Allocator, name: []const u8, weight: fonts.FontWeight) !?FontFile {
    var match: Match = undefined;
    switch (services_find_font(name.ptr, name.len, weight.isBold(), weight.isItalic(), &match)) {
        0 => return null,
        1 => {},
        else => return error.ReadFontFailed,
    }
    defer std.c.free(match.data);
    defer std.c.free(match.name_table);
    const data = match.data[0..match.data_length];
    const face_index: u32 = if (std.mem.startsWith(u8, data, "ttcf"))
        faceWithNames(data, match.name_table[0..match.name_table_length]) orelse blk: {
            slog.warn("Failed to find font '{s}' in its collection, so its first face is drawn", .{name});
            break :blk 0;
        }
    else if (isSfnt(data))
        0
    else {
        slog.warn("Failed to use font '{s}': its file is in a format that can't be drawn", .{name});
        return null;
    };
    return .{ .data = try allocator.dupe(u8, data), .face_index = face_index };
}

fn isSfnt(data: []const u8) bool {
    for (SFNT_TAGS) |tag| {
        if (std.mem.startsWith(u8, data, tag)) return true;
    }
    return false;
}

/// The face of `collection`, a whole .ttc file, whose 'name' table is `names`; CoreText gives no face number.
fn faceWithNames(collection: []const u8, names: []const u8) ?u32 {
    if (names.len == 0 or collection.len < COLLECTION_HEADER_LENGTH) return null;
    const face_count = std.mem.readInt(u32, collection[8..12], .big);
    for (0..face_count) |index| {
        const record = COLLECTION_HEADER_LENGTH + index * 4;
        if (record + 4 > collection.len) return null;
        const offset = std.mem.readInt(u32, collection[record..][0..4], .big);
        const table = nameTable(collection, offset) orelse continue;
        if (std.mem.eql(u8, table, names)) return @intCast(index);
    }
    return null;
}

/// The 'name' table of the face whose table directory is at `face_offset`; null if it runs past the file.
fn nameTable(collection: []const u8, face_offset: u32) ?[]const u8 {
    if (face_offset > collection.len or collection.len - face_offset < OFFSET_TABLE_LENGTH) return null;
    const face = collection[face_offset..];
    const table_count = std.mem.readInt(u16, face[4..6], .big);
    for (0..table_count) |index| {
        const record_start = OFFSET_TABLE_LENGTH + index * TABLE_RECORD_LENGTH;
        if (record_start + TABLE_RECORD_LENGTH > face.len) return null;
        const record = face[record_start..][0..TABLE_RECORD_LENGTH];
        if (!std.mem.eql(u8, record[0..4], "name")) continue;
        // Offsets count from the file's start, not the face's.
        const offset = std.mem.readInt(u32, record[8..12], .big);
        const length = std.mem.readInt(u32, record[12..16], .big);
        if (offset > collection.len or collection.len - offset < length) return null;
        return collection[offset..][0..length];
    }
    return null;
}

const testing = std.testing;

/// Two faces at 20 and 48, each with a 'name' table record alone, naming "one" at 76 and "two" at 79.
fn testCollection() [82]u8 {
    var bytes: [82]u8 = @splat(0);
    @memcpy(bytes[0..4], "ttcf");
    bytes[11] = 2;
    bytes[15] = 20;
    bytes[19] = 48;
    for ([_]usize{ 20, 48 }, [_]u8{ 76, 79 }) |face, offset| {
        bytes[face + 5] = 1;
        @memcpy(bytes[face + 12 ..][0..4], "name");
        bytes[face + 23] = offset;
        bytes[face + 27] = 3;
    }
    @memcpy(bytes[76..], "onetwo");
    return bytes;
}

test "faceWithNames finds the face holding that name table" {
    const collection = testCollection();
    try testing.expectEqual(1, faceWithNames(&collection, "two"));
    try testing.expectEqual(0, faceWithNames(&collection, "one"));
}

test "faceWithNames is null for a name no face has, or tables cut off" {
    const collection = testCollection();
    try testing.expectEqual(null, faceWithNames(&collection, "six"));
    try testing.expectEqual(null, faceWithNames(&collection, ""));
    try testing.expectEqual(null, faceWithNames(collection[0..80], "two"));
}

test "isSfnt takes TrueType and CFF fonts only" {
    try testing.expect(isSfnt("\x00\x01\x00\x00rest"));
    try testing.expect(isSfnt("OTTOrest"));
    try testing.expect(!isSfnt("\x00\x00\x01\x00rest"));
}
