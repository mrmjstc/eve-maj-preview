//! Keeping a secret the app saves readable only by the user: encrypted to the Windows account, or in owner-only files on Linux and macOS.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/secrets.zig"),
    .linux => @import("linux/secrets.zig"),
    .macos => @import("macos/secrets.zig"),
    else => @compileError("Unsupported OS"),
};

/// Whether protect and unprotect work; where they don't, a secret is saved as it is, in a file written with FILE_PERMISSIONS.
pub const IS_ENCRYPTED: bool = impl.IS_ENCRYPTED;
/// What the app's settings files are created with: owner-only where secrets aren't encrypted.
pub const FILE_PERMISSIONS: std.Io.File.Permissions = impl.FILE_PERMISSIONS;

/// Caller frees; only this user can unprotect it, with the same `entropy`.
pub fn protect(allocator: std.mem.Allocator, plain: []const u8, entropy: []const u8) ![]u8 {
    return impl.protect(allocator, plain, entropy);
}

/// Caller frees; fails for data another user or another `entropy` protected.
pub fn unprotect(allocator: std.mem.Allocator, protected: []const u8, entropy: []const u8) ![]u8 {
    return impl.unprotect(allocator, protected, entropy);
}
