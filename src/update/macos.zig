//! macOS's release: the gzipped tar holding the app bundle, which installs once updates can swap a bundle whole.
const std = @import("std");
const linux = @import("linux.zig");
const release = @import("release.zig");

const Dir = std.Io.Dir;

pub const moveFile = linux.moveFile;

pub const LEAVES_OUT_NEW_ENTRIES = false;

/// There's no macOS kind yet; a portable copy's zip fails to unpack here, so nothing inside the bundle is replaced.
pub fn detectKind() release.Kind {
    return .portable;
}

/// The bundle's folder is kept, unlike other systems' top folder.
pub fn extract(io: std.Io, unpacked: Dir, reader: *std.Io.File.Reader) !void {
    var window: [std.compress.flate.max_window_len]u8 = undefined;
    var decompress: std.compress.flate.Decompress = .init(&reader.interface, .gzip, &window);
    try std.tar.extract(io, unpacked, &decompress.reader, .{});
}
