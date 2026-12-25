//! Finding which face of a font collection a font is, from its own table directory; no I/O.
const std = @import("std");

/// An sfnt's offset table, before its table records.
pub const OFFSET_TABLE_LENGTH = 12;
const TABLE_RECORD_LENGTH = 16;
/// A collection header's tag, version and face count, before its faces' offsets.
const COLLECTION_HEADER_LENGTH = 12;

/// The length of the table directory `offset_table` starts, or null if it's too short to say.
pub fn directoryLength(offset_table: []const u8) ?usize {
    if (offset_table.len < OFFSET_TABLE_LENGTH) return null;
    const table_count = std.mem.readInt(u16, offset_table[4..6], .big);
    return OFFSET_TABLE_LENGTH + @as(usize, table_count) * TABLE_RECORD_LENGTH;
}

/// The face of `collection`, a whole .ttc file, whose table directory is `directory`; null if none is.
pub fn faceIndex(collection: []const u8, directory: []const u8) ?u32 {
    if (collection.len < COLLECTION_HEADER_LENGTH or !std.mem.eql(u8, collection[0..4], "ttcf")) return null;
    const face_count = std.mem.readInt(u32, collection[8..12], .big);
    for (0..face_count) |index| {
        const record = COLLECTION_HEADER_LENGTH + index * 4;
        if (record + 4 > collection.len) return null;
        const offset = std.mem.readInt(u32, collection[record..][0..4], .big);
        if (offset > collection.len or collection.len - offset < directory.len) continue;
        if (std.mem.eql(u8, collection[offset..][0..directory.len], directory)) return @intCast(index);
    }
    return null;
}

const testing = std.testing;

/// Two faces, bare offset tables at 20 and 32, naming `first_tables` and `second_tables` tables.
fn testCollection(first_tables: u8, second_tables: u8) [44]u8 {
    var bytes: [44]u8 = @splat(0);
    @memcpy(bytes[0..4], "ttcf");
    bytes[11] = 2;
    bytes[15] = 20;
    bytes[19] = 32;
    bytes[20 + 5] = first_tables;
    bytes[32 + 5] = second_tables;
    return bytes;
}

test "directoryLength counts the offset table and one record a table" {
    var offset_table: [12]u8 = @splat(0);
    offset_table[5] = 3;
    try testing.expectEqual(12 + 3 * 16, directoryLength(&offset_table));
    try testing.expectEqual(null, directoryLength(offset_table[0..11]));
}

test "faceIndex finds the face whose directory matches" {
    const collection = testCollection(1, 2);
    try testing.expectEqual(1, faceIndex(&collection, collection[32..44]));
    try testing.expectEqual(0, faceIndex(&collection, collection[20..32]));
}

test "faceIndex is null for a font that isn't a collection, or a directory no face has" {
    const collection = testCollection(1, 2);
    var other: [12]u8 = @splat(0);
    other[5] = 9;
    try testing.expectEqual(null, faceIndex(&collection, &other));
    try testing.expectEqual(null, faceIndex(collection[20..], collection[20..32]));
}

test "faceIndex skips a face whose offset runs past the file" {
    var collection = testCollection(1, 2);
    collection[19] = 40;
    try testing.expectEqual(null, faceIndex(&collection, collection[32..44]));
}
