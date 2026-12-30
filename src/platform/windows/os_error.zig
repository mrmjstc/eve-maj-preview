//! Logs the OS's code for a failed call as its Zig error is returned, since the error can't carry it.
const win32 = @import("win32.zig");
const log = @import("../../log.zig");

const slog = log.Scoped("os_error");

/// `failure`, once GetLastError's code is logged; call it before anything else can replace that code.
/// `level`: the one the caller logs `failure` at.
pub fn last(comptime level: log.Level, failure: anytype) @TypeOf(failure) {
    return withCode(level, win32.GetLastError(), failure);
}

/// As `last`, for a call that returns its code instead.
pub fn withCode(comptime level: log.Level, code: u32, failure: anytype) @TypeOf(failure) {
    @field(slog, @tagName(level))("Failed to complete a Windows call (error {d}): {}", .{ code, failure });
    return failure;
}

/// Returns `failure`, once `hr` is logged, if `hr` is a failure.
/// `level`: as for `last`.
pub fn check(comptime level: log.Level, hr: win32.HRESULT, failure: anytype) @TypeOf(failure)!void {
    if (hr >= 0) return;
    @field(slog, @tagName(level))("Failed to complete a COM call (HRESULT 0x{x}): {}", .{ @as(u32, @bitCast(hr)), failure });
    return failure;
}
