//! Timing ICMP echoes to a host without privileges: IcmpSendEcho2 on Windows, a ping socket per host on Linux and macOS.
const std = @import("std");
const builtin = @import("builtin");
const tcp_connections = @import("tcp_connections.zig");

const Ipv4Address = tcp_connections.Ipv4Address;

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/icmp_echo.zig"),
    .linux => @import("linux/icmp_echo.zig"),
    .macos => @import("macos/icmp_echo.zig"),
    else => @compileError("Unsupported OS"),
};

/// An echo with no reply by then counts as lost.
pub const TIMEOUT_MS = 1000;
pub const PAYLOAD = "eve-maj ping";

/// What every echo goes through.
pub const Channel = struct {
    impl: impl.Channel,

    /// Fails where ICMP isn't allowed: on Linux, for a user whose groups are outside net.ipv4.ping_group_range.
    pub fn open() !Channel {
        return .{ .impl = try .open() };
    }

    pub fn close(self: *Channel) void {
        self.impl.close();
    }
};

/// One host's echoes, one in flight at a time; heap-allocated, since Windows writes the reply into it after `send` returns.
pub const Echo = struct {
    address: Ipv4Address,
    is_pending: bool = false,
    /// Null until the first reply, and after a timeout.
    round_trip_ms: ?u32 = null,
    impl: impl.Echo,

    /// `channel` must outlive it.
    pub fn create(allocator: std.mem.Allocator, channel: *const Channel, address: Ipv4Address) !*Echo {
        const echo = try allocator.create(Echo);
        errdefer allocator.destroy(echo);
        echo.* = .{ .address = address, .impl = try .init(&channel.impl, address) };
        return echo;
    }

    /// May wait out TIMEOUT_MS for an echo in flight.
    pub fn destroy(self: *Echo, allocator: std.mem.Allocator) void {
        // Leaked rather than freed while the OS may still write into it.
        if (!self.impl.release(self.is_pending)) return;
        allocator.destroy(self);
    }

    /// Logs its own failure, leaving `round_trip_ms` null.
    pub fn send(self: *Echo) void {
        if (!self.impl.send(self.address)) {
            self.round_trip_ms = null;
            return;
        }
        self.is_pending = true;
    }

    /// Cheap enough for every tick; true once the echo in flight has finished.
    pub fn poll(self: *Echo) bool {
        if (!self.is_pending) return false;
        const finished = self.impl.poll() orelse return false;
        self.is_pending = false;
        self.round_trip_ms = finished.round_trip_ms;
        return true;
    }
};

/// How an echo in flight ended.
pub const Finished = struct {
    /// Null for a timeout, or an ICMP error such as an unreachable host.
    round_trip_ms: ?u32,
};
