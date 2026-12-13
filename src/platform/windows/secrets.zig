//! Secrets encrypted to the Windows account with DPAPI.
const std = @import("std");
const win32 = @import("../win32.zig");

pub const IS_ENCRYPTED = true;
pub const FILE_PERMISSIONS: std.Io.File.Permissions = .default_file;

pub fn protect(allocator: std.mem.Allocator, plain: []const u8, entropy: []const u8) ![]u8 {
    return win32.protectData(allocator, plain, entropy);
}

pub fn unprotect(allocator: std.mem.Allocator, protected: []const u8, entropy: []const u8) ![]u8 {
    return win32.unprotectData(allocator, protected, entropy);
}
