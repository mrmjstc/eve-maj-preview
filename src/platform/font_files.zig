//! The installed font files in use, each kept once and shared by every font made from it.
const std = @import("std");
const eve_fonts = @import("eve_fonts.zig");
const fonts = @import("fonts.zig");
const system_fonts = @import("system_fonts.zig");

const FontFile = system_fonts.FontFile;

pub const SharedFile = struct {
    allocator: std.mem.Allocator,
    /// Owned; freed on the last release.
    file: FontFile,
    /// The font setting it was found by; owned.
    name: []const u8,
    weight: fonts.Weight,
    /// How many fonts read it.
    use_count: u32 = 1,
    node: std.DoublyLinkedList.Node = .{},
};

/// Searched linearly: a profile rarely names more than a few fonts.
const SharedFiles = struct {
    list: std.DoublyLinkedList = .{},

    /// Counted as one more use; null if no font reads it yet.
    fn reuse(self: *SharedFiles, name: []const u8, weight: fonts.Weight) ?*SharedFile {
        var next = self.list.first;
        while (next) |node| : (next = node.next) {
            const shared: *SharedFile = @fieldParentPtr("node", node);
            if (shared.weight != weight or !std.mem.eql(u8, shared.name, name)) continue;
            shared.use_count += 1;
            return shared;
        }
        return null;
    }

    /// Takes ownership of `file`, except on failure.
    fn add(self: *SharedFiles, allocator: std.mem.Allocator, name: []const u8, weight: fonts.Weight, file: FontFile) !*SharedFile {
        const name_copy = try allocator.dupe(u8, name);
        errdefer allocator.free(name_copy);
        const shared = try allocator.create(SharedFile);
        shared.* = .{ .allocator = allocator, .file = file, .name = name_copy, .weight = weight };
        self.list.append(&shared.node);
        return shared;
    }

    fn release(self: *SharedFiles, shared: *SharedFile) void {
        shared.use_count -= 1;
        if (shared.use_count > 0) return;
        self.list.remove(&shared.node);
        const allocator = shared.allocator;
        shared.file.deinit(allocator);
        allocator.free(shared.name);
        allocator.destroy(shared);
    }
};

/// Main thread only, as only it makes fonts.
var g_files: SharedFiles = .{};

/// The installed font's file, or EVE's own for one of its faces, read only if no font has it yet; pair each with a `release`.
pub fn acquire(allocator: std.mem.Allocator, name: []const u8, weight: fonts.Weight) !?*SharedFile {
    if (g_files.reuse(name, weight)) |shared| return shared;
    const found = if (eve_fonts.isFace(name)) try eve_fonts.find(allocator, name, weight) else try system_fonts.find(allocator, name, weight);
    var file = found orelse return null;
    errdefer file.deinit(allocator);
    return try g_files.add(allocator, name, weight, file);
}

/// After the font made from it is deinit; frees the file once no font reads it.
pub fn release(shared: *SharedFile) void {
    g_files.release(shared);
}

const testing = std.testing;

fn testFile(text: []const u8) !FontFile {
    return .{ .data = try testing.allocator.dupe(u8, text), .face_index = 0 };
}

test "a font file is shared by name and weight until its last release" {
    var files: SharedFiles = .{};
    const regular = try files.add(testing.allocator, "Segoe UI", .regular, try testFile("regular"));
    try testing.expectEqual(regular, files.reuse("Segoe UI", .regular));

    files.release(regular);
    try testing.expectEqual(regular, files.reuse("Segoe UI", .regular));

    files.release(regular);
    files.release(regular);
    try testing.expectEqual(null, files.reuse("Segoe UI", .regular));
}

test "another name or weight doesn't share a font file" {
    var files: SharedFiles = .{};
    const regular = try files.add(testing.allocator, "Segoe UI", .regular, try testFile("regular"));
    defer files.release(regular);
    try testing.expectEqual(null, files.reuse("Segoe UI", .bold));
    try testing.expectEqual(null, files.reuse("Segoe", .regular));

    const bold = try files.add(testing.allocator, "Segoe UI", .bold, try testFile("bold"));
    defer files.release(bold);
    const reused = files.reuse("Segoe UI", .bold).?;
    defer files.release(reused);
    try testing.expectEqualStrings("bold", reused.file.data);
}
