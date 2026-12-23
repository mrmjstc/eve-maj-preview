//! Which host each process is connected to over TCP: Windows' extended TCP table, Linux's /proc/net/tcp matched to each process's sockets, or macOS's libproc.
const std = @import("std");
const builtin = @import("builtin");

const impl = switch (builtin.target.os.tag) {
    .windows => @import("windows/tcp_connections.zig"),
    .linux => @import("linux/tcp_connections.zig"),
    .macos => @import("macos/tcp_connections.zig"),
    else => @compileError("Unsupported OS"),
};

/// IPv4, its bytes in network order in memory, as each OS's sockets hold it.
pub const Ipv4Address = enum(u32) {
    _,

    /// `value` holds the bytes in network order, as the OS's tables and sockets do.
    pub fn fromInt(value: u32) Ipv4Address {
        return @fromBackingInt(value);
    }

    pub fn toInt(self: Ipv4Address) u32 {
        return @backingInt(self);
    }

    /// For logs: the dotted form's four numbers, in order.
    pub fn octets(self: Ipv4Address) [4]u8 {
        return @bitCast(self.toInt());
    }
};

/// The IPv4 connections, as of the last `refresh`; macOS reads a process's at each lookup instead.
pub const Table = struct {
    impl: impl.Table,

    pub const empty: Table = .{ .impl = .empty };

    pub fn deinit(self: *Table, allocator: std.mem.Allocator) void {
        self.impl.deinit(allocator);
    }

    /// Leaves the table empty on failure.
    pub fn refresh(self: *Table, allocator: std.mem.Allocator) !void {
        return self.impl.refresh(allocator);
    }

    /// The process's established connection to that port, if it has one.
    pub fn remoteAddressOf(self: *const Table, process_id: u32, remote_port: u16) ?Ipv4Address {
        return self.impl.remoteAddressOf(process_id, remote_port);
    }
};
