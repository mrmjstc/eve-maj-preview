//! Linux's installed fonts, which aren't looked up: font settings draw in the bundled faces.
const std = @import("std");
const fonts = @import("../fonts.zig");
const system_fonts = @import("../system_fonts.zig");

const FontFile = system_fonts.FontFile;

pub fn find(allocator: std.mem.Allocator, name: []const u8, weight: fonts.FontWeight) !?FontFile {
    _ = allocator;
    _ = name;
    _ = weight;
    return null;
}
