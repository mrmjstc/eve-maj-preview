//! Secrets kept in owner-only files, as on Linux.
const secrets = @import("../linux/secrets.zig");

pub const IS_ENCRYPTED = secrets.IS_ENCRYPTED;
pub const FILE_PERMISSIONS = secrets.FILE_PERMISSIONS;
pub const protect = secrets.protect;
pub const unprotect = secrets.unprotect;
