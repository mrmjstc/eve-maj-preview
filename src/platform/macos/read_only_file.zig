//! A file's write permissions, the same on macOS as on Linux.
const read_only_file = @import("../linux/read_only_file.zig");

pub const isReadOnly = read_only_file.isReadOnly;
pub const setReadOnly = read_only_file.setReadOnly;
