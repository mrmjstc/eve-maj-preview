//! Running another program to its end within a time limit, as alert sounds and speech do, so a stuck one can't hold up the alerts behind it.
const std = @import("std");

/// How often a running program is checked on.
const POLL_INTERVAL_MS = 50;

/// Spawns `argv` with its streams ignored and waits for it, killing it past `timeout_ms`; fails unless it exits with 0.
pub fn runWithin(io: std.Io, argv: []const []const u8, timeout_ms: u64) !void {
    const child = try std.process.spawn(io, .{ .argv = argv, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
    const pid = child.id orelse return error.MissingProcessId;
    var waited_ms: u64 = 0;
    while (true) {
        var status: c_int = 0;
        const reaped = std.c.waitpid(pid, &status, std.c.W.NOHANG);
        // A wait status of 0 is a normal exit with code 0.
        if (reaped == pid) return if (status == 0) {} else error.ProcessFailed;
        if (reaped < 0) return error.WaitFailed;
        if (waited_ms >= timeout_ms) {
            _ = std.c.kill(pid, .KILL);
            _ = std.c.waitpid(pid, &status, 0);
            return error.TimedOut;
        }
        try std.Io.sleep(io, .fromMilliseconds(POLL_INTERVAL_MS), .awake);
        waited_ms += POLL_INTERVAL_MS;
    }
}
