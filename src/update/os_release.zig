//! What this OS's release is and how it goes in place: the installer or portable zip on Windows, the gzipped tar on Linux and macOS.
const std = @import("std");
const builtin = @import("builtin");
const release = @import("release.zig");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows.zig"),
    .linux => @import("linux.zig"),
    .macos => @import("macos.zig"),
    else => @compileError("Unsupported OS"),
};

/// A copy install.sh put in place lacks the archive's install.sh and icons, so a file in a top-level entry the copy lacks stays out.
pub const LEAVES_OUT_NEW_ENTRIES: bool = impl.LEAVES_OUT_NEW_ENTRIES;

/// Whether a release is one app bundle, exchanged whole so its signature stays valid, rather than files moved in one by one.
pub const IS_BUNDLE: bool = impl.IS_BUNDLE;
/// Whether ZanReal signs and releases this OS's version.
pub const IS_ZANREAL_RELEASE: bool = impl.IS_ZANREAL_RELEASE;
/// Where an update is unpacked, in stagingParent's folder; deleted at the next start.
pub const STAGING_DIR: []const u8 = impl.STAGING_DIR;

/// The folder `executable_path`'s copy is updated from: the exe's own, or the one its bundle sits in. Null if there's none.
pub fn stagingParent(executable_path: []const u8) ?[]const u8 {
    return impl.stagingParent(executable_path);
}

/// Puts the bundle in `unpacked` in the running one's place, and the running one in `unpacked`. Only where IS_BUNDLE.
pub fn exchangeBundle(io: std.Io, arena: std.mem.Allocator, unpacked: std.Io.Dir, executable_path: []const u8) !void {
    try impl.exchangeBundle(io, arena, unpacked, executable_path);
}

/// Installed when the installer's record points at this exe's folder; any other Windows copy updates as a portable one.
pub fn detectKind() release.Kind {
    return impl.detectKind();
}

/// The archive's files into `unpacked`, without the tar's one top folder.
pub fn extract(io: std.Io, unpacked: std.Io.Dir, reader: *std.Io.File.Reader) !void {
    try impl.extract(io, unpacked, reader);
}

/// Works on the running exe, which can be moved but not overwritten; doesn't log.
pub fn moveFile(io: std.Io, from: [:0]const u8, to: [:0]const u8) !void {
    try impl.moveFile(io, from, to);
}
