//! Linux's release: the gzipped tar, whose files sit in one top folder.
const std = @import("std");
const release = @import("release.zig");

const Dir = std.Io.Dir;

pub const LEAVES_OUT_NEW_ENTRIES = true;

pub fn detectKind() release.Kind {
    return .linux_archive;
}

pub fn extract(io: std.Io, unpacked: Dir, reader: *std.Io.File.Reader) !void {
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var decompress: std.compress.flate.Decompress = .init(&reader.interface, .gzip, &window);
    try std.tar.extract(io, unpacked, &decompress.reader, .{ .strip_components = 1 });
}

pub fn moveFile(io: std.Io, from: [:0]const u8, to: [:0]const u8) !void {
    try Dir.renameAbsolute(from, to, io);
}
