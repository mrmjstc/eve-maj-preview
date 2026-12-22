//! No process speed control: Linux won't raise a lowered priority back without root, and changes one thread of a Wine client's many.
const process_priority = @import("../process_priority.zig");

const Priority = process_priority.Priority;
const Throttle = process_priority.Throttle;

pub const IS_SUPPORTED = false;

pub const Process = struct {
    pub fn open(_: u32) !Process {
        return error.Unsupported;
    }

    pub fn close(_: *const Process) void {}

    pub fn apply(_: *const Process, _: Priority, _: Throttle) !void {
        return error.Unsupported;
    }

    pub fn hasPriority(_: *const Process, _: Priority) bool {
        return false;
    }
};

pub fn lastErrorCode() u32 {
    return 0;
}
