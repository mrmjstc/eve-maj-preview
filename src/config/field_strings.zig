//! Which string fields of a settings struct hold their default literal and which hold owned copies; no I/O.
const std = @import("std");

/// The default of string field `field` of `T`, or "" if it has none or defaults to null.
pub fn fieldDefault(comptime T: type, comptime field: []const u8) []const u8 {
    const F = @FieldType(T, field);
    const index = std.meta.fieldIndex(T, field).?;
    const default = @typeInfo(T).@"struct".field_attrs[index].defaultValue(F) orelse return "";
    return if (F == ?[]const u8) default orelse "" else default;
}

/// A field still holding its default points at a string literal.
pub fn isOwned(bytes: []const u8, default: []const u8) bool {
    return bytes.len > 0 and bytes.ptr != default.ptr;
}

/// Copies each non-default string into `allocator`, in optional fields, string lists and nested structs too; on failure every one is back at its default.
pub fn ownStrings(comptime Item: type, allocator: std.mem.Allocator, item: *Item) !void {
    if (@typeInfo(Item) != .@"struct") return;
    const borrowed = item.*;
    // Every string is reset before any is copied, so a failed copy frees only copies.
    resetStrings(Item, item);
    errdefer freeOwnedStrings(Item, allocator, item);
    try copyStrings(Item, allocator, item, borrowed);
}

/// Frees each string that ownStrings copied, and puts its field back to its default.
pub fn freeOwnedStrings(comptime Item: type, allocator: std.mem.Allocator, item: *Item) void {
    if (@typeInfo(Item) != .@"struct") return;
    const info = @typeInfo(Item).@"struct";
    inline for (info.field_names, info.field_types) |name, F| {
        const slot = &@field(item, name);
        if (F == []const u8) {
            if (isOwned(slot.*, fieldDefault(Item, name))) allocator.free(slot.*);
            slot.* = startValue(Item, name);
        } else if (F == ?[]const u8) {
            if (slot.*) |text| {
                if (isOwned(text, fieldDefault(Item, name))) allocator.free(text);
            }
            slot.* = startValue(Item, name);
        } else if (F == std.ArrayList([]const u8)) {
            for (slot.items) |text| allocator.free(text);
            slot.deinit(allocator);
            slot.* = .empty;
        } else if (@typeInfo(F) == .@"struct") {
            freeOwnedStrings(F, allocator, slot);
        }
    }
}

pub fn ListItem(comptime List: type) type {
    return @typeInfo(@FieldType(List, "items")).pointer.child;
}

/// What string field `field` of `T` holds before anything sets it: its default, else empty or null.
fn startValue(comptime T: type, comptime field: []const u8) @FieldType(T, field) {
    const F = @FieldType(T, field);
    const index = std.meta.fieldIndex(T, field).?;
    return @typeInfo(T).@"struct".field_attrs[index].defaultValue(F) orelse if (F == ?[]const u8) null else "";
}

/// Points every string at its default, without freeing anything.
fn resetStrings(comptime Item: type, item: *Item) void {
    const info = @typeInfo(Item).@"struct";
    inline for (info.field_names, info.field_types) |name, F| {
        if (F == []const u8 or F == ?[]const u8) {
            @field(item, name) = startValue(Item, name);
        } else if (F == std.ArrayList([]const u8)) {
            @field(item, name) = .empty;
        } else if (@typeInfo(F) == .@"struct") {
            resetStrings(F, &@field(item, name));
        }
    }
}

/// Fills `item`, reset by resetStrings, with copies of `borrowed`'s strings; a null or default one stays as it is.
fn copyStrings(comptime Item: type, allocator: std.mem.Allocator, item: *Item, borrowed: Item) !void {
    const info = @typeInfo(Item).@"struct";
    inline for (info.field_names, info.field_types) |name, F| {
        const source = @field(borrowed, name);
        const slot = &@field(item, name);
        if (F == []const u8) {
            if (isOwned(source, fieldDefault(Item, name))) slot.* = try allocator.dupe(u8, source);
        } else if (F == ?[]const u8) {
            slot.* = if (source) |text| (if (isOwned(text, fieldDefault(Item, name))) try allocator.dupe(u8, text) else text) else null;
        } else if (F == std.ArrayList([]const u8)) {
            try slot.ensureTotalCapacity(allocator, source.items.len);
            for (source.items) |text| slot.appendAssumeCapacity(try allocator.dupe(u8, text));
        } else if (@typeInfo(F) == .@"struct") {
            try copyStrings(F, allocator, slot, source);
        }
    }
}

const testing = std.testing;

const Sample = struct {
    name: []const u8 = "default name",
    note: []const u8 = "",
    label: ?[]const u8 = "default label",
    alias: ?[]const u8 = null,
    count: u32 = 0,
    section: Section = .{},
    tags: std.ArrayList([]const u8) = .empty,
};

const Section = struct {
    path: ?[]const u8 = null,
};

test "fieldDefault reads a string field's default, and an optional's" {
    try testing.expectEqualStrings("default name", fieldDefault(Sample, "name"));
    try testing.expectEqualStrings("default label", fieldDefault(Sample, "label"));
}

test "fieldDefault gives an empty string for an empty or null default" {
    try testing.expectEqualStrings("", fieldDefault(Sample, "note"));
    try testing.expectEqualStrings("", fieldDefault(Sample, "alias"));
}

test "isOwned tells a copy from the default literal it equals" {
    const sample: Sample = .{};
    try testing.expect(!isOwned(sample.name, fieldDefault(Sample, "name")));
    const copy = try testing.allocator.dupe(u8, sample.name);
    defer testing.allocator.free(copy);
    try testing.expect(isOwned(copy, fieldDefault(Sample, "name")));
}

test "isOwned treats an empty string as never owned" {
    try testing.expect(!isOwned("", fieldDefault(Sample, "name")));
}

test "ownStrings copies changed strings and leaves defaults pointing at their literal" {
    var item: Sample = .{ .note = "borrowed note" };
    try ownStrings(Sample, testing.allocator, &item);
    defer freeOwnedStrings(Sample, testing.allocator, &item);
    try testing.expectEqualStrings("borrowed note", item.note);
    try testing.expect(isOwned(item.note, fieldDefault(Sample, "note")));
    try testing.expect(!isOwned(item.name, fieldDefault(Sample, "name")));
}

test "freeOwnedStrings puts every string field back to its default" {
    var item: Sample = .{ .name = "custom name", .note = "custom note" };
    try ownStrings(Sample, testing.allocator, &item);
    freeOwnedStrings(Sample, testing.allocator, &item);
    try testing.expectEqualStrings("default name", item.name);
    try testing.expectEqualStrings("", item.note);
}

test "ownStrings that runs out of memory frees the copies it made and leaves defaults" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = 1 });
    var item: Sample = .{ .name = "custom name", .note = "custom note" };
    try testing.expectError(error.OutOfMemory, ownStrings(Sample, failing.allocator(), &item));
    try testing.expectEqualStrings("default name", item.name);
    try testing.expectEqualStrings("", item.note);
}

test "ownStrings copies optional strings, string lists and nested sections too" {
    var borrowed_tags = [_][]const u8{"red"};
    var item: Sample = .{ .alias = "borrowed alias", .section = .{ .path = "borrowed path" }, .tags = .fromOwnedSlice(&borrowed_tags) };
    try ownStrings(Sample, testing.allocator, &item);
    defer freeOwnedStrings(Sample, testing.allocator, &item);
    try testing.expectEqualStrings("borrowed alias", item.alias.?);
    try testing.expect(isOwned(item.alias.?, fieldDefault(Sample, "alias")));
    try testing.expectEqualStrings("borrowed path", item.section.path.?);
    try testing.expect(isOwned(item.section.path.?, fieldDefault(Section, "path")));
    try testing.expect(item.tags.items.ptr != &borrowed_tags);
    try testing.expectEqualStrings("red", item.tags.items[0]);
    try testing.expect(item.tags.items[0].ptr != borrowed_tags[0].ptr);
}

test "ownStrings keeps an optional set to null as null, though its default isn't" {
    var item: Sample = .{ .label = null };
    try ownStrings(Sample, testing.allocator, &item);
    defer freeOwnedStrings(Sample, testing.allocator, &item);
    try testing.expectEqual(null, item.label);
}

test "ownStrings that runs out of memory in a nested section frees every copy and leaves defaults" {
    var failing: testing.FailingAllocator = .init(testing.allocator, .{ .fail_index = 2 });
    var item: Sample = .{ .name = "custom name", .alias = "custom alias", .section = .{ .path = "custom path" } };
    try testing.expectError(error.OutOfMemory, ownStrings(Sample, failing.allocator(), &item));
    try testing.expectEqualStrings("default name", item.name);
    try testing.expectEqual(null, item.alias);
    try testing.expectEqual(null, item.section.path);
}

test "ListItem is an ArrayList's element type" {
    try testing.expect(ListItem(std.ArrayList(u32)) == u32);
}
