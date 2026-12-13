//! A process's priority class and power throttling.
const win32 = @import("../win32.zig");
const process_priority = @import("../process_priority.zig");

const Priority = process_priority.Priority;
const Throttle = process_priority.Throttle;

pub const IS_SUPPORTED = true;

pub const Process = struct {
    handle: win32.HANDLE,

    pub fn open(process_id: u32) !Process {
        const handle = win32.OpenProcess(win32.PROCESS_SET_INFORMATION | win32.PROCESS_QUERY_LIMITED_INFORMATION, win32.FALSE, process_id) orelse return error.OpenProcessFailed;
        return .{ .handle = handle };
    }

    pub fn close(self: *const Process) void {
        _ = win32.CloseHandle(self.handle);
    }

    pub fn apply(self: *const Process, priority: Priority, throttle: Throttle) !void {
        if (!win32.toBool(win32.SetPriorityClass(self.handle, priorityClass(priority)))) return error.SetPriorityFailed;
        const state = throttlingState(throttle);
        if (!win32.toBool(win32.SetProcessInformation(self.handle, win32.PROCESS_POWER_THROTTLING_CLASS, &state, @sizeOf(win32.PROCESS_POWER_THROTTLING_STATE)))) return error.SetThrottlingFailed;
    }

    pub fn hasPriority(self: *const Process, priority: Priority) bool {
        return win32.GetPriorityClass(self.handle) == priorityClass(priority);
    }
};

pub fn lastErrorCode() u32 {
    return win32.GetLastError();
}

fn priorityClass(priority: Priority) win32.DWORD {
    return switch (priority) {
        .below_normal => win32.BELOW_NORMAL_PRIORITY_CLASS,
        .normal => win32.NORMAL_PRIORITY_CLASS,
        .above_normal => win32.ABOVE_NORMAL_PRIORITY_CLASS,
    };
}

fn throttlingState(throttle: Throttle) win32.PROCESS_POWER_THROTTLING_STATE {
    const execution_speed = win32.PROCESS_POWER_THROTTLING_EXECUTION_SPEED;
    return switch (throttle) {
        .default => .{},
        .efficient => .{ .ControlMask = execution_speed, .StateMask = execution_speed },
        .never => .{ .ControlMask = execution_speed },
    };
}
