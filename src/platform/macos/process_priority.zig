//! No process speed control: as on Linux, macOS won't raise a lowered priority back without root.
const process_priority = @import("../linux/process_priority.zig");

pub const IS_SUPPORTED = process_priority.IS_SUPPORTED;
pub const Process = process_priority.Process;
pub const lastErrorCode = process_priority.lastErrorCode;
