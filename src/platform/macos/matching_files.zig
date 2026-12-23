//! macOS's matching files, listed and matched as on Linux, whose 255-byte name limit is macOS's too.
const matching_files = @import("../linux/matching_files.zig");

pub const MAX_NAME_LENGTH = matching_files.MAX_NAME_LENGTH;
pub const MatchingFiles = matching_files.MatchingFiles;
