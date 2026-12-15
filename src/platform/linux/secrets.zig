//! Secrets kept in owner-only files, as Linux has no account-bound encryption every desktop offers.
const std = @import("std");

pub const IS_ENCRYPTED = false;
pub const FILE_PERMISSIONS: std.Io.File.Permissions = .fromMode(0o600);

pub fn protect(_: std.mem.Allocator, _: []const u8, _: []const u8) ![]u8 {
    return error.Unsupported;
}

pub fn unprotect(_: std.mem.Allocator, _: []const u8, _: []const u8) ![]u8 {
    return error.Unsupported;
}
