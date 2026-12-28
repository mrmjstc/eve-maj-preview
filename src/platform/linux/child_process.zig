//! Running another program to its end within a time limit, as alert sounds and speech do, so a stuck one can't hold up the alerts behind it.
const std = @import("std");

/// How often a running program is checked on.
const POLL_INTERVAL_MS = 50;

/// What ends a program that hasn't exited by itself.
pub const Limits = struct {
    timeout_ms: u64,
    /// Set by another thread to end it early, with error.Canceled; null if only the timeout does.
    should_stop: ?*const std.atomic.Value(bool) = null,
};

/// Spawns `argv` with its streams ignored and waits for it, killing it at one of `limits`; fails unless it exits with 0.
pub fn runWithin(io: std.Io, argv: []const []const u8, limits: Limits) !void {
    const child = try std.process.spawn(io, .{ .argv = argv, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
    const pid = child.id orelse return error.MissingProcessId;
    var waited_ms: u64 = 0;
    while (true) {
        var status: c_int = 0;
        const reaped = std.c.waitpid(pid, &status, std.c.W.NOHANG);
        // A wait status of 0 is a normal exit with code 0.
        if (reaped == pid) return if (status == 0) {} else error.ProcessFailed;
        if (reaped < 0) return error.WaitFailed;
        const is_stopped = if (limits.should_stop) |should_stop| should_stop.load(.acquire) else false;
        if (is_stopped or waited_ms >= limits.timeout_ms) {
            killAndReap(pid);
            return if (is_stopped) error.Canceled else error.TimedOut;
        }
        std.Io.sleep(io, .fromMilliseconds(POLL_INTERVAL_MS), .awake) catch |err| {
            killAndReap(pid);
            return err;
        };
        waited_ms += POLL_INTERVAL_MS;
    }
}

fn killAndReap(pid: std.c.pid_t) void {
    _ = std.c.kill(pid, .KILL);
    var status: c_int = 0;
    _ = std.c.waitpid(pid, &status, 0);
}
