//! The files in a folder whose names match a wildcard pattern: filtered by Windows itself, or listed and matched on Linux.
const builtin = @import("builtin");

const impl = switch (builtin.os.tag) {
    .windows => @import("windows/matching_files.zig"),
    .linux => @import("linux/matching_files.zig"),
    else => @compileError("Unsupported OS"),
};

/// The longest name `next` returns, in bytes.
pub const MAX_NAME_LENGTH = impl.MAX_NAME_LENGTH;

/// `open(allocator, io, dir, pattern)`: null when there's nothing to list, logging why when it matters; `pattern` must outlive the listing.
/// `next`: a name valid until the next call.
pub const MatchingFiles = impl.MatchingFiles;
